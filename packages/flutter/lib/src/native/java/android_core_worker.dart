import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:jni/jni.dart';
import 'package:meta/meta.dart';

import '../../../sentry_flutter.dart';
import '../../isolate/isolate_worker.dart';
import '../utils/data_normalizer.dart';
import '../utils/utf8_json.dart';
import '../../utils/internal_logger.dart';
import 'binding.dart' as native;
import 'jni_byte_array.dart';

/// Runs Android JNI work on a background isolate when available.
class AndroidCoreWorker {
  final WorkerConfig _config;
  final SpawnWorkerFn _spawn;
  final ArmWorkerExitFn _armExit;

  bool _isClosed = false;
  Future<void>? _startFuture;
  Worker? _worker;

  /// The token of the engine detach, once the engine is detaching.
  int? _detachToken;

  AndroidCoreWorker(
    SentryOptions options, {
    SpawnWorkerFn? spawn,
    ArmWorkerExitFn? armExit,
  }) : _config = WorkerConfig(
         debugName: 'SentryAndroidCoreWorker',
         debug: options.debug,
         diagnosticLevel: options.diagnosticLevel,
         // ignore: invalid_use_of_internal_member
         automatedTestMode: options.automatedTestMode,
       ),
       _spawn = spawn ?? spawnWorker,
       _armExit = armExit ?? native.SentryFlutterPlugin.armWorkerExit;

  @internal
  static AndroidCoreWorker Function(SentryFlutterOptions) factory =
      AndroidCoreWorker.new;

  FutureOr<void> start() {
    if (_isClosed) return null;
    if (_worker != null) return null;
    if (_startFuture != null) return _startFuture;
    _startFuture = _start();
    return _startFuture;
  }

  Future<void> _start() async {
    try {
      final worker = await _spawn(_config, _entryPoint);
      // Guard against close() being called during spawn. After an engine
      // detach the worker is closed with the detach token, so the plugin
      // parks it unless it is still waiting, see closeForEngineDetach().
      if (_isClosed) {
        worker.close(exitToken: _detachToken);
        return;
      }
      _worker = worker;
      // A view can detach while its cached engine keeps running. Only owner
      // exit should stop the worker automatically. See #3960.
      worker.closeOnOwnerExit();
    } catch (exception, stackTrace) {
      internalLogger.error(
        'Failed to start Android core worker',
        error: exception,
        stackTrace: stackTrace,
      );
    } finally {
      _startFuture = null;
    }
  }

  /// Stops the worker because its engine is about to be destroyed.
  ///
  /// The Android plugin sends `engineDetaching` from `onDetachedFromEngine`
  /// and then holds the platform thread for a limited time. A worker closed
  /// with [token] is either granted its exit while the plugin is still
  /// waiting, or never allowed to exit. The plugin then gives granted
  /// workers a short grace period to finish. An exit after that would
  /// release Flutter's GPU objects after the engine is gone, because the
  /// worker is then the last isolate of its group (#4092).
  ///
  /// A worker that is still spawning is not covered. The plugin does not
  /// wait for it, and the engine is destroyed before this isolate runs
  /// again, so the worker is never closed and stays idle. Only if the
  /// platform and UI threads are not merged does this isolate get the turn
  /// in which it closes the worker with [token].
  ///
  /// Must stay synchronous: this isolate gets no further turn before the
  /// plugin starts waiting.
  void closeForEngineDetach(int token) {
    _isClosed = true;
    // Also set after close(): a worker that was still spawning when close()
    // ran is closed by _start(), which then needs the token.
    _detachToken = token;
    final worker = _worker;
    _worker = null;
    // Not started, already closed, or still starting: nothing is running
    // that the plugin could wait for, so nothing is armed. A worker that is
    // still spawning cannot finish spawning while the plugin holds the
    // platform thread. _start() only closes it with the token afterwards if
    // this isolate runs again, which needs unmerged platform and UI threads.
    // Otherwise it is never closed and stays idle.
    if (worker == null) return;
    try {
      _armExit(token);
    } catch (exception, stackTrace) {
      // Without the arm the plugin does not wait for this worker. It is still
      // closed with the token below: the plugin then either grants its exit
      // request in time or parks it, so no exit is granted once the plugin
      // has stopped waiting.
      internalLogger.error(
        'Failed to arm Android core worker exit',
        error: exception,
        stackTrace: stackTrace,
      );
    }
    worker.close(exitToken: token);
  }

