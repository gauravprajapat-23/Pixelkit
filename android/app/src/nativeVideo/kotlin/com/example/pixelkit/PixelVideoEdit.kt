package com.example.pixelkit

import android.app.Activity
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.media3.common.util.UnstableApi
import com.example.pixelkit.spike.LocalVideoTransformer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs

/** Opt-in development registration; no release dependency on Media3. */
@UnstableApi
class PixelVideoEdit(activity: Activity, messenger: BinaryMessenger) : AutoCloseable {
    private val context = activity.applicationContext
    private val channel = MethodChannel(messenger, "pixelkit/video_edit")
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val transformer = LocalVideoTransformer(context)
    private val closed = AtomicBoolean(false)
    private var active: Request? = null
    private var cooldownUntil = 0L
    private val ownedStages = linkedSetOf<String>()
    private var profileAvailable: Boolean? = null // Worker only.

    private class Failure(val code: String) : IOException()
    private enum class Stage { probing, transforming, staging }
    private class Request(
        val sourceToken: String, val edit: LocalVideoTransformer.Edit, val reply: MethodChannel.Result,
    ) {
        var stage = Stage.probing // Main thread only.
        val cancelled = AtomicBoolean(false)
    }

    init {
        worker.execute {
            try {
                val scratch = privateDirectory(SCRATCH_DIRECTORY, create = false)
                val cutoff = System.currentTimeMillis() - 24 * 60 * 60 * 1000L
                scratch.listFiles()?.forEach {
                    if (scratchFile(it, scratch) && it.lastModified() < cutoff) remove(it)
                }
            } catch (_: Exception) {
                // Best effort cleanup of old, unexposed transform scratch.
            }
        }
        channel.setMethodCallHandler { call, reply ->
            when (call.method) {
                "available" -> worker.execute {
                    val ready = codecsAvailable()
                    main.post { if (!closed.get()) reply.success(ready) }
                }
                "edit" -> start(call.arguments as? Map<*, *>, reply)
                "cancel" -> {
                    cancelCurrent()
                    reply.success(null)
                }
                "release" -> release((call.arguments as? Map<*, *>)?.get("token"), reply)
                else -> reply.notImplemented()
            }
        }
    }

    private fun codecsAvailable(): Boolean {
        profileAvailable?.let { return it }
        val available = try {
            val profiles = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            listOf(AVC, AAC).all { mime ->
                profiles.any { it.isEncoder && it.supportedTypes.any { type -> type.equals(mime, true) } } &&
                    profiles.any { !it.isEncoder && it.supportedTypes.any { type -> type.equals(mime, true) } }
            }
        } catch (_: RuntimeException) {
            false
        }
        profileAvailable = available
        return available
    }

    private fun start(args: Map<*, *>?, reply: MethodChannel.Result) {
        if (closed.get()) return
        if (active != null || SystemClock.elapsedRealtime() < cooldownUntil) {
            reply.error("busy", null, null)
            return
        }
        if (ownedStages.size >= MAX_STAGE_COUNT) {
            reply.error("storage", null, null)
            return
        }
        val token = args?.get("sourceToken") as? String
        val edit = parseEdit(args?.get("plan") as? Map<*, *>)
        if (token == null || !TOKEN.matches(token) || edit == null) {
            reply.error("invalidRequest", null, null)
            return
        }
        val request = Request(token, edit, reply)
        active = request
        worker.execute {
            var source: LocalVideoTransformer.Source? = null
            var code = "failed"
            try {
                checkpoint(request)
                if (!codecsAvailable()) throw Failure("unsupported")
                val local = privateFile(INPUT_DIRECTORY, request.sourceToken)
                if (local.length() !in 1..MAX_BYTES || VideoIntakePolicy.checkContainer(local) != null) {
                    throw Failure("invalidSource")
                }
                source = inspect(local, request)
                checkpoint(request)
            } catch (failure: Failure) {
                code = failure.code
            } catch (_: Exception) {
                code = "invalidSource"
            }
            main.post {
                if (active !== request) return@post
                if (request.cancelled.get()) finish(request, "cancelled")
                else if (source == null) finish(request, code)
                else transform(request, source)
            }
        }
    }

    private fun transform(request: Request, source: LocalVideoTransformer.Source) {
        request.stage = Stage.transforming
        try {
            transformer.start(source, request.edit, object : LocalVideoTransformer.Callback {
                override fun success(result: LocalVideoTransformer.Result) {
                    if (active !== request || request.cancelled.get() || closed.get()) {
                        discardScratch(result.privateFile)
                        if (active === request) finish(request, "cancelled")
                        return
                    }
                    request.stage = Stage.staging
                    worker.execute { finishOutput(request, result) }
                }

                override fun failure(reason: LocalVideoTransformer.Problem) {
                    if (active === request) finish(request, reason.name)
                }
            })
        } catch (_: RuntimeException) {
            finish(request, "failed")
        }
    }

