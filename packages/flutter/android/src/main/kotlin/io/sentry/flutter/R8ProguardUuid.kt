package io.sentry.flutter

import android.content.Context
import android.content.pm.PackageInfo
import android.os.Build
import io.sentry.EventProcessor
import io.sentry.Hint
import io.sentry.ILogger
import io.sentry.SentryEvent
import io.sentry.SentryLevel
import io.sentry.SentryOptions
import io.sentry.protocol.DebugImage
import io.sentry.protocol.DebugMeta
import java.io.BufferedInputStream
import java.io.EOFException
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Properties
import java.util.UUID
import java.util.zip.ZipFile

/**
 * Resolves the ProGuard UUID of an app minified by R8 from its R8 map ID, so
 * Java/Kotlin frames can be deobfuscated without the Sentry Android Gradle
 * Plugin (SAGP).
 *
 * R8 writes the same map ID into the header of `mapping.txt`
 * (`# pg_map_id: <id>`) and into the `~~R8{"backend":"dex",...,"pg-map-id":...}`
 * marker in every DEX file. sentry_dart_plugin uploads the mapping under
 * [uuidFromMapId] of the former; this reads the latter at runtime.
 *
 * The DEX header (checksum, signature) can't be used instead: Google Play's
 * automatic protection rewrites `classes.dex`, which changes both.
 */
internal object R8ProguardUuid {
  private const val CACHE_FILE_NAME = "io.sentry.flutter.r8-proguard-uuid"
  private const val DEBUG_META_PROPERTIES = "sentry-debug-meta.properties"
  private const val SAGP_PROGUARD_UUIDS = "io.sentry.ProguardUuids"
  private const val SAGP_BUNDLE_IDS = "io.sentry.bundle-ids"
  private const val JVM_SOURCE_BUNDLE_PREFIX = "sentry-jvm-source-bundle"
  private const val PROGUARD_IMAGE_TYPE = "proguard"

  /** Every map ID when there is more than one, for the current `SentryAndroid.init`. */
  private val holder = UuidHolder()

  /**
   * Configures the ProGuard UUID of [options], in order of precedence:
   * 1. An explicitly set [SentryOptions.proguardUuid]: left as is.
   * 2. SAGP's `io.sentry.ProguardUuids`: left for the native SDK to apply,
   *    since SAGP uploads the mapping under that UUID.
   * 3. The UUID of the R8 map ID in `classes.dex`.
   * 4. Otherwise nothing (ProGuard, DexGuard or no minification).
   *
   * Call from the options configuration of `SentryAndroid.init`. A result
   * cached for this app release is applied before this returns. Otherwise
   * `classes.dex` is read on a background thread, so events captured before
   * it finishes, on the first launch after an install or update, go out
   * without the ProGuard image.
   */
  fun configure(
    context: Context,
    options: SentryOptions,
  ) {
    if (!options.proguardUuid.isNullOrEmpty()) {
      return
    }
    val logger = options.logger
    val sagpDebugMeta = readSagpDebugMeta(context)
    if (!sagpDebugMeta?.getProperty(SAGP_PROGUARD_UUIDS).isNullOrBlank()) {
      logger.log(SentryLevel.DEBUG, "Using the ProGuard UUID of the Sentry Android Gradle Plugin.")
      return
    }

    holder.uuids = emptyList()
    options.addEventProcessor(MultipleProguardImagesProcessor(holder))

    val releaseKey =
      try {
        releaseKey(context)
      } catch (e: Exception) {
        logger.log(SentryLevel.WARNING, "Failed to read the app's package info.", e)
        return
      }
    val cache = Cache(File(context.cacheDir, CACHE_FILE_NAME))
    cache.read(releaseKey)?.let {
      apply(options, holder, it, sagpDebugMeta)
      return
    }

    // Off the calling thread, which is the app's startup path: even the
    // stored read seeks through the APK, and a compressed classes.dex is read
    // in full, which can take 150 ms or more for a large app.
    val apkPath = context.applicationInfo.sourceDir
    Thread({
      try {
        val mapIds = readMapIds(apkPath, logger)
        val entry = CacheEntry(mapIds.map(::uuidFromMapId), mapIds.map(::bundleIdFromMapId))
        // Also caches a miss, so a build without an R8 marker isn't scanned
        // again on every launch.
        cache.write(releaseKey, entry)
        apply(options, holder, entry, sagpDebugMeta)
      } catch (e: Exception) {
        logger.log(SentryLevel.WARNING, "Failed to read the R8 map ID.", e)
      }
    }, "SentryR8MapIdReader").apply {
      isDaemon = true
      start()
    }
  }