  // Send shutdown immediately when startup has completed.
  FutureOr<void> close() {
    _isClosed = true;
    final startFuture = _startFuture;
    if (startFuture == null) {
      _worker?.close();
      _worker = null;
      return null;
    }
    return startFuture.then((_) {
      _worker?.close();
      _worker = null;
    });
  }

  void captureEnvelope(Uint8List envelopeData) {
    if (_isClosed) return;

    final client = _worker;
    if (client == null) {
      internalLogger.info(
        'captureEnvelope called before core worker started: sending envelope in main isolate instead',
      );
      _captureEnvelope(
        envelopeData,
        automatedTestMode: _config.automatedTestMode,
      );
      return;
    }

    _captureEnvelopeFromWorker(client, envelopeData);
  }

  void _captureEnvelopeFromWorker(Worker client, Uint8List envelopeData) {
    client.send(
      _CaptureEnvelopeRequest(TransferableTypedData.fromList([envelopeData])),
    );
  }

  FutureOr<void> updateSessionForDroppedEventNonTerminating(bool unhandled) {
    if (_isClosed) return null;

    final client = _worker;
    if (client == null) {
      _updateSessionForDroppedEventNonTerminating(
        unhandled,
        automatedTestMode: _config.automatedTestMode,
      );
      return null;
    }

    return _updateSessionForDroppedEventNonTerminatingFromWorker(
      client,
      unhandled,
    );
  }

  Future<void> _updateSessionForDroppedEventNonTerminatingFromWorker(
    Worker client,
    bool unhandled,
  ) async {
    try {
      await client.request(
        _UpdateSessionForDroppedEventNonTerminatingRequest(unhandled),
      );
    } catch (exception, stackTrace) {
      internalLogger.error(
        'Android core worker failed to update session for dropped event',
        error: exception,
        stackTrace: stackTrace,
      );
      if (_config.automatedTestMode) {
        rethrow;
      }
    }
  }

  FutureOr<List<DebugImage>?> loadDebugImages(SentryStackTrace stackTrace) {
    if (_isClosed) return null;

    final instructionAddresses = stackTrace.frames
        .map((f) => f.instructionAddr)
        .nonNulls
        .toList(growable: false);

    final client = _worker;
    if (client == null) {
      return _loadDebugImages(
        instructionAddresses,
        automatedTestMode: _config.automatedTestMode,
      );
    }

    return _loadDebugImagesFromWorker(client, instructionAddresses);
  }

  Future<List<DebugImage>?> _loadDebugImagesFromWorker(
    Worker client,
    List<String> instructionAddresses,
  ) async {
    try {
      final response = await client.request(
        _LoadDebugImagesRequest(instructionAddresses),
      );
      final maps = (response as List?)
          ?.whereType<Map<dynamic, dynamic>>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(growable: false);
      return maps?.map(DebugImage.fromJson).toList(growable: false);
    } catch (exception, stackTrace) {
      internalLogger.error(
        'Android core worker failed to load debug images',
        error: exception,
        stackTrace: stackTrace,
      );
      if (_config.automatedTestMode) {
        rethrow;
      }
      return null;
    }
  }

  FutureOr<Map<String, dynamic>?> loadContexts() {
    if (_isClosed) return null;

    final client = _worker;
    if (client == null) {
      return _loadContexts(automatedTestMode: _config.automatedTestMode);
    }

    return _loadContextsFromWorker(client);
  }

  Future<Map<String, dynamic>?> _loadContextsFromWorker(Worker client) async {
    try {
      final response = await client.request(const _LoadContextsRequest());
      return response == null
          ? null
          : Map<String, dynamic>.from(response as Map);
    } catch (exception, stackTrace) {
      internalLogger.error(
        'Android core worker failed to load contexts',
        error: exception,
        stackTrace: stackTrace,
      );
      if (_config.automatedTestMode) {
        rethrow;
      }
      return null;
    }
  }