    private fun finishOutput(request: Request, result: LocalVideoTransformer.Result) {
        var stage: File? = null
        var receipt: Map<String, Any>? = null
        var code = "verification"
        try {
            checkpoint(request)
            val scratch = privateDirectory(SCRATCH_DIRECTORY, create = false)
            val source = result.privateFile.canonicalFile
            if (!scratchFile(source, scratch) ||
                result.byteCount !in 1..MAX_BYTES ||
                source.length() != result.byteCount ||
                VideoIntakePolicy.checkContainer(source) != null
            ) throw Failure("verification")
            val cache = privateDirectory(OUTPUT_DIRECTORY, create = true)
            val token = UUID.randomUUID().toString()
            val destination = PixelTemporaryCachePolicy.process.createOwned(cache, token)
            stage = destination
            checkpoint(request)
            // Same private cache volume. The replacement is our own reserved
            // empty stage; no external destination or existing user file is touched.
            if (!source.renameTo(destination)) throw Failure("storage")
            if (destination.length() != result.byteCount) throw Failure("verification")
            checkpoint(request)
            receipt = mapOf(
                "token" to token,
                "path" to destination.absolutePath,
                "mimeType" to "video/mp4",
                "byteCount" to result.byteCount,
                "durationMs" to result.actualDurationMs,
                "width" to result.displayWidth,
                "height" to result.displayHeight,
                "hasAudio" to result.hasAudio,
            )
        } catch (failure: Failure) {
            code = failure.code
        } catch (_: IOException) {
            code = "storage"
        } catch (_: Exception) {
            code = "verification"
        } finally {
            discardScratch(result.privateFile)
            if (receipt == null) stage?.let(PixelTemporaryCachePolicy.process::releaseOwned)
        }
        main.post {
            if (active !== request || request.cancelled.get() || closed.get()) {
                if (receipt != null) stage?.let(PixelTemporaryCachePolicy.process::releaseOwned)
                if (active === request) finish(request, "cancelled")
                return@post
            }
            if (receipt != null && stage != null) ownedStages.add(stage.name)
            finish(request, code, receipt)
        }
    }

    private fun inspect(file: File, request: Request): LocalVideoTransformer.Source {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(file.path)
            checkpoint(request)
            if (extractor.trackCount !in 1..2 || extractor.drmInitData != null ||
                !extractor.psshInfo.isNullOrEmpty()
            ) throw Failure("unsupported")
            var video: MediaFormat? = null
            var audio: MediaFormat? = null
            repeat(extractor.trackCount) { track ->
                checkpoint(request)
                val format = extractor.getTrackFormat(track)
                when (format.getString(MediaFormat.KEY_MIME)) {
                    AVC -> if (video == null) video = format else throw Failure("unsupported")
                    AAC -> if (audio == null) audio = format else throw Failure("unsupported")
                    else -> throw Failure("unsupported")
                }
                extractor.selectTrack(track)
                try {
                    extractor.seekTo(0, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
                    if (extractor.sampleTrackIndex != track ||
                        (extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_ENCRYPTED) != 0 ||
                        (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.P &&
                            extractor.sampleSize !in 1..file.length())
                    ) throw Failure("unsupported")
                } finally {
                    extractor.unselectTrack(track)
                }
            }
            val format = video ?: throw Failure("unsupported")
            val width = format.getInteger(MediaFormat.KEY_WIDTH)
            val height = format.getInteger(MediaFormat.KEY_HEIGHT)
            if (!VideoIntakePolicy.dimensionsAllowed(width, height)) throw Failure("unsupported")
            val rotation = format.integerOr(MediaFormat.KEY_ROTATION, 0)
            if (rotation % 90 != 0) throw Failure("unsupported")
            val transfer = format.integerOr(MediaFormat.KEY_COLOR_TRANSFER, 0)
            if (transfer == MediaFormat.COLOR_TRANSFER_ST2084 || transfer == MediaFormat.COLOR_TRANSFER_HLG) {
                throw Failure("unsupported")
            }
            val videoUs = format.longOr(MediaFormat.KEY_DURATION, 0L)
            val audioUs = audio?.longOr(MediaFormat.KEY_DURATION, 0L) ?: videoUs
            if (videoUs !in 250_000..300_000_000 || audioUs !in 1..300_000_000 ||
                abs(videoUs - audioUs) > 350_000
            ) throw Failure("unsupported")
            val displayHeight = if (rotation % 180 == 0) height else width
            val source = LocalVideoTransformer.Source(file, (videoUs + 999) / 1000, displayHeight, audio != null)
            if (request.edit is LocalVideoTransformer.Edit.Compress &&
                request.edit.maxHeight > source.displayHeight
            ) throw Failure("invalidRequest")
            return source
        } finally {
            extractor.release()
        }
    }