  /**
   * Every ProGuard UUID of the app: [SentryOptions.proguardUuid] first, then
   * any other R8 map ID. For events the native SDK doesn't capture, like
   * Dart `PlatformException`s, which only get the images added on the Dart
   * side.
   */
  fun proguardUuids(options: SentryOptions): List<String> = proguardUuids(options, holder)

  internal fun proguardUuids(
    options: SentryOptions,
    holder: UuidHolder,
  ): List<String> {
    val native = options.proguardUuid?.takeIf { it.isNotEmpty() }
    return (listOfNotNull(native) + holder.uuids).distinct()
  }

  private fun readMapIds(
    apkPath: String,
    logger: ILogger,
  ): List<String> {
    val fromTail =
      try {
        readMapIdsFromStoredDex(apkPath)
      } catch (e: Exception) {
        logger.log(SentryLevel.DEBUG, "Failed to read the stored classes.dex.", e)
        null
      }
    return fromTail ?: readMapIdsFromApk(apkPath)
  }

  internal fun apply(
    options: SentryOptions,
    holder: UuidHolder,
    uuids: List<String>,
  ) {
    if (uuids.isEmpty()) {
      options.logger.log(SentryLevel.DEBUG, "No R8 map ID found in classes.dex.")
      return
    }
    // The holder first: once options.proguardUuid is set, readers of
    // proguardUuids may stop asking. The native SDK adds the first one to its
    // events; the processor adds the others.
    if (uuids.size > 1) {
      holder.uuids = uuids
    }
    if (options.proguardUuid.isNullOrEmpty()) {
      options.proguardUuid = uuids[0]
    }
  }

  /**
   * Applies the ProGuard UUIDs of [entry], and the IDs of the Java/Kotlin
   * source bundles sentry_dart_plugin uploads with `upload_sources: true`. The
   * native SDK reports each bundle ID as a `jvm` debug image; a bundle that
   * was never uploaded only costs an unused image.
   *
   * The bundle IDs are skipped when SAGP's [sagpDebugMeta] has its own: the
   * native SDK applies those after this runs, and only while no bundle ID is
   * set, so adding ours would hide them.
   */
  internal fun apply(
    options: SentryOptions,
    holder: UuidHolder,
    entry: CacheEntry,
    sagpDebugMeta: Properties?,
  ) {
    // Before the ProGuard UUID, so an event that gets its image also gets the
    // source bundle's.
    if (sagpDebugMeta?.getProperty(SAGP_BUNDLE_IDS).isNullOrBlank()) {
      entry.bundleIds.forEach(options::addBundleId)
    }
    apply(options, holder, entry.uuids)
  }

  private fun readSagpDebugMeta(context: Context): Properties? =
    try {
      context.assets.open(DEBUG_META_PROPERTIES).use { input -> Properties().apply { load(input) } }
    } catch (_: IOException) {
      null
    }