  FutureOr<void> addBreadcrumb(
    Breadcrumb breadcrumb, {
    Map<String, dynamic>? networkDetail,
  }) {
    if (_isClosed) return null;

    final normalizedBreadcrumbJson =
        normalize(breadcrumb.toJson()) as Map<String, dynamic>;
    final normalizedNetworkDetailJson = networkDetail == null
        ? null
        : normalize(networkDetail) as Map<String, dynamic>;
    final client = _worker;
    if (client == null) {
      _addBreadcrumb(
        normalizedBreadcrumbJson,
        normalizedNetworkDetailJson,
        automatedTestMode: _config.automatedTestMode,
      );
      return null;
    }

    return _addBreadcrumbFromWorker(
      client,
      normalizedBreadcrumbJson,
      normalizedNetworkDetailJson,
    );
  }

  Future<void> _addBreadcrumbFromWorker(
    Worker client,
    Map<String, dynamic> normalizedBreadcrumbJson,
    Map<String, dynamic>? normalizedNetworkDetailJson,
  ) async {
    try {
      await client.request(
        _AddBreadcrumbRequest(
          normalizedBreadcrumbJson,
          normalizedNetworkDetailJson,
        ),
      );
    } catch (exception, stackTrace) {
      internalLogger.error(
        'Android core worker failed to add breadcrumb',
        error: exception,
        stackTrace: stackTrace,
      );
      if (_config.automatedTestMode) {
        rethrow;
      }
    }
  }

  FutureOr<void> clearBreadcrumbs() {
    if (_isClosed) return null;

    final client = _worker;
    if (client == null) {
      _clearBreadcrumbs(automatedTestMode: _config.automatedTestMode);
      return null;
    }

    return _clearBreadcrumbsFromWorker(client);
  }

  Future<void> _clearBreadcrumbsFromWorker(Worker client) async {
    try {
      await client.request(const _ClearBreadcrumbsRequest());
    } catch (exception, stackTrace) {
      internalLogger.error(
        'Android core worker failed to clear breadcrumbs',
        error: exception,
        stackTrace: stackTrace,
      );
      if (_config.automatedTestMode) {
        rethrow;
      }
    }
  }

  FutureOr<void> setUser(SentryUser? user) {
    if (_isClosed) return null;

    final normalizedUserJson = user == null
        ? null
        : normalize(user.toJson()) as Map<String, dynamic>;
    final client = _worker;
    if (client == null) {
      _setUser(
        normalizedUserJson,
        automatedTestMode: _config.automatedTestMode,
      );
      return null;
    }

    return _setUserFromWorker(client, normalizedUserJson);
  }

  Future<void> _setUserFromWorker(
    Worker client,
    Map<String, dynamic>? normalizedUserJson,
  ) async {
    try {
      await client.request(_SetUserRequest(normalizedUserJson));
    } catch (exception, stackTrace) {
      internalLogger.error(
        'Android core worker failed to set user',
        error: exception,
        stackTrace: stackTrace,
      );
      if (_config.automatedTestMode) {
        rethrow;
      }
    }
  }

  FutureOr<void> setContexts(String key, dynamic value) {
    if (_isClosed) return null;

    final normalizedValue = normalize(value);
    final client = _worker;
    if (client == null) {
      _setContexts(
        key,
        normalizedValue,
        automatedTestMode: _config.automatedTestMode,
      );
      return null;
    }

    return _setContextsFromWorker(client, key, normalizedValue);
  }

  Future<void> _setContextsFromWorker(
    Worker client,
    String key,
    Object? normalizedValue,
  ) async {
    try {
      await client.request(_SetContextsRequest(key, normalizedValue));
    } catch (exception, stackTrace) {
      internalLogger.error(
        'Android core worker failed to set context',
        error: exception,
        stackTrace: stackTrace,
      );
      if (_config.automatedTestMode) {
        rethrow;
      }
    }
  }

  FutureOr<void> removeContexts(String key) {
    if (_isClosed) return null;

    final client = _worker;
    if (client == null) {
      _removeContexts(key, automatedTestMode: _config.automatedTestMode);
      return null;
    }

    return _removeContextsFromWorker(client, key);
  }

