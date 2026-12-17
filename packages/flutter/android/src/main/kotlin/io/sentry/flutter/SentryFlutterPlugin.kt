package io.sentry.flutter

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import io.sentry.Breadcrumb
import io.sentry.DateUtils
import io.sentry.Hint
import io.sentry.IScope
import io.sentry.JsonObjectReader
import io.sentry.ScopesAdapter
import io.sentry.Sentry
import io.sentry.SentryOptions
import io.sentry.SentryOptions.Proxy
import io.sentry.SpanDataConvention
import io.sentry.TypeCheckHint.SENTRY_REPLAY_NETWORK_DETAILS
import io.sentry.android.core.BuildConfig
import io.sentry.android.core.InternalSentrySdk
import io.sentry.android.core.SentryAndroid
import io.sentry.android.core.SentryAndroidOptions
import io.sentry.android.core.performance.AppStartMetrics
import io.sentry.android.core.performance.TimeSpan
import io.sentry.android.replay.ReplayIntegration
import io.sentry.android.replay.ScreenshotRecorderConfig
import io.sentry.protocol.DebugImage
import io.sentry.protocol.SdkVersion
import io.sentry.protocol.User
import io.sentry.transport.CurrentDateProvider
import io.sentry.util.network.NetworkBody
import io.sentry.util.network.NetworkRequestData
import io.sentry.util.network.ReplayNetworkRequestOrResponse
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.InputStreamReader
import java.lang.ref.WeakReference
import java.net.Proxy.Type
import kotlin.math.roundToInt

private const val APP_START_MAX_DURATION_MS = 60000
public const val VIDEO_BLOCK_SIZE = 16