  /** Identifies the installed build: an update or reinstall invalidates the cache. */
  private fun releaseKey(context: Context): String {
    val info: PackageInfo = context.packageManager.getPackageInfo(context.packageName, 0)
    val versionCode =
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        info.longVersionCode
      } else {
        @Suppress("DEPRECATION")
        info.versionCode.toLong()
      }
    // The leading version changes with the UUID derivation, so a cache
    // written by an older SDK is never reused.
    return "v4:${info.versionName}+$versionCode@${info.lastUpdateTime}"
  }

  internal class UuidHolder {
    @Volatile
    var uuids: List<String> = emptyList()
  }

  /**
   * With several distinct `"backend":"dex"` map IDs (rare), the native SDK
   * can only carry one ProGuard UUID, so each one is added as its own image.
   */
  internal class MultipleProguardImagesProcessor(
    private val holder: UuidHolder,
  ) : EventProcessor {
    override fun process(
      event: SentryEvent,
      hint: Hint,
    ): SentryEvent {
      val uuids = holder.uuids
      if (uuids.isEmpty()) return event
      val debugMeta = event.debugMeta ?: DebugMeta()
      val images = debugMeta.images ?: mutableListOf()
      for (uuid in uuids) {
        if (images.none { it.type == PROGUARD_IMAGE_TYPE && it.uuid == uuid }) {
          images.add(
            DebugImage().apply {
              type = PROGUARD_IMAGE_TYPE
              this.uuid = uuid
            },
          )
        }
      }
      debugMeta.images = images
      event.debugMeta = debugMeta
      return event
    }
  }

  // region DEX marker

  private const val MARKER_PREFIX = "~~R8{"
  private const val MAX_MARKER_LENGTH = 4096
  private const val MAX_STRING_IDS = 1 shl 24
  private const val DEX_HEADER_SIZE = 0x70
  private const val STRING_IDS_SIZE_OFFSET = 0x38
  private const val TILDE = '~'.code

  private val backendRegex = Regex("\"backend\"\\s*:\\s*\"dex\"")
  private val mapIdRegex = Regex("\"pg-map-id\"\\s*:\\s*\"([0-9a-fA-F]+)\"")

  /**
   * Returns the distinct map IDs of the `~~R8` markers with `"backend":"dex"`.
   * Markers with `"backend":"cf"` come from libraries that were minified
   * before being added to the app. Filtering on the whole marker also skips
   * literals like `"~~R8{"` that the SDK's own code puts into the string
   * table.
   */
  fun mapIdsOf(markers: List<String>): List<String> =
    markers
      .filter { it.startsWith(MARKER_PREFIX) && backendRegex.containsMatchIn(it) }
      .mapNotNull(::mapIdOf)
      .distinct()

  private fun mapIdOf(marker: String): String? {
    val match = mapIdRegex.find(marker) ?: return null
    return match.groupValues[1].lowercase()
  }

  /** Reads `classes.dex` of the APK at [apkPath] in full. The app's marker is in every DEX file. */
  fun readMapIdsFromApk(apkPath: String): List<String> =
    ZipFile(apkPath).use { zip ->
      val entry = zip.getEntry("classes.dex") ?: return emptyList()
      zip.getInputStream(entry).use { mapIdsOf(readR8MarkersFromStream(it)) }
    }

  /**
   * Reads the map IDs from the end of the string table when `classes.dex` is
   * stored uncompressed, as Play delivers it (under 1 ms for a 10 MB DEX).
   * Returns null if it's compressed or can't be located, so the caller falls
   * back to [readMapIdsFromApk].
   */
  fun readMapIdsFromStoredDex(apkPath: String): List<String>? =
    RandomAccessFile(apkPath, "r").use { file ->
      val dexOffset = ZipLocator.storedEntryOffset(file, "classes.dex") ?: return null
      mapIdsOf(readR8MarkersFromTail(file, dexOffset))
    }

  /**
   * Strings in a DEX are sorted, so the `~~` markers sit near the end of the
   * string table. Walks it backwards from the last string until one sorts
   * before `~`. Strings that sort after `~` (non-ASCII) can come last, so
   * those are skipped, and there's no fixed window: apps carry 19+ markers.
   */
  fun readR8MarkersFromTail(
    file: RandomAccessFile,
    dexOffset: Long,
  ): List<String> {
    val header = ByteArray(DEX_HEADER_SIZE)
    file.seek(dexOffset)
    file.readFully(header)
    val (stringIdsSize, stringIdsOffset) = parseHeader(header)

    val ids = ByteArray(stringIdsSize * 4)
    file.seek(dexOffset + stringIdsOffset)
    file.readFully(ids)
    val idBuffer = ByteBuffer.wrap(ids).order(ByteOrder.LITTLE_ENDIAN)

    val markers = mutableListOf<String>()
    val buffer = ByteArray(MAX_MARKER_LENGTH + 5)
    for (index in stringIdsSize - 1 downTo 0) {
      val dataOffset = idBuffer.getInt(index * 4).toLong() and 0xffffffffL
      file.seek(dexOffset + dataOffset)
      val read = file.read(buffer)
      if (read <= 0) throw EOFException()
      var pos = 0
      // Skip the ULEB128 UTF-16 length.
      while (pos < read && buffer[pos].toInt() and 0x80 != 0) pos++
      pos++
      if (pos >= read) continue
      val first = buffer[pos].toInt() and 0xff
      if (first == 0) {
        // The empty string sorts first; nothing before it.
        break
      }
      if (first < TILDE) break
      if (first > TILDE) continue // non-ASCII or DEL, sorts after '~'
      val end = (pos until read).firstOrNull { buffer[it].toInt() == 0 } ?: read
      markers.add(String(buffer, pos, end - pos, Charsets.ISO_8859_1))
    }
    return markers.filter { it.startsWith(MARKER_PREFIX) }
  }

  /**
   * Returns every string starting with `~~R8{` in the DEX read from [input],
   * in a single forward pass: the string IDs, then the string data in offset
   * order. Only the first byte of most strings is looked at.
   */
  fun readR8MarkersFromStream(input: InputStream): List<String> {
    val reader = StreamReader(BufferedInputStream(input))
    val (stringIdsSize, stringIdsOffset) = parseHeader(reader.readBytes(DEX_HEADER_SIZE))

    reader.skipTo(stringIdsOffset)
    val ids = ByteBuffer.wrap(reader.readBytes(stringIdsSize * 4)).order(ByteOrder.LITTLE_ENDIAN)
    val offsets = LongArray(stringIdsSize) { ids.getInt(it * 4).toLong() and 0xffffffffL }
    offsets.sort()

    val markers = mutableListOf<String>()
    for (offset in offsets) {
      if (offset < reader.position) continue // duplicate or malformed
      reader.skipTo(offset)
      reader.skipUleb128()
      if (reader.read() != TILDE) continue
      val string = reader.readCString(MAX_MARKER_LENGTH)
      if (string.startsWith(MARKER_PREFIX)) markers.add(string)
    }
    return markers
  }

  private fun parseHeader(header: ByteArray): Pair<Int, Long> {
    if (String(header, 0, 3, Charsets.ISO_8859_1) != "dex") {
      throw IOException("Not a DEX file")
    }
    val buffer = ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN)
    val size = buffer.getInt(STRING_IDS_SIZE_OFFSET)
    val offset = buffer.getInt(STRING_IDS_SIZE_OFFSET + 4).toLong() and 0xffffffffL
    if (size !in 0..MAX_STRING_IDS || offset < DEX_HEADER_SIZE) {
      throw IOException("Invalid DEX string IDs")
    }
    return size to offset
  }

  /** Reads a DEX forward, tracking the position. */
  private class StreamReader(
    private val input: InputStream,
  ) {
    var position = 0L
      private set

    fun read(): Int {
      val b = input.read()
      if (b < 0) throw EOFException()
      position++
      return b
    }

    fun readBytes(count: Int): ByteArray {
      val bytes = ByteArray(count)
      var read = 0
      while (read < count) {
        val n = input.read(bytes, read, count - read)
        if (n < 0) throw EOFException()
        read += n
      }
      position += count
      return bytes
    }

    fun skipTo(offset: Long) {
      var remaining = offset - position
      while (remaining > 0) {
        val skipped = input.skip(remaining)
        if (skipped <= 0) {
          read()
          remaining--
        } else {
          position += skipped
          remaining -= skipped
        }
      }
    }

    fun skipUleb128() {
      repeat(5) { if (read() and 0x80 == 0) return }
      throw IOException("Invalid ULEB128")
    }

    /** Reads the rest of a NUL-terminated `~` string. Markers are ASCII. */
    fun readCString(maxLength: Int): String {
      val builder = StringBuilder("~")
      while (builder.length < maxLength) {
        val b = read()
        if (b == 0) break
        builder.append(b.toChar())
      }
      return builder.toString()
    }
  }

  // endregion

  // region UUID

  /**
   * The UUID sentry_dart_plugin uploads the mapping under: the UUIDv3 of the
   * lowercased map ID, `UUID.nameUUIDFromBytes(mapId)`. Must match the
   * plugin's `proguardUuidFromMapId`.
   *
   * It's also how SAGP derives its UUID, from `pg_map_hash`. On current R8
   * that equals the 64 hex `pg_map_id`, so both produce the same UUID for the
   * same mapping. With the 7 hex ID of R8 before AGP 8.12, they differ.
   */
  fun uuidFromMapId(mapId: String): String {
    val name = mapId.lowercase().toByteArray(Charsets.UTF_8)
    return UUID.nameUUIDFromBytes(name).toString()
  }

  /**
   * The debug ID sentry_dart_plugin uploads the Java/Kotlin source bundle
   * under: the UUIDv3 of `sentry-jvm-source-bundle:<lowercased map ID>`,
   * `UUID.nameUUIDFromBytes(...)`. Must match the plugin's
   * `jvmSourceBundleIdFromMapId`. Distinct from [uuidFromMapId], so the
   * mapping and the bundle never share an ID.
   */
  fun bundleIdFromMapId(mapId: String): String {
    val name = ("$JVM_SOURCE_BUNDLE_PREFIX:" + mapId.lowercase()).toByteArray(Charsets.UTF_8)
    return UUID.nameUUIDFromBytes(name).toString()
  }

  // endregion

  internal class CacheEntry(
    val uuids: List<String>,
    val bundleIds: List<String>,
  )

  /**
   * Line 1: the release key. Line 2: the ProGuard UUIDs, line 3: the source
   * bundle IDs, each comma separated (empty if none).
   */
  internal class Cache(
    private val file: File,
  ) {
    fun read(releaseKey: String): CacheEntry? =
      try {
        val lines = file.readLines()
        if (lines.isNotEmpty() && lines[0] == releaseKey) {
          CacheEntry(split(lines.getOrNull(1)), split(lines.getOrNull(2)))
        } else {
          null
        }
      } catch (_: IOException) {
        null
      }

    private fun split(line: String?): List<String> = line.orEmpty().split(',').filter { it.isNotBlank() }

    fun write(
      releaseKey: String,
      entry: CacheEntry,
    ) {
      try {
        // Overwrites the entry of a previous release.
        file.writeText(
          "$releaseKey\n${entry.uuids.joinToString(",")}\n${entry.bundleIds.joinToString(",")}",
        )
      } catch (_: IOException) {
        // Only costs a rescan on the next launch.
      }
    }
  }
}