  Future<void> _removeContextsFromWorker(Worker client, String key) async {
    try {
      await client.request(_RemoveContextsRequest(key));
    } catch (exception, stackTrace) {
      internalLogger.error(
        'Android core worker failed to remove context',
        error: exception,
        stackTrace: stackTrace,
      );
      if (_config.automatedTestMode) {
        rethrow;
      }
    }
  }

  static void _entryPoint((SendPort, WorkerConfig) init) {
    final (host, config) = init;
    runWorker(
      config,
      host,
      _AndroidCoreWorkerHandler(config),
      requestExit: native.SentryFlutterPlugin.requestWorkerExit,
    );
  }
}

class _AndroidCoreWorkerHandler extends WorkerHandler {
  final WorkerConfig _config;
  Future<void> _queue = Future.value();

  _AndroidCoreWorkerHandler(this._config);

  @override
  FutureOr<void> onMessage(Object? msg) => _enqueue(() {
    switch (msg) {
      case _CaptureEnvelopeRequest request:
        final data = request.envelopeData.materialize().asUint8List();
        _captureEnvelope(data, automatedTestMode: _config.automatedTestMode);
      case _AddBreadcrumbRequest request:
        _addBreadcrumb(
          request.breadcrumb,
          request.networkDetail,
          automatedTestMode: _config.automatedTestMode,
        );
      case _ClearBreadcrumbsRequest _:
        _clearBreadcrumbs(automatedTestMode: _config.automatedTestMode);
      case _SetUserRequest request:
        _setUser(request.user, automatedTestMode: _config.automatedTestMode);
      case _SetContextsRequest request:
        _setContexts(
          request.key,
          request.value,
          automatedTestMode: _config.automatedTestMode,
        );
      case _RemoveContextsRequest request:
        _removeContexts(
          request.key,
          automatedTestMode: _config.automatedTestMode,
        );
      default:
        _unexpectedMessage(msg);
    }
  });

  @override
  FutureOr<Object?> onRequest(Object? payload) => _enqueue<Object?>(() {
    switch (payload) {
      case _LoadDebugImagesRequest request:
        return _loadDebugImageMaps(
          request.instructionAddresses,
          automatedTestMode: _config.automatedTestMode,
        );
      case _LoadContextsRequest _:
        return _loadContexts(automatedTestMode: _config.automatedTestMode);
      case _UpdateSessionForDroppedEventNonTerminatingRequest request:
        _updateSessionForDroppedEventNonTerminating(
          request.unhandled,
          automatedTestMode: _config.automatedTestMode,
        );
        return null;
      case _AddBreadcrumbRequest request:
        _addBreadcrumb(
          request.breadcrumb,
          request.networkDetail,
          automatedTestMode: _config.automatedTestMode,
        );
        return null;
      case _ClearBreadcrumbsRequest _:
        _clearBreadcrumbs(automatedTestMode: _config.automatedTestMode);
        return null;
      case _SetUserRequest request:
        _setUser(request.user, automatedTestMode: _config.automatedTestMode);
        return null;
      case _SetContextsRequest request:
        _setContexts(
          request.key,
          request.value,
          automatedTestMode: _config.automatedTestMode,
        );
        return null;
      case _RemoveContextsRequest request:
        _removeContexts(
          request.key,
          automatedTestMode: _config.automatedTestMode,
        );
        return null;
      default:
        return _unexpectedPayload(payload);
    }
  });

  /// Serializes worker actions so JNI calls run in request order.
  Future<T> _enqueue<T>(FutureOr<T> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  Object? _unexpectedPayload(Object? payload) {
    internalLogger.warning(
      '${_config.debugName}: unexpected payload type: $payload',
    );
    return null;
  }

  void _unexpectedMessage(Object? msg) {
    internalLogger.warning(
      '${_config.debugName}: unexpected message type: $msg',
    );
  }
}

class _CaptureEnvelopeRequest {
  final TransferableTypedData envelopeData;

  const _CaptureEnvelopeRequest(this.envelopeData);
}

class _UpdateSessionForDroppedEventNonTerminatingRequest {
  final bool unhandled;

  const _UpdateSessionForDroppedEventNonTerminatingRequest(this.unhandled);
}

class _LoadDebugImagesRequest {
  final List<String> instructionAddresses;

