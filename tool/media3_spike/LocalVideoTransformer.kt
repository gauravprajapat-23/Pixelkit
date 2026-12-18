// Android-only capability adapter. Not registered in the application.
package com.example.pixelkit.spike

import android.content.Context
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import kotlin.math.abs

@UnstableApi
internal class LocalVideoTransformer(private val context: Context) {
    data class Source(val local: File, val durationMs: Long, val displayHeight: Int, val hasAudio: Boolean)

    sealed interface Edit {
        data class Trim(val fromMs: Long, val untilMs: Long) : Edit
        data class Compress(val maxHeight: Int, val bitrateBps: Int) : Edit
    }

    enum class Problem { busy, invalidRequest, unsupported, storage, cancelled, verification, failed, closed }
    data class Result(
        val privateFile: File, val byteCount: Long,
        val displayWidth: Int, val displayHeight: Int,
        val actualDurationMs: Long, val hasAudio: Boolean,
    )
    interface Callback {
        fun success(result: Result)
        fun failure(reason: Problem)
    }

    private class RequestRejected(val reason: Problem) : Exception()
    private class Run(
        val output: File, val expectedMs: Long, val maxHeight: Int?, val hasAudio: Boolean,
        val callback: Callback,
    ) {
        var transformer: Transformer? = null
        var verificationStarted = false
        var monitor: Runnable? = null
    }

    private val main = Handler(Looper.getMainLooper())
    private val verifyWorker = Executors.newSingleThreadExecutor()
    private var active: Run? = null
    private var closed = false