/** Finds where a stored (uncompressed) ZIP entry's data starts, without decompressing anything. */
internal object ZipLocator {
  private const val EOCD_SIGNATURE = 0x06054b50
  private const val CENTRAL_SIGNATURE = 0x02014b50
  private const val LOCAL_SIGNATURE = 0x04034b50
  private const val EOCD_SIZE = 22
  private const val MAX_COMMENT = 0xffff
  private const val METHOD_STORED = 0

  // Far above any real APK's central directory (about 100 bytes per entry).
  private const val MAX_CENTRAL_SIZE = 16L * 1024 * 1024

  /**
   * Returns the data offset of [name] if it's stored, or null if it's
   * compressed, missing or in a ZIP64 archive.
   */
  fun storedEntryOffset(
    file: RandomAccessFile,
    name: String,
  ): Long? {
    val length = file.length()
    val tailSize = minOf(length, (EOCD_SIZE + MAX_COMMENT).toLong()).toInt()
    val tail = ByteArray(tailSize)
    file.seek(length - tailSize)
    file.readFully(tail)
    val tailBuffer = ByteBuffer.wrap(tail).order(ByteOrder.LITTLE_ENDIAN)
    val tailOffset = length - tailSize
    // A signature can also appear inside the ZIP comment, so only accept a
    // record whose comment ends the file and whose central directory ends
    // right where the record starts.
    val eocd =
      (tailSize - EOCD_SIZE downTo 0).firstOrNull { pos ->
        if (tailBuffer.getInt(pos) != EOCD_SIGNATURE) return@firstOrNull false
        val commentLength = tailBuffer.getShort(pos + 20).toInt() and 0xffff
        val size = tailBuffer.getInt(pos + 12).toLong() and 0xffffffffL
        val offset = tailBuffer.getInt(pos + 16).toLong() and 0xffffffffL
        pos + EOCD_SIZE + commentLength == tailSize && offset + size == tailOffset + pos
      } ?: return null
    val entries = tailBuffer.getShort(eocd + 10).toInt() and 0xffff
    val centralSize = tailBuffer.getInt(eocd + 12).toLong() and 0xffffffffL
    val centralOffset = tailBuffer.getInt(eocd + 16).toLong() and 0xffffffffL
    if (centralOffset == 0xffffffffL || centralSize > MAX_CENTRAL_SIZE) return null

    val central = ByteArray(centralSize.toInt())
    file.seek(centralOffset)
    file.readFully(central)
    val buffer = ByteBuffer.wrap(central).order(ByteOrder.LITTLE_ENDIAN)
    val nameBytes = name.toByteArray(Charsets.UTF_8)
    var pos = 0
    repeat(entries) {
      if (pos + 46 > central.size || buffer.getInt(pos) != CENTRAL_SIGNATURE) return null
      val method = buffer.getShort(pos + 10).toInt() and 0xffff
      val nameLength = buffer.getShort(pos + 28).toInt() and 0xffff
      val extraLength = buffer.getShort(pos + 30).toInt() and 0xffff
      val commentLength = buffer.getShort(pos + 32).toInt() and 0xffff
      val localOffset = buffer.getInt(pos + 42).toLong() and 0xffffffffL
      if (nameLength == nameBytes.size &&
        central.copyOfRange(pos + 46, pos + 46 + nameLength).contentEquals(nameBytes)
      ) {
        if (method != METHOD_STORED || localOffset == 0xffffffffL) return null
        val local = ByteArray(30)
        file.seek(localOffset)
        file.readFully(local)
        val localBuffer = ByteBuffer.wrap(local).order(ByteOrder.LITTLE_ENDIAN)
        if (localBuffer.getInt(0) != LOCAL_SIGNATURE) return null
        val localName = localBuffer.getShort(26).toInt() and 0xffff
        val localExtra = localBuffer.getShort(28).toInt() and 0xffff
        return localOffset + 30 + localName + localExtra
      }
      pos += 46 + nameLength + extraLength + commentLength
    }
    return null
  }
}