  const _LoadDebugImagesRequest(this.instructionAddresses);
}

class _LoadContextsRequest {
  const _LoadContextsRequest();
}

class _AddBreadcrumbRequest {
  final Map<String, dynamic> breadcrumb;
  final Map<String, dynamic>? networkDetail;

  const _AddBreadcrumbRequest(this.breadcrumb, this.networkDetail);
}

class _ClearBreadcrumbsRequest {
  const _ClearBreadcrumbsRequest();
}

class _SetUserRequest {
  final Map<String, dynamic>? user;

  const _SetUserRequest(this.user);
}

class _SetContextsRequest {
  final String key;
  final Object? value;

  const _SetContextsRequest(this.key, this.value);
}

class _RemoveContextsRequest {
  final String key;

  const _RemoveContextsRequest(this.key);
}

void _captureEnvelope(
  Uint8List envelopeData, {
  bool automatedTestMode = false,
}) {
  JObject? id;
  JByteArray? byteArray;
  try {
    byteArray = toJByteArray(envelopeData);
    id = native.InternalSentrySdk.captureEnvelopeNonTerminating(byteArray);

    if (id == null) {
      internalLogger.error(
        'Native Android SDK returned null when capturing envelope',
      );
    }
  } catch (exception, stackTrace) {
    internalLogger.error(
      'Failed to capture envelope',
      error: exception,
      stackTrace: stackTrace,
    );
    if (automatedTestMode) {
      rethrow;
    }
  } finally {
    byteArray?.release();
    id?.release();
  }
}

void _updateSessionForDroppedEventNonTerminating(
  bool unhandled, {
  bool automatedTestMode = false,
}) {
  try {
    native.InternalSentrySdk.updateSessionForDroppedEventNonTerminating(
      unhandled,
    );
  } catch (exception, stackTrace) {
    internalLogger.error(
      'Failed to update session for dropped event',
      error: exception,
      stackTrace: stackTrace,
    );
    if (automatedTestMode) {
      rethrow;
    }
  }
}

List<DebugImage>? _loadDebugImages(
  List<String> instructionAddresses, {
  bool automatedTestMode = false,
}) {
  final debugImageMaps = _loadDebugImageMaps(
    instructionAddresses,
    automatedTestMode: automatedTestMode,
  );
  return debugImageMaps?.map(DebugImage.fromJson).toList(growable: false);
}

List<Map<String, dynamic>>? _loadDebugImageMaps(
  List<String> instructionAddresses, {
  bool automatedTestMode = false,
}) {
  JSet<JString>? instructionAddressSet;
  final instructionAddressJStrings = <JString>[];
  JByteArray? imagesUtf8JsonBytes;

  try {
    for (final instructionAddress in instructionAddresses) {
      instructionAddressJStrings.add(instructionAddress.toJString());
    }

    instructionAddressSet = instructionAddressJStrings.toJSet();

    imagesUtf8JsonBytes = native.SentryFlutterPlugin.loadDebugImagesAsBytes(
      instructionAddressSet,
    );
    if (imagesUtf8JsonBytes == null) return null;

    final byteRange = imagesUtf8JsonBytes.getRange(
      0,
      imagesUtf8JsonBytes.length,
    );
    final bytes = Uint8List.view(
      byteRange.buffer,
      byteRange.offsetInBytes,
      byteRange.length,
    );
    return decodeUtf8JsonListOfMaps(bytes);
  } catch (exception, stackTrace) {
    internalLogger.error(
      'JNI: Failed to load debug images',
      error: exception,
      stackTrace: stackTrace,
    );
    if (automatedTestMode) {
      rethrow;
    }
  } finally {
    for (final js in instructionAddressJStrings) {
      js.release();
    }
    instructionAddressSet?.release();
    imagesUtf8JsonBytes?.release();
  }

  return null;
}

Map<String, dynamic>? _loadContexts({bool automatedTestMode = false}) {
  JByteArray? contextsUtf8JsonBytes;

  try {
    contextsUtf8JsonBytes = native.SentryFlutterPlugin.loadContextsAsBytes();
    if (contextsUtf8JsonBytes == null) return null;

    final byteRange = contextsUtf8JsonBytes.getRange(
      0,
      contextsUtf8JsonBytes.length,
    );
    final bytes = Uint8List.view(
      byteRange.buffer,
      byteRange.offsetInBytes,
      byteRange.length,
    );
    return decodeUtf8JsonMap(bytes);
  } catch (exception, stackTrace) {
    internalLogger.error(
      'JNI: Failed to load contexts',
      error: exception,
      stackTrace: stackTrace,
    );
    if (automatedTestMode) {
      rethrow;
    }
  } finally {
    contextsUtf8JsonBytes?.release();
  }

  return null;
}

void _addBreadcrumb(
  Map<String, dynamic> normalizedBreadcrumbJson,
  Map<String, dynamic>? normalizedNetworkDetailJson, {
  bool automatedTestMode = false,
}) {
  JByteArray? jBytes;
  JByteArray? jNetworkDetailBytes;
  try {
    jBytes = _jsonToJByteArray(normalizedBreadcrumbJson);
    if (normalizedNetworkDetailJson == null) {
      native.SentryFlutterPlugin.addBreadcrumbFromJsonBytes(jBytes);
    } else {
      // Sent together in a single call so the native SDK can attach the
      // network detail as a Hint on the very same addBreadcrumb call -
      // there is no separate call (and therefore no window) in which the
      // breadcrumb could land on Scope without its detail.
      jNetworkDetailBytes = _jsonToJByteArray(normalizedNetworkDetailJson);
      native.SentryFlutterPlugin.addBreadcrumbFromJsonBytes$1(
        jBytes,
        jNetworkDetailBytes,
      );
    }
  } catch (exception, stackTrace) {
    internalLogger.error(
      'JNI: Failed to add breadcrumb',
      error: exception,
      stackTrace: stackTrace,
    );
    if (automatedTestMode) {
      rethrow;
    }
  } finally {
    jBytes?.release();
    jNetworkDetailBytes?.release();
  }
}

void _clearBreadcrumbs({bool automatedTestMode = false}) {
  try {
    native.Sentry.clearBreadcrumbs();
  } catch (exception, stackTrace) {
    internalLogger.error(
      'JNI: Failed to clear breadcrumbs',
      error: exception,
      stackTrace: stackTrace,
    );
    if (automatedTestMode) {
      rethrow;
    }
  }
}

void _setUser(
  Map<String, dynamic>? normalizedUserJson, {
  bool automatedTestMode = false,
}) {
  JByteArray? jBytes;
  try {
    if (normalizedUserJson == null) {
      native.SentryFlutterPlugin.userFromJsonBytes = null;
    } else {
      jBytes = _jsonToJByteArray(normalizedUserJson);
      native.SentryFlutterPlugin.userFromJsonBytes = jBytes;
    }
  } catch (exception, stackTrace) {
    internalLogger.error(
      'JNI: Failed to set user',
      error: exception,
      stackTrace: stackTrace,
    );
    if (automatedTestMode) {
      rethrow;
    }
  } finally {
    jBytes?.release();
  }
}

void _setContexts(
  String key,
  Object? normalizedValue, {
  bool automatedTestMode = false,
}) {
  JString? jKey;
  JByteArray? jBytes;
  try {
    jKey = key.toJString();
    jBytes = _jsonToJByteArray(normalizedValue);

    native.SentryFlutterPlugin.setContextFromJsonBytes(jKey, jBytes);
  } catch (exception, stackTrace) {
    internalLogger.error(
      'JNI: Failed to set context',
      error: exception,
      stackTrace: stackTrace,
    );
    if (automatedTestMode) {
      rethrow;
    }
  } finally {
    jKey?.release();
    jBytes?.release();
  }
}

void _removeContexts(String key, {bool automatedTestMode = false}) {
  JString? jKey;
  try {
    jKey = key.toJString();
    native.SentryFlutterPlugin.removeContext(jKey);
  } catch (exception, stackTrace) {
    internalLogger.error(
      'JNI: Failed to remove context',
      error: exception,
      stackTrace: stackTrace,
    );
    if (automatedTestMode) {
      rethrow;
    }
  } finally {
    jKey?.release();
  }
}

/// [normalizedValue] must already have been passed through [normalize].
JByteArray _jsonToJByteArray(Object? normalizedValue) =>
    toJByteArray(encodeUtf8Json(normalizedValue));