    // All handlers including Transformer callbacks run on the main looper.
    fun start(source: Source, edit: Edit, callback: Callback) {
        check(Looper.myLooper() == main.looper)
        if (closed) {
            callback.failure(Problem.closed)
            return
        }
        if (active != null) {
            callback.failure(Problem.busy)
            return
        }
        val root = context.cacheDir.canonicalFile
        val inputRoot = File(root, "pixelkit_video_input").canonicalFile
        val local = try {
            source.local.canonicalFile
        } catch (_: Exception) {
            callback.failure(Problem.invalidRequest)
            return
        }
        if (local != source.local.absoluteFile || local.parentFile != inputRoot ||
            !TOKEN.matches(local.name) || !local.isFile ||
            local.length() !in 1..MAX_BYTES || source.durationMs !in 250..300_000
        ) {
            callback.failure(Problem.invalidRequest)
            return
        }

        var run: Run? = null
        try {
            val edited = MediaItem.Builder().setUri(Uri.fromFile(local)).setMimeType(MimeTypes.VIDEO_MP4)
            val requestedMs: Long
            val maxHeight: Int?
            when (edit) {
                is Edit.Trim -> {
                    if (edit.fromMs !in 0 until edit.untilMs || edit.untilMs > source.durationMs ||
                        edit.untilMs - edit.fromMs < 250
                    ) throw RequestRejected(Problem.invalidRequest)
                    requestedMs = edit.untilMs - edit.fromMs
                    maxHeight = null
                    edited.setClippingConfiguration(
                        MediaItem.ClippingConfiguration.Builder()
                            .setStartPositionMs(edit.fromMs)
                            .setEndPositionMs(edit.untilMs)
                            .setStartsAtKeyFrame(false)
                            .build(),
                    )
                }
                is Edit.Compress -> {
                    if (edit.maxHeight !in HEIGHTS || edit.maxHeight > source.displayHeight ||
                        edit.bitrateBps !in 250_000..12_000_000
                    ) throw RequestRejected(Problem.invalidRequest)
                    requestedMs = source.durationMs
                    maxHeight = edit.maxHeight
                    val bytesEstimate = (edit.bitrateBps + if (source.hasAudio) 256_000L else 0L) *
                        requestedMs / 8000 + 1_048_576
                    if (bytesEstimate > MAX_BYTES) throw RequestRejected(Problem.storage)
                }
            }
            val outputRoot = File(root, "pixelkit_video_spike").canonicalFile
            if (outputRoot.parentFile != root || (!outputRoot.isDirectory && !outputRoot.mkdirs()) ||
                StatFs(outputRoot.path).availableBytes < MAX_BYTES + 16L * 1024 * 1024
            ) throw RequestRejected(Problem.storage)
            val output = File(outputRoot, "${UUID.randomUUID()}.mp4")
            if (output.exists()) throw RequestRejected(Problem.storage)
            val request = Run(output, requestedMs, maxHeight, source.hasAudio, callback)
            run = request
            active = request

            val listener = object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    if (active !== request || request.verificationStarted) return
                    request.verificationStarted = true
                    request.monitor?.let(main::removeCallbacks)
                    verifyWorker.execute {
                        val verified = try {
                            verify(request)
                        } catch (_: Exception) {
                            null
                        }
                        main.post {
                            if (active !== request) return@post
                            active = null
                            if (verified == null) {
                                request.output.delete()
                                request.callback.failure(Problem.verification)
                            } else {
                                request.callback.success(verified)
                            }
                        }
                    }
                }

                override fun onError(
                    composition: Composition, exportResult: ExportResult, exportException: ExportException,
                ) {
                    // The exception may include user paths. Keep it out of logs/messages.
                    fail(request, Problem.unsupported, cancelWorker = false)
                }
            }
            val encoder = DefaultEncoderFactory.Builder(context).setEnableFallback(false)
            if (edit is Edit.Compress) {
                encoder.setRequestedVideoEncoderSettings(
                    VideoEncoderSettings.Builder().setBitrate(edit.bitrateBps).build(),
                )
            }
            val transformer = Transformer.Builder(context)
                .setLooper(main.looper)
                .setVideoMimeType(MimeTypes.VIDEO_H264)
                .setAudioMimeType(MimeTypes.AUDIO_AAC)
                .setEncoderFactory(encoder.build())
                .experimentalSetTrimOptimizationEnabled(false)
                .addListener(listener)
                .build()
            request.transformer = transformer
            val item = EditedMediaItem.Builder(edited.build()).setRemoveAudio(false)
            if (maxHeight != null) {
                item.setEffects(Effects(emptyList(), listOf(Presentation.createForHeight(maxHeight))))
            }
            transformer.start(item.build(), output.path)
            val deadline = android.os.SystemClock.elapsedRealtime() + 180_000L
            val monitor = object : Runnable {
                override fun run() {
                    if (active !== request || request.verificationStarted) return
                    if (output.length() > MAX_BYTES) {
                        fail(request, Problem.storage)
                    } else if (android.os.SystemClock.elapsedRealtime() >= deadline) {
                        fail(request, Problem.failed)
                    } else {
                        main.postDelayed(this, 200)
                    }
                }
            }
            request.monitor = monitor
            main.postDelayed(monitor, 200)
        } catch (e: RequestRejected) {
            if (run == null) callback.failure(e.reason) else fail(run, e.reason)
        } catch (_: Exception) {
            if (run == null) callback.failure(Problem.failed) else fail(run, Problem.failed)
        }
    }

    private fun fail(run: Run, reason: Problem, cancelWorker: Boolean = true) {
        if (active !== run) return
        active = null
        run.monitor?.let(main::removeCallbacks)
        if (cancelWorker && !run.verificationStarted) {
            try { run.transformer?.cancel() } catch (_: Exception) { /* best effort */ }
        }
        // Deletes only the newly allocated, private output for this attempt.
        run.output.delete()
        run.callback.failure(reason)
    }

    fun cancel() {
        check(Looper.myLooper() == main.looper)
        active?.let { fail(it, Problem.cancelled) }
    }

    fun close() {
        check(Looper.myLooper() == main.looper)
        closed = true
        cancel()
        verifyWorker.shutdown()
    }

    private fun verify(run: Run): Result {
        val file = run.output
        val size = file.length()
        if (size !in 1..MAX_BYTES) throw RequestRejected(Problem.verification)
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(file.path)
            var width = 0
            var height = 0
            var durationUs = 0L
            var hasAudio = false
            var hasVideo = false
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME)
                if (format.durationUs() > durationUs) durationUs = format.durationUs()
                when (mime) {
                    MimeTypes.VIDEO_H264 -> {
                        if (hasVideo) throw RequestRejected(Problem.verification)
                        hasVideo = true
                        width = format.getInteger(MediaFormat.KEY_WIDTH)
                        height = format.getInteger(MediaFormat.KEY_HEIGHT)
                        val rotated = format.containsKey(MediaFormat.KEY_ROTATION) &&
                            abs(format.getInteger(MediaFormat.KEY_ROTATION)) % 180 == 90
                        if (rotated) {
                            val encodedWidth = width
                            width = height
                            height = encodedWidth
                        }
                    }
                    MimeTypes.AUDIO_AAC -> {
                        if (hasAudio) throw RequestRejected(Problem.verification)
                        hasAudio = true
                    }
                    else -> throw RequestRejected(Problem.verification)
                }
                extractor.selectTrack(i)
                if (extractor.sampleTime < 0 ||
                    (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && extractor.sampleSize <= 0)
                ) {
                    throw RequestRejected(Problem.verification)
                }
                extractor.unselectTrack(i)
            }
            val durationMs = durationUs / 1000
            if (!hasVideo || hasAudio != run.hasAudio || width <= 0 || height <= 0 ||
                durationMs <= 0 || abs(durationMs - run.expectedMs) > 350 ||
                (run.maxHeight != null && height > run.maxHeight)
            ) throw RequestRejected(Problem.verification)
            return Result(file, size, width, height, durationMs, hasAudio)
        } finally {
            extractor.release()
        }
    }

    private fun MediaFormat.durationUs(): Long =
        if (containsKey(MediaFormat.KEY_DURATION)) getLong(MediaFormat.KEY_DURATION) else 0L

    private companion object {
        const val MAX_BYTES = 64L * 1024 * 1024
        val HEIGHTS = setOf(360, 480, 720, 1080)
        val TOKEN = Regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
    }
}
