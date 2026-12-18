package com.example.pixelkit

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.os.Handler
import android.os.Looper
import androidx.exifinterface.media.ExifInterface
import com.google.mlkit.common.MlKitException
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Isolated native candidate. Keep outside Android source sets until the
 * bundled dependency, notices, merged manifest and real device checks clear.
 * The Dart caller supplies only a current PixelKit private image token.
 */
internal class PixelTextRecognition(
    context: Context,
    messenger: BinaryMessenger,
) : AutoCloseable {
    private val storage = File(context.applicationContext.cacheDir, "pixelkit_input")
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "pixelkit/text_recognition")
    private var current: Request? = null // Main thread only.
    private var closed = false // Main thread only.

    private class Request(val reply: MethodChannel.Result) {
        val canceled = AtomicBoolean()
    }

    private class Failure(val code: String) : Exception()

    init {
        channel.setMethodCallHandler { call, reply ->
            when (call.method) {
                "available" -> reply.success(!closed)
                "recognize" -> {
                    val token = (call.arguments as? Map<*, *>)?.get("token") as? String
                    launch(token, reply)
                }
                "cancel" -> {
                    current?.canceled?.set(true)
                    reply.success(null)
                }
                else -> reply.notImplemented()
            }
        }
    }

    private fun launch(token: String?, reply: MethodChannel.Result) {
        when {
            closed -> reply.error("unavailable", null, null)
            current != null -> reply.error("busy", null, null)
            token == null || !tokenPattern.matches(token) -> reply.error("denied", null, null)
            else -> {
                val request = Request(reply)
                current = request
                worker.execute { recognize(token, request) }
            }
        }
    }

    override fun close() {
        channel.setMethodCallHandler(null)
        closed = true
        current?.canceled?.set(true)
        // The SDK may still read its Bitmap. Let completion recycle it before
        // shutting down the worker, and never deliver a result after detach.
        if (current == null) worker.shutdown()
    }

    private fun recognize(token: String, request: Request) {
        try {
            if (request.canceled.get()) {
                finish(request)
                return
            }
            val picture = localBitmap(token)
            if (request.canceled.get()) {
                picture.recycle()
                finish(request)
                return
            }
            val recognizer = try {
                TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
            } catch (e: Exception) {
                picture.recycle()
                throw e
            }
            try {
                recognizer.process(InputImage.fromBitmap(picture, 0))
                    .addOnCompleteListener(worker) { task ->
                        try {
                            if (request.canceled.get() || task.isCanceled) {
                                finish(request)
                            } else if (!task.isSuccessful) {
                                finish(request, code = failureCode(task.exception))
                            } else {
                                val text = task.result?.text
                                if (text == null || text.length > MAX_TEXT_UNITS) {
                                    finish(
                                        request,
                                        code = if (text == null) "recognitionFailed" else "resultTooLong",
                                    )
                                } else {
                                    finish(request, text = text)
                                }
                            }
                        } catch (_: Exception) {
                            finish(request, code = "recognitionFailed")
                        } finally {
                            try { recognizer.close() } catch (_: Exception) { /* Best effort. */ }
                            picture.recycle()
                        }
                    }
            } catch (e: Exception) {
                try { recognizer.close() } catch (_: Exception) { /* Best effort. */ }
                picture.recycle()
                throw e
            }
        } catch (e: Failure) {
            finish(request, code = e.code)
        } catch (_: SecurityException) {
            finish(request, code = "denied")
        } catch (_: IOException) {
            finish(request, code = "unavailable")
        } catch (e: Exception) {
            finish(request, code = failureCode(e))
        }
    }

    private fun localBitmap(token: String): Bitmap {
        val root = storage.canonicalFile
        val file = File(root, token).canonicalFile
        // Token is filename only, not an arbitrary path/URI. In particular
        // avoid cross-token aliases, sibling dirs, cloud content and originals.
        if (file.parentFile != root || file.name != token) throw Failure("denied")
        if (!file.isFile || !file.canRead()) throw Failure("unavailable")
        val length = file.length()
        if (length < 1) throw Failure("corruptInput")
        if (length > ImageIntakePolicy.maxBytes) throw Failure("inputTooLarge")
        val signature = file.inputStream().use { stream ->
            val header = ByteArray(12)
            var offset = 0
            while (offset < header.size) {
                val n = stream.read(header, offset, header.size - offset)
                if (n <= 0) break
                offset += n
            }
            ImageIntakePolicy.detectMime(header, offset)
        } ?: throw Failure("unsupportedImage")
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        if (bounds.outMimeType != signature || bounds.outWidth < 1 || bounds.outHeight < 1) {
            throw Failure("corruptInput")
        }
        if (bounds.outWidth > MAX_SOURCE_EDGE || bounds.outHeight > MAX_SOURCE_EDGE ||
            bounds.outWidth.toLong() * bounds.outHeight > MAX_SOURCE_PIXELS
        ) throw Failure("inputTooLarge")
        var sample = 1
        val edge = max(bounds.outWidth, bounds.outHeight)
        while ((edge + sample - 1) / sample > MAX_DECODE_EDGE) sample *= 2
        val decoded = BitmapFactory.decodeFile(file.path, BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }) ?: throw Failure("corruptInput")
        var keepDecoded = false
        try {
            if (max(decoded.width, decoded.height) > MAX_DECODE_EDGE) {
                throw Failure("inputTooLarge")
            }
            val orientation = try {
                ExifInterface(file.path)
            } catch (_: IOException) {
                throw Failure("corruptInput")
            }
            val degrees = orientation.rotationDegrees
            if (!orientation.isFlipped && degrees == 0 && !decoded.hasAlpha()) {
                keepDecoded = true
                return decoded
            }
            // EXIF rotationDegrees is explicitly defined after horizontal flip.
            val matrix = Matrix()
            if (orientation.isFlipped) matrix.postScale(-1f, 1f)
            matrix.postRotate(degrees.toFloat())
            val rect = RectF(0f, 0f, decoded.width.toFloat(), decoded.height.toFloat())
            matrix.mapRect(rect)
            matrix.postTranslate(-rect.left, -rect.top)
            val normalized = Bitmap.createBitmap(
                rect.width().roundToInt(),
                rect.height().roundToInt(),
                Bitmap.Config.ARGB_8888,
            )
            try {
                val canvas = Canvas(normalized)
                canvas.drawColor(Color.WHITE)
                canvas.drawBitmap(decoded, matrix, Paint(Paint.FILTER_BITMAP_FLAG))
                normalized.setHasAlpha(false)
                return normalized
            } catch (e: RuntimeException) {
                normalized.recycle()
                throw e
            }
        } finally {
            if (!keepDecoded) decoded.recycle()
        }
    }

    private fun finish(request: Request, text: String? = null, code: String? = null) {
        main.post {
            if (current !== request) return@post
            current = null
            if (closed) {
                worker.shutdown()
            } else if (request.canceled.get()) {
                request.reply.success(null)
            } else if (code == null) {
                request.reply.success(text)
            } else {
                request.reply.error(code, null, null)
            }
        }
    }

    private fun failureCode(error: Exception?): String =
        if (error is MlKitException && error.errorCode == MlKitException.UNAVAILABLE) {
            "unavailable"
        } else {
            "recognitionFailed"
        }

    private companion object {
        const val MAX_SOURCE_EDGE = 8192
        const val MAX_SOURCE_PIXELS = 12L * 1024L * 1024L
        const val MAX_DECODE_EDGE = 3200
        const val MAX_TEXT_UNITS = 128 * 1024
        val tokenPattern = Regex(
            "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}",
        )
    }
}
