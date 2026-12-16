package com.example.pixelkit

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.OperationCanceledException
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.util.Locale
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** Bounded, read-only SAF intake for clear MP4 video. No playback or export capability implied. */
internal class PixelVideoInput(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "pixelkit/video_input")
    private val resolver = activity.applicationContext.contentResolver
    private val cache = File(activity.cacheDir, "pixelkit_video_input")
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private var selection: Selection? = null // Main thread only.

    private class Selection(val reply: MethodChannel.Result) {
        val cancelled = AtomicBoolean()
        val signal = CancellationSignal()
        var copying = false
    }

    private class Failure(val code: String) : IOException()
    private data class SourceMetadata(val name: String? = null, val size: Long? = null)
    private data class Probe(
        val width: Int, val height: Int, val durationMs: Long, val rotationDegrees: Int,
        val videoMimeType: String, val audioMimeType: String?,
    )

    init {
        worker.execute {
            val cutoff = System.currentTimeMillis() - RETAIN_MILLIS
            cache.listFiles()?.forEach {
                if (tokenPattern.matches(it.name) && it.isFile && it.lastModified() < cutoff) remove(it)
            }
        }
        channel.setMethodCallHandler { call, reply ->
            when (call.method) {
                "pickVideo" -> launch(call.argument<Boolean>("localOnly") == true, reply)
                "release" -> release(call.argument<String>("token"), reply)
                "cancel" -> {
                    cancelImport()
                    reply.success(null)
                }
                else -> reply.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun launch(localOnly: Boolean, reply: MethodChannel.Result) {
        if (selection != null) {
            reply.error("busy", null, null)
            return
        }
        selection = Selection(reply)
        try {
            activity.startActivityForResult(
                Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType(VideoIntakePolicy.MIME)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    .putExtra(Intent.EXTRA_LOCAL_ONLY, localOnly),
                PICK_VIDEO,
            )
        } catch (_: ActivityNotFoundException) {
            selection = null
            reply.error("unavailable", null, null)
        } catch (_: SecurityException) {
            selection = null
            reply.error("denied", null, null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_VIDEO) return false
        val current = selection ?: return true
        if (current.copying) return true
        if (resultCode != Activity.RESULT_OK || current.cancelled.get()) {
            selection = null
            current.reply.success(null)
            return true
        }
        val clip = data?.clipData
        val uri: Uri? = when {
            clip == null -> data?.data
            clip.itemCount == 1 -> clip.getItemAt(0).uri
            else -> null
        }
        if (uri == null || uri.scheme != "content" || uri.authority.isNullOrEmpty()) {
            selection = null
            current.reply.error("unavailable", null, null)
            return true
        }
        current.copying = true
        worker.execute { importVideo(uri, current) }
        return true
    }

    private fun importVideo(uri: Uri, current: Selection) {
        var stage: File? = null
        var receipt: Map<String, Any?>? = null
        var code: String? = null
        try {
            val metadata = sourceMetadata(uri, current.signal)
            if (metadata.size != null && metadata.size > VideoIntakePolicy.MAX_BYTES) throw Failure("oversized")
            val mime = try { resolver.getType(uri) } catch (_: RuntimeException) { null }
            if (!VideoIntakePolicy.metadataMatches(metadata.name, mime)) throw Failure("unsupported")
            checkpoint(current)
            if (!cache.isDirectory && !cache.mkdirs()) throw Failure("storage")
            val token = UUID.randomUUID().toString()
            val output = File(cache, token)
            if (!output.createNewFile()) throw Failure("storage")
            stage = output
            val length = copy(uri, output, current)
            checkpoint(current)
            VideoIntakePolicy.checkContainer(output)?.let { throw Failure(it) }
            val probe = probe(output, current)
            checkpoint(current)
            receipt = mapOf(
                "token" to token,
                "path" to output.absolutePath,
                "displayName" to VideoIntakePolicy.safeName(metadata.name),
                "mimeType" to VideoIntakePolicy.MIME,
                "byteCount" to length,
                "width" to probe.width,
                "height" to probe.height,
                "durationMs" to probe.durationMs,
                "rotationDegrees" to probe.rotationDegrees,
                "videoMimeType" to probe.videoMimeType,
                "audioMimeType" to probe.audioMimeType,
            )
        } catch (_: OperationCanceledException) {
            code = if (current.cancelled.get()) null else "unavailable"
        } catch (error: Failure) {
            code = error.code
        } catch (_: SecurityException) {
            code = "denied"
        } catch (_: IOException) {
            code = "storage"
        } catch (_: RuntimeException) {
            code = "unavailable"
        }
        if (receipt == null) stage?.let(::remove)
        main.post {
            if (selection !== current) {
                if (receipt != null) stage?.let(::remove)
                return@post
            }
            selection = null
            if (current.cancelled.get()) {
                if (receipt != null) stage?.let(::remove)
                current.reply.success(null)
            } else if (code != null) {
                current.reply.error(code, null, null)
            } else {
                current.reply.success(receipt)
            }
        }
    }

    private fun probe(file: File, current: Selection): Probe {
        val extractor = MediaExtractor()
        try {
            checkpoint(current)
            extractor.setDataSource(file.path)
            checkpoint(current)
            if (extractor.drmInitData != null || !extractor.psshInfo.isNullOrEmpty()) {
                throw Failure("protected")
            }
            if (extractor.trackCount !in 1..2) throw Failure("unsupported")
            var video: MediaFormat? = null
            var audio: MediaFormat? = null
            for (track in 0 until extractor.trackCount) {
                checkpoint(current)
                val format = extractor.getTrackFormat(track)
                val codec = format.getString(MediaFormat.KEY_MIME) ?: throw Failure("corrupt")
                if (!VideoIntakePolicy.validTrackCodec(codec)) throw Failure("unsupported")
                when {
                    codec.startsWith("video/") && video == null -> video = format
                    codec.startsWith("audio/") && audio == null -> audio = format
                    else -> throw Failure("unsupported")
                }
                extractor.selectTrack(track)
                try {
                    extractor.seekTo(0, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
                    if (extractor.sampleTrackIndex != track) throw Failure("corrupt")
                    if ((extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_ENCRYPTED) != 0) {
                        throw Failure("protected")
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
                        extractor.sampleSize !in 1..file.length()
                    ) throw Failure("corrupt")
                } finally {
                    extractor.unselectTrack(track)
                }
            }
            val videoFormat = video ?: throw Failure("unsupported")
            val width = videoFormat.getInteger(MediaFormat.KEY_WIDTH)
            val height = videoFormat.getInteger(MediaFormat.KEY_HEIGHT)
            if (!VideoIntakePolicy.dimensionsAllowed(width, height)) {
                throw Failure(if (width <= 0 || height <= 0) "corrupt" else "oversized")
            }
            val videoUs = videoFormat.durationUs()
            if (videoUs <= 0) throw Failure("corrupt")
            if (audio != null && audio.durationUs() <= 0) throw Failure("corrupt")
            if (maxOf(videoUs, audio?.durationUs() ?: 0L) > VideoIntakePolicy.MAX_DURATION_MS * 1000L) {
                throw Failure("oversized")
            }
            val duration = (videoUs + 999) / 1000
            checkpoint(current)
            val retriever = MediaMetadataRetriever()
            try {
                // Metadata only; no unbounded frame allocation.
                retriever.setDataSource(file.path)
                val containerMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                    ?.toLongOrNull() ?: throw Failure("corrupt")
                if (containerMs <= 0) throw Failure("corrupt")
                if (containerMs > VideoIntakePolicy.MAX_DURATION_MS) throw Failure("oversized")
                val reportedRotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
                val degrees = if (reportedRotation != null) reportedRotation.toIntOrNull() ?: throw Failure("corrupt")
                    else if (videoFormat.containsKey(MediaFormat.KEY_ROTATION)) videoFormat.getInteger(MediaFormat.KEY_ROTATION)
                    else 0
                val rotation = ((degrees % 360) + 360) % 360
                if (rotation !in setOf(0, 90, 180, 270)) throw Failure("unsupported")
                checkpoint(current)
                return Probe(
                    width, height, duration, rotation,
                    videoFormat.getString(MediaFormat.KEY_MIME) ?: throw Failure("corrupt"),
                    audio?.getString(MediaFormat.KEY_MIME),
                )
            } finally {
                retriever.release()
            }
        } catch (e: OperationCanceledException) {
            throw e
        } catch (e: Failure) {
            throw e
        } catch (_: IOException) {
            throw Failure("corrupt")
        } catch (_: RuntimeException) {
            throw Failure("corrupt")
        } finally {
            extractor.release()
        }
    }

    private fun MediaFormat.durationUs(): Long =
        if (containsKey(MediaFormat.KEY_DURATION)) getLong(MediaFormat.KEY_DURATION) else -1L

    private fun copy(uri: Uri, output: File, current: Selection): Long {
        checkpoint(current)
        val descriptor = try { resolver.openAssetFileDescriptor(uri, "r", current.signal) }
            catch (_: IOException) { throw Failure("unavailable") }
            ?: throw Failure("unavailable")
        descriptor.use {
            val input = try { descriptor.createInputStream() }
                catch (_: IOException) { throw Failure("unavailable") }
            input.use { source ->
                var written = 0L
                output.outputStream().buffered().use { sink ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        checkpoint(current)
                        val bytes = try { source.read(buffer) }
                            catch (_: IOException) { throw Failure("unavailable") }
                        if (bytes < 0) break
                        if (bytes == 0) throw Failure("unavailable")
                        written += bytes
                        if (written > VideoIntakePolicy.MAX_BYTES) throw Failure("oversized")
                        sink.write(buffer, 0, bytes)
                    }
                }
                return written
            }
        }
    }

    private fun sourceMetadata(uri: Uri, signal: CancellationSignal): SourceMetadata {
        return try {
            resolver.query(
                uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                null, null, null, signal,
            )?.use { row ->
                if (!row.moveToFirst()) return SourceMetadata()
                val name = row.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val size = row.getColumnIndex(OpenableColumns.SIZE)
                SourceMetadata(
                    if (name >= 0 && !row.isNull(name)) row.getString(name) else null,
                    if (size >= 0 && !row.isNull(size)) row.getLong(size) else null,
                )
            } ?: SourceMetadata()
        } catch (error: OperationCanceledException) {
            throw error
        } catch (_: RuntimeException) {
            SourceMetadata()
        }
    }

    private fun release(token: String?, reply: MethodChannel.Result) {
        if (token == null || !tokenPattern.matches(token)) {
            reply.error("unavailable", null, null)
            return
        }
        worker.execute {
            val file = File(cache, token)
            val removed = try {
                file.canonicalFile == File(cache.canonicalFile, token) &&
                    (!file.exists() || (file.isFile && remove(file)))
            } catch (_: Exception) {
                false
            }
            main.post {
                if (removed) reply.success(null)
                else reply.error("storage", null, null)
            }
        }
    }

    private fun remove(file: File): Boolean =
        try { file.delete() } catch (_: SecurityException) { false }

    private fun checkpoint(current: Selection) {
        if (current.cancelled.get()) throw OperationCanceledException()
    }

    private fun cancelImport() {
        val current = selection ?: return
        current.cancelled.set(true)
        if (current.copying) canceller.execute { current.signal.cancel() }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        cancelImport()
        selection = null
        worker.shutdown()
    }

    private companion object {
        const val PICK_VIDEO = 0x5A04
        const val RETAIN_MILLIS = 24 * 60 * 60 * 1000L
        val canceller = Executors.newSingleThreadExecutor()
        val tokenPattern = Regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
    }
}

/** Bounded top-level MP4 envelope validation; Android probes tracks separately. */
internal object VideoIntakePolicy {
    const val MIME = "video/mp4"
    const val MAX_BYTES = 64L * 1024 * 1024
    const val MAX_DURATION_MS = 5L * 60 * 1000
    private val allowedBrands = setOf(
        "isom", "iso2", "iso3", "iso4", "iso5", "iso6", "iso7", "iso8", "iso9",
        "mp41", "mp42", "avc1", "hvc1", "hev1", "dash", "M4V ", "MSNV", "AV01",
    )
    private val inputMime = setOf(null, "", "*/*", "video/*", "application/octet-stream", "application/mp4", MIME)
    private val codecPattern = Regex("(audio|video)/[a-z0-9.+-]{1,64}")

    fun validTrackCodec(codec: String): Boolean = codecPattern.matches(codec)

    fun dimensionsAllowed(width: Int, height: Int): Boolean =
        minOf(width, height) in 1..2160 && maxOf(width, height) in 1..3840

    fun metadataMatches(name: String?, type: String?): Boolean {
        val mime = type?.substringBefore(';')?.trim()?.lowercase(Locale.ROOT)
        val suffix = name.orEmpty().substringAfterLast('/').substringAfterLast('\\')
            .substringAfterLast('.', "").trim().lowercase(Locale.ROOT)
        return mime in inputMime && (suffix.isEmpty() || suffix == "mp4")
    }

    fun safeName(name: String?): String {
        val local = name.orEmpty().substringAfterLast('/').substringAfterLast('\\')
            .filterNot { it.isISOControl() || Character.getType(it) == Character.FORMAT.toInt() }
            .trim().trim('.').trim()
        val stem = if (local.endsWith(".mp4", ignoreCase = true)) local.dropLast(4) else local
        val compact = stem.take(86).let { if (it.lastOrNull()?.isHighSurrogate() == true) it.dropLast(1) else it }
            .trim().trimEnd('.').trim()
        return compact.ifEmpty { "selected-video" } + ".mp4"
    }

    fun checkContainer(file: File): String? = RandomAccessFile(file, "r").use { input ->
        val length = input.length()
        if (length > MAX_BYTES) return "oversized"
        if (length < 8) return "corrupt"
        var boxCount = 0
        var cursor = 0L
        var foundType = false
        var foundMovie = false
        var foundData = false
        while (cursor < length) {
            if (++boxCount > 4096 || length - cursor < 8) return "corrupt"
            input.seek(cursor)
            val sizeField = input.readInt().toLong() and 0xffffffffL
            val type = readType(input)
            if (!foundType && type != "ftyp" && type !in setOf("free", "skip", "wide")) {
                return "unsupported"
            }
            val header = if (sizeField == 1L) 16L else 8L
            if (length - cursor < header) return "corrupt"
            val size = when (sizeField) {
                0L -> length - cursor
                1L -> input.readLong()
                else -> sizeField
            }
            if (size < header || size > length - cursor) return "corrupt"
            val payload = size - header
            when (type) {
                "ftyp" -> {
                    if (foundType || cursor > 2048 || payload !in 8..4096 || payload % 4 != 0L) {
                        return "corrupt"
                    }
                    val major = readType(input)
                    if (major !in allowedBrands) return "unsupported"
                    foundType = true
                }
                "moov" -> {
                    if (foundMovie || payload == 0L) return "corrupt"
                    foundMovie = true
                }
                "mdat" -> {
                    if (payload > 0L) foundData = true
                }
                "pssh" -> return "protected"
            }
            cursor += size
        }
        if (!foundType || !foundMovie || !foundData) "corrupt" else null
    }

    private fun readType(input: RandomAccessFile): String {
        val raw = ByteArray(4)
        input.readFully(raw)
        return raw.toString(Charsets.US_ASCII)
    }
}