    private fun MediaFormat.integerOr(key: String, default: Int): Int =
        if (containsKey(key)) getInteger(key) else default
    private fun MediaFormat.longOr(key: String, default: Long): Long =
        if (containsKey(key)) getLong(key) else default

    private fun parseEdit(plan: Map<*, *>?): LocalVideoTransformer.Edit? {
        fun value(key: String): Long? = when (val n = plan?.get(key)) {
            is Int -> n.toLong()
            is Long -> n
            else -> null
        }
        return when (plan?.get("kind")) {
            "trim" -> {
                val start = value("startMs") ?: return null
                val end = value("endMs") ?: return null
                if (start < 0 || end !in 250..300_000 || start > end - 250) return null
                LocalVideoTransformer.Edit.Trim(start, end)
            }
            "compress" -> {
                val height = value("maxDisplayedHeight") ?: return null
                val bitrate = value("videoBitrateBitsPerSecond") ?: return null
                if (height !in setOf(360L, 480L, 720L, 1080L) ||
                    bitrate !in 250_000..12_000_000
                ) return null
                LocalVideoTransformer.Edit.Compress(height.toInt(), bitrate.toInt())
            }
            else -> null
        }
    }

    private fun privateDirectory(name: String, create: Boolean): File {
        val root = context.cacheDir.canonicalFile
        val dir = File(root, name)
        if (dir.canonicalFile != dir || (create && !dir.isDirectory && !dir.mkdirs())) {
            throw Failure("storage")
        }
        return dir
    }

    private fun privateFile(dir: String, token: String): File {
        if (!TOKEN.matches(token)) throw Failure("invalidSource")
        val file = File(privateDirectory(dir, create = false), token)
        if (file.canonicalFile != file || !file.isFile) throw Failure("invalidSource")
        return file
    }

    private fun discardScratch(file: File) {
        try {
            val directory = privateDirectory(SCRATCH_DIRECTORY, create = false)
            if (scratchFile(file.canonicalFile, directory)) remove(file)
        } catch (_: Exception) {
            // Bounded scratch pruning can retry.
        }
    }

    private fun scratchFile(file: File, parent: File): Boolean =
        file.parentFile == parent && file.canonicalFile == file && file.name.endsWith(".mp4") &&
            TOKEN.matches(file.name.removeSuffix(".mp4")) && file.isFile

    private fun release(raw: Any?, reply: MethodChannel.Result) {
        val token = raw as? String
        if (token == null || !TOKEN.matches(token) || token !in ownedStages) {
            reply.error("invalidRequest", null, null)
            return
        }
        worker.execute {
            val removed = try {
                val file = File(privateDirectory(OUTPUT_DIRECTORY, create = false), token)
                PixelTemporaryCachePolicy.process.releaseOwned(file)
            } catch (_: Exception) {
                false
            }
            main.post {
                if (!closed.get()) {
                    if (removed) {
                        ownedStages.remove(token)
                        reply.success(null)
                    } else reply.error("storage", null, null)
                }
            }
        }
    }

    private fun remove(file: File): Boolean =
        try { file.delete() } catch (_: SecurityException) { false }

    private fun checkpoint(request: Request) {
        if (request.cancelled.get() || closed.get()) throw Failure("cancelled")
    }

    private fun cancelCurrent() {
        val request = active ?: return
        request.cancelled.set(true)
        if (request.stage == Stage.transforming) {
            transformer.cancel()
        }
    }

    private fun finish(request: Request, code: String, result: Map<String, Any>? = null) {
        if (active !== request) return
        active = null
        if (request.stage != Stage.probing) cooldownUntil = SystemClock.elapsedRealtime() + COOLDOWN_MS
        if (closed.get()) return
        if (request.cancelled.get()) request.reply.error("cancelled", null, null)
        else if (result != null) request.reply.success(result)
        else request.reply.error(code, null, null)
    }

    override fun close() {
        channel.setMethodCallHandler(null)
        closed.set(true)
        cancelCurrent()
        transformer.close()
        active = null
        worker.shutdown()
    }

    private companion object {
        const val COOLDOWN_MS = 350L
        const val MAX_STAGE_COUNT = 4
        const val MAX_BYTES = 64L * 1024 * 1024
        const val INPUT_DIRECTORY = "pixelkit_video_input"
        const val OUTPUT_DIRECTORY = "pixelkit_output"
        const val SCRATCH_DIRECTORY = "pixelkit_video_spike"
        const val AVC = "video/avc"
        const val AAC = "audio/mp4a-latm"
        val TOKEN = Regex("[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}")
    }
}