class SentryFlutterPlugin :
  FlutterPlugin,
  MethodCallHandler,
  ActivityAware {
  private lateinit var channel: MethodChannel
  private lateinit var context: Context

  override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
    pluginRegistrationTime = System.currentTimeMillis()

    context = flutterPluginBinding.applicationContext
    applicationContext = context
    channel = MethodChannel(flutterPluginBinding.binaryMessenger, "sentry_flutter")
    channel.setMethodCallHandler(this)
  }

  @Suppress("CyclomaticComplexMethod")
  override fun onMethodCall(
    call: MethodCall,
    result: Result,
  ) {
    when (call.method) {
      "closeNativeSdk" -> closeNativeSdk(result)
      else -> result.notImplemented()
    }
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    if (!this::channel.isInitialized) {
      return
    }

    try {
      // The binding offers no other way to the engine's id.
      @Suppress("DEPRECATION")
      val engineId = binding.flutterEngine.engineId
      awaitWorkerIsolateExit(engineId)
    } finally {
      // The plugin must be torn down even if the wait throws.
      tearDownReplayIntegration()
      channel.setMethodCallHandler(null)
      applicationContext = null
    }
  }

  /**
   * Tells this engine's Dart side to stop its worker isolates and holds engine teardown until
   * they asked to exit, see [WorkerExitGate].
   *
   * [token] is the engine's id. The Dart side reads the same value from
   * `PlatformDispatcher.instance.engineId` and closes every worker with it, also long before
   * the engine detaches. So this waits for a worker that was closed earlier and is still
   * handling its queue as well.
   *
   * The call reaches Dart synchronously, because the platform and UI threads are merged: by the
   * time invokeMethod returns, the root isolate has armed the gate for every running worker.
   * The method-channel reply can't be used for this. It would be delivered to this thread,
   * which is blocked.
   *
   * The threads are merged on every Flutter version this SDK supports: the Android engine
   * refuses to start otherwise. The one exception is its mergeAfterLaunch mode, until the root
   * isolate was launched. The call is only posted then, so await usually finds nothing armed
   * and returns at once. It still closes the token: workers stopped with it later are parked
   * by the gate instead of exiting after the engine is gone.
   */
  @Suppress("TooGenericExceptionCaught")
  private fun awaitWorkerIsolateExit(token: Long) {
    try {
      channel.invokeMethod("engineDetaching", token)
    } catch (e: Exception) {
      Log.e("Sentry", "Failed to tell Dart that the engine is detaching", e)
    }
    // Runs even if the call above failed: the gate grants every request for a token that was
    // not closed, and only await closes it.
    if (!workerExitGate.await(token, WORKER_EXIT_TIMEOUT_MILLIS)) {
      Log.w(
        "Sentry",
        "Worker isolates did not exit within $WORKER_EXIT_TIMEOUT_MILLIS ms of engine detach",
      )
    }
  }

  override fun onAttachedToActivity(binding: ActivityPluginBinding) {
    activity = WeakReference(binding.activity)
  }

  override fun onDetachedFromActivity() {
    activity = null
  }

  override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
    // Stub
  }

  override fun onDetachedFromActivityForConfigChanges() {
    // Stub
  }

  private fun closeNativeSdk(result: Result) {
    // Let the SDK shut the ReplayIntegration down as part of its own teardown,
    // then drop our reference so a closed integration can't be reached through
    // privateSentryGetReplayIntegration().
    ScopesAdapter.getInstance().close()
    tearDownReplayIntegration()

    result.success("")
  }

  @Suppress("TooManyFunctions")
  companion object {
    @SuppressLint("StaticFieldLeak")
    private var replay: ReplayIntegration? = null

    private var replayCallbacks: SafeReplayRecorderCallbacks? = null

    @SuppressLint("StaticFieldLeak")
    private var applicationContext: Context? = null

    @SuppressLint("StaticFieldLeak")
    private var activity: WeakReference<Activity>? = null

    private var pluginRegistrationTime: Long? = null

    private const val NATIVE_CRASH_WAIT_TIME = 500L

    private const val WORKER_EXIT_TIMEOUT_MILLIS = 1000L

    private val workerExitGate = WorkerExitGate()

    /**
     * Called by the root isolate, see [WorkerExitGate.arm]. Internal to the SDK, public only
     * for its JNI bindings: not for apps to call.
     */
    @Suppress("unused") // Used by native/jni bindings
    @JvmStatic
    fun armWorkerExit(token: Long) = workerExitGate.arm(token)

    /**
     * Called by a worker isolate as its last step, see [WorkerExitGate.requestExit]. Internal to
     * the SDK, public only for its JNI bindings: not for apps to call.
     */
    @Suppress("unused") // Used by native/jni bindings
    @JvmStatic
    fun requestWorkerExit(token: Long): Boolean = workerExitGate.requestExit(token)

    private val breadcrumbDeserializer by lazy {
      Breadcrumb.Deserializer()
    }

    private val userDeserializer by lazy {
      User.Deserializer()
    }

    /**
     * Tears down the current ReplayIntegration to avoid invoking callbacks from a stale
     * Flutter isolate after hot restart.
     *
     * - Bumps the replay callback generation so any pending posts from the previous
     *   isolate no-op.
     * - Closes the existing ReplayIntegration and clears its reference.
     */
    fun tearDownReplayIntegration() {
      SafeReplayRecorderCallbacks.bumpGeneration()
      try {
        replay?.close()
      } catch (e: Exception) {
        Log.w("Sentry", "Failed to close existing ReplayIntegration", e)
      } finally {
        replay = null
        replayCallbacks = null
      }
    }

    @Suppress("unused") // Used by native/jni bindings
    @JvmStatic
    fun privateSentryGetReplayIntegration(): ReplayIntegration? = replay

    @Suppress("unused") // Used by native/jni bindings
    @JvmStatic
    fun privateSentryFlushReplay(listener: ReplayFlushListener) {
      val integration = replay
      val callbacks = replayCallbacks
      if (integration == null || callbacks == null) {
        listener.onFlushed()
        return
      }
      integration.flush()
      // flush() queues the transition on this looper. Read the resulting state
      // afterwards; buffer promotion does not restart the Flutter recorder.
      Handler(Looper.getMainLooper()).post {
        try {
          if (integration !== replay) return@post
          val replayId = integration.getReplayId()
          var isBuffering = true
          Sentry.configureScope { scope ->
            isBuffering = scope.replayId != replayId
          }
          callbacks.replayStateChanged(replayId.toString(), isBuffering)
        } catch (error: Exception) {
          Log.w("Sentry", "Failed to flush replay", error)
        } finally {
          listener.onFlushed()
        }
      }
    }

    /**
     * Sets the ProGuard UUID from the app's R8 map ID unless one is set
     * explicitly or by the Sentry Android Gradle Plugin. Call from the options
     * configuration of `SentryAndroid.init`, after the Dart options are applied.
     */
    @Suppress("unused") // Used by native/jni bindings
    @JvmStatic
    fun setupProguardUuid(options: SentryAndroidOptions) {
      val context = applicationContext ?: return
      try {
        R8ProguardUuid.configure(context, options)
      } catch (e: Exception) {
        Log.w("Sentry", "Failed to load the ProGuard UUID from the R8 map ID", e)
      }
    }

    /**
     * Every ProGuard UUID of the app, the native SDK's own first: an app can
     * have more than one R8 map ID. Empty until the native SDK has resolved
     * them, which may happen after its init.
     */
    @Suppress("unused") // Used by native/jni bindings
    @JvmStatic
    fun proguardUuids(): List<String> = R8ProguardUuid.proguardUuids(ScopesAdapter.getInstance().options)

    /**
     * The IDs of the app's Java/Kotlin source bundles, from SAGP or
     * sentry_dart_plugin. Empty until the native SDK has resolved them, which
     * may happen after its init.
     */
    @Suppress("unused") // Used by native/jni bindings
    @JvmStatic
    fun bundleIds(): List<String> = ScopesAdapter.getInstance().options.bundleIds.toList()

    @Suppress("unused") // Used by native/jni bindings
    @JvmStatic
    fun setupBeforeSend(options: SentryAndroidOptions) {
      options.beforeSend =
        SentryOptions.BeforeSendCallback { event, _ ->
          when (event.sdk?.name) {
            "sentry.dart.flutter" -> {
              event.setTag("event.origin", "flutter")
              event.setTag("event.environment", "dart")
            }

            "sentry.java.android.flutter" -> {
              event.setTag("event.origin", "android")
              event.setTag("event.environment", "java")
            }

            "sentry.native.android.flutter" -> {
              event.setTag("event.origin", "android")
              event.setTag("event.environment", "native")
            }
          }
          event
        }
    }

    @Suppress("unused", "TooGenericExceptionCaught") // Used by native/jni bindings
    @JvmStatic
    fun addBreadcrumbFromJsonBytes(bytes: ByteArray) {
      try {
        val options = ScopesAdapter.getInstance().options
        val breadcrumb =
          jsonObjectReader(bytes).use { reader ->
            breadcrumbDeserializer.deserialize(reader, options.logger)
          }
        Sentry.addBreadcrumb(breadcrumb)
      } catch (e: Exception) {
        Log.e("Sentry", "Failed to add breadcrumb from JSON bytes", e)
      }
    }

    // Overload used when the breadcrumb carries Session Replay's captured HTTP
    // request/response detail. Delivered through sentry-java's own
    // SENTRY_REPLAY_NETWORK_DETAILS hint (the same mechanism sentry-android's
    // OkHttp integration uses) rather than a bespoke side channel, so
    // DefaultReplayBreadcrumbConverter's own (already-tested) conversion picks
    // it up - see SentryFlutterReplayBreadcrumbConverter.
    @Suppress("unused", "TooGenericExceptionCaught") // Used by native/jni bindings
    @JvmStatic
    fun addBreadcrumbFromJsonBytes(
      bytes: ByteArray,
      networkDetailBytes: ByteArray,
    ) {
      try {
        val options = ScopesAdapter.getInstance().options
        val breadcrumb =
          jsonObjectReader(bytes).use { reader ->
            breadcrumbDeserializer.deserialize(reader, options.logger)
          }
        val hint = replayNetworkDetailHint(breadcrumb, networkDetailBytes)
        if (hint != null) {
          Sentry.addBreadcrumb(breadcrumb, hint)
        } else {
          Sentry.addBreadcrumb(breadcrumb)
        }
      } catch (e: Exception) {
        Log.e("Sentry", "Failed to add breadcrumb with network detail from JSON bytes", e)
      }
    }

    /**
     * Builds a [Hint] carrying [networkDetailBytes] as a [NetworkRequestData], the shape
     * [io.sentry.android.replay.DefaultReplayBreadcrumbConverter] (constructed with
     * [SentryOptions], see [setupReplay]) already knows how to fold into a replay recording via
     * its own `beforeBreadcrumb` interception - mirrors `SentryOkHttpInterceptor.sendBreadcrumb`
     * in sentry-java. Also copies the start/end timestamps onto the [SpanDataConvention] keys
     * that converter's `isValidForRRWebSpan` requires, since Dart's breadcrumb wire shape (shared
     * across platforms) doesn't use the `http.` prefix.
     *
     * Returns null (nothing to attach) for non-`http` breadcrumbs or malformed/empty detail.
     */
    private fun replayNetworkDetailHint(
      breadcrumb: Breadcrumb,
      networkDetailBytes: ByteArray,
    ): Hint? {
      if (breadcrumb.category != "http") return null

      @Suppress("UNCHECKED_CAST")
      val detail = parseJsonBytes(networkDetailBytes) as? Map<String, Any?> ?: return null

      @Suppress("UNCHECKED_CAST")
      val request = detail["request"] as? Map<String, Any?>

      @Suppress("UNCHECKED_CAST")
      val response = detail["response"] as? Map<String, Any?>
      if (request == null && response == null) return null

      val networkData = NetworkRequestData(breadcrumb.data["method"] as? String)
      request?.let { networkData.setRequestDetails(toReplayNetworkRequestOrResponse(it)) }
      response?.let {
        val statusCode = (breadcrumb.data["status_code"] as? Number)?.toInt() ?: 0
        networkData.setResponseDetails(toReplayNetworkRequestOrResponse(it, statusCode))
      }

      breadcrumb.data["start_timestamp"]?.let {
        breadcrumb.setData(SpanDataConvention.HTTP_START_TIMESTAMP, it)
      }
      breadcrumb.data["end_timestamp"]?.let {
        breadcrumb.setData(SpanDataConvention.HTTP_END_TIMESTAMP, it)
      }

      return Hint().also { it.set(SENTRY_REPLAY_NETWORK_DETAILS, networkData) }
    }

    private fun toReplayNetworkRequestOrResponse(
      raw: Map<String, Any?>,
      statusCode: Int? = null,
    ): ReplayNetworkRequestOrResponse {
      @Suppress("UNCHECKED_CAST")
      val rawHeaders = raw["headers"] as? Map<String, Any?>
      val headers = rawHeaders?.mapValues { it.value.toString() } ?: emptyMap()
      val body = raw["body"] as? String
      val networkBody = body?.let { NetworkBody(it) }
      // Original size reported by Dart (not derived from the possibly truncated body).
      val size = (raw["size"] as? Number)?.toLong()
      return if (statusCode != null) {
        ReplayNetworkRequestOrResponse(statusCode, size, networkBody, headers)
      } else {
        ReplayNetworkRequestOrResponse(size, networkBody, headers)
      }
    }

    @Suppress("unused", "TooGenericExceptionCaught") // Used by native/jni bindings
    @JvmStatic
    fun setUserFromJsonBytes(bytes: ByteArray?) {
      try {
        if (bytes == null) {
          Sentry.setUser(null)
          return
        }

        val options = ScopesAdapter.getInstance().options
        val user =
          jsonObjectReader(bytes).use { reader ->
            userDeserializer.deserialize(reader, options.logger)
          }
        Sentry.setUser(user)
      } catch (e: Exception) {
        Log.e("Sentry", "Failed to set user from JSON bytes", e)
      }
    }

    @Suppress("unused", "TooGenericExceptionCaught") // Used by native/jni bindings
    @JvmStatic
    fun setContextFromJsonBytes(
      key: String,
      bytes: ByteArray,
    ) {
      try {
        val value = parseJsonBytes(bytes)
        Sentry.configureScope { scope ->
          setContextValue(scope, key, value)
        }
      } catch (e: Exception) {
        Log.e("Sentry", "Failed to set context from JSON bytes", e)
      }
    }

    @Suppress("unused") // Used by native/jni bindings
    @JvmStatic
    fun removeContext(key: String) {
      Sentry.configureScope { scope ->
        scope.removeContexts(key)
      }
    }

    @JvmStatic
    fun setupReplay(
      options: SentryAndroidOptions,
      replayCallbacks: ReplayRecorderCallbacks?,
    ) {
      tearDownReplayIntegration()

      // Replace the default ReplayIntegration with a Flutter-specific recorder.
      options.integrations.removeAll { it is ReplayIntegration }
      if (replayCallbacks != null) {
        val ctx = applicationContext
        if (ctx == null) {
          Log.w("Sentry", "setupReplay called before applicationContext initialized")
          return
        }

        val safeCallbacks = SafeReplayRecorderCallbacks(replayCallbacks)
        this.replayCallbacks = safeCallbacks

        replay =
          ReplayIntegration(
            ctx.applicationContext,
            dateProvider = CurrentDateProvider.getInstance(),
            recorderProvider = {
              SentryFlutterReplayRecorder(safeCallbacks, replay!!)
            },
            replayCacheProvider = null,
          )
        replay!!.breadcrumbConverter =
          SentryFlutterReplayBreadcrumbConverter(options)
        options.addIntegration(replay!!)
        options.setReplayController(replay)
      } else {
        options.setReplayController(null)
      }
    }

    @Suppress("unused") // Used by native/jni bindings
    @JvmStatic
    fun crash() {
      val exception = RuntimeException("FlutterSentry Native Integration: Sample RuntimeException")
      val mainThread = Looper.getMainLooper().thread
      mainThread.uncaughtExceptionHandler?.uncaughtException(mainThread, exception)
      mainThread.join(NATIVE_CRASH_WAIT_TIME)
    }

    @Suppress("unused", "ReturnCount", "TooGenericExceptionCaught") // Used by native/jni bindings
    @JvmStatic
    fun getDisplayRefreshRate(): Int? {
      var refreshRate: Int? = null

      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
        val display = activity?.get()?.display
        if (display != null) {
          refreshRate = display.refreshRate.toInt()
        }
      } else {
        val display =
          activity
            ?.get()
            ?.window
            ?.windowManager
            ?.defaultDisplay
        if (display != null) {
          refreshRate = display.refreshRate.toInt()
        }
      }

      return refreshRate
    }

    @Suppress("unused", "ReturnCount", "TooGenericExceptionCaught") // Used by native/jni bindings
    @JvmStatic
    fun fetchNativeAppStartAsBytes(): ByteArray? {
      val appStartMetrics = AppStartMetrics.getInstance()

      if (!appStartMetrics.isAppLaunchedInForeground ||
        appStartMetrics.appStartTimeSpan.durationMs > APP_START_MAX_DURATION_MS
      ) {
        Log.w(
          "Sentry",
          "Invalid app start data: app not launched in foreground or app start took too long (>60s)",
        )
        return null
      }

      val appStartTimeSpan = appStartMetrics.appStartTimeSpan
      val appStartTime = appStartTimeSpan.startTimestamp
      val isColdStart = appStartMetrics.appStartType == AppStartMetrics.AppStartType.COLD

      if (appStartTime == null) {
        Log.w("Sentry", "App start won't be sent due to missing appStartTime")
        return null
      }

      val appStartTimeMillis = DateUtils.nanosToMillis(appStartTime.nanoTimestamp().toDouble())
      val item =
        mutableMapOf<String, Any?>(
          "pluginRegistrationTime" to pluginRegistrationTime,
          "appStartTime" to appStartTimeMillis,
          "isColdStart" to isColdStart,
        )

      val androidNativeSpans = mutableMapOf<String, Any?>()

      val processInitSpan =
        TimeSpan().apply {
          description = "Process Initialization"
          setStartUnixTimeMs(appStartTimeSpan.startTimestampMs)
          setStartedAt(appStartTimeSpan.startUptimeMs)
          setStoppedAt(appStartMetrics.classLoadedUptimeMs)
        }
      addTimeSpanToMap(processInitSpan, androidNativeSpans)

      val applicationOnCreateSpan = appStartMetrics.applicationOnCreateTimeSpan
      addTimeSpanToMap(applicationOnCreateSpan, androidNativeSpans)

      val contentProviderSpans = appStartMetrics.contentProviderOnCreateTimeSpans
      contentProviderSpans.forEach { span ->
        addTimeSpanToMap(span, androidNativeSpans)
      }

      appStartMetrics.activityLifecycleTimeSpans.forEach { span ->
        addTimeSpanToMap(span.onCreate, androidNativeSpans)
        addTimeSpanToMap(span.onStart, androidNativeSpans)
      }

      item["nativeSpanTimes"] = androidNativeSpans

      val json = JSONObject(item).toString()
      return json.toByteArray(Charsets.UTF_8)
    }

    private fun addTimeSpanToMap(
      span: TimeSpan,
      map: MutableMap<String, Any?>,
    ) {
      if (span.startTimestamp == null) return

      span.description?.let { description ->
        map[description] =
          mapOf<String, Any?>(
            "startTimestampMsSinceEpoch" to span.startTimestampMs,
            "stopTimestampMsSinceEpoch" to span.projectedStopTimestampMs,
          )
      }
    }

    @JvmStatic
    fun getApplicationContext(): Context? = applicationContext

    @Suppress("unused", "ReturnCount", "TooGenericExceptionCaught") // Used by native/jni bindings
    @JvmStatic
    fun loadContextsAsBytes(): ByteArray? {
      val options = ScopesAdapter.getInstance().options
      val context = getApplicationContext()
      if (options !is SentryAndroidOptions || context == null) {
        return null
      }
      val currentScope = InternalSentrySdk.getCurrentScope()
      val serializedScope =
        InternalSentrySdk.serializeScope(
          context,
          options,
          currentScope,
        )
      try {
        val json = JSONObject(serializedScope).toString()
        return json.toByteArray(Charsets.UTF_8)
      } catch (e: Exception) {
        Log.e("Sentry", "Failed to serialize scope", e)
        return null
      }
    }

    @Suppress("unused", "TooGenericExceptionCaught") // Used by native/jni bindings
    @JvmStatic
    fun loadDebugImagesAsBytes(addresses: Set<String>): ByteArray? {
      val options = ScopesAdapter.getInstance().options as SentryAndroidOptions

      val debugImages =
        if (addresses.isEmpty()) {
          options.debugImagesLoader
            .loadDebugImages()
            ?.toList()
            .serialize()
        } else {
          options.debugImagesLoader
            .loadDebugImagesForAddresses(addresses)
            ?.ifEmpty { options.debugImagesLoader.loadDebugImages() }
            ?.toList()
            .serialize()
        }

      try {
        val json = JSONArray(debugImages).toString()
        return json.toByteArray(Charsets.UTF_8)
      } catch (e: Exception) {
        Log.e("Sentry", "Failed to serialize debug images", e)
        return null
      }
    }

    private fun List<DebugImage>?.serialize() = this?.map { it.serialize() }

    private fun DebugImage.serialize() =
      mapOf(
        "image_addr" to imageAddr,
        "image_size" to imageSize,
        "code_file" to codeFile,
        "type" to type,
        "debug_id" to debugId,
        "code_id" to codeId,
        "debug_file" to debugFile,
      )

    private fun setContextValue(
      scope: IScope,
      key: String,
      value: Any?,
    ) {
      // Force sentry-java's typed overloads so primitive contexts are wrapped
      // as {"value": ...} instead of being stored as invalid raw values.
      when (value) {
        null -> scope.setContexts(key, null as Any?)
        is Boolean -> scope.setContexts(key, value)
        is String -> scope.setContexts(key, value)
        is Number -> scope.setContexts(key, value)
        is Collection<*> -> scope.setContexts(key, value)
        is Array<*> -> scope.setContexts(key, value)
        is Char -> scope.setContexts(key, value)
        else -> scope.setContexts(key, value)
      }
    }

    private fun parseJsonBytes(bytes: ByteArray): Any? =
      jsonObjectReader(bytes).use { reader ->
        // Despite the name, sentry-java's JsonObjectReader accepts
        // primitives here as well as objects and arrays.
        reader.nextObjectOrNull()
      }

    private fun jsonObjectReader(bytes: ByteArray): JsonObjectReader =
      JsonObjectReader(
        InputStreamReader(ByteArrayInputStream(bytes), Charsets.UTF_8),
      )

    private fun Double.adjustReplaySizeToBlockSize(): Double {
      val remainder = this % VIDEO_BLOCK_SIZE
      return if (remainder <= VIDEO_BLOCK_SIZE / 2) {
        this - remainder
      } else {
        this + (VIDEO_BLOCK_SIZE - remainder)
      }
    }
  }
}
