package com.example.pixelkit

import android.app.Activity
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** Process-wide, default-off PDFium ownership. The Dart worker does all parsing. */
class PixelPdfPagesGate(activity: Activity, messenger: BinaryMessenger) : AutoCloseable {
    private val context = activity.applicationContext
    private val channel = MethodChannel(messenger, "pixelkit/pdf_pages")
    private val main = Handler(Looper.getMainLooper())
    private val closed = AtomicBoolean(false)
    private val owner = UUID.randomUUID().toString()

    init {
        channel.setMethodCallHandler { call, reply ->
            when (call.method) {
                // Catalog checks are passive. Only an actual PDF operation may load PDFium.
                "available" -> reply.success(
                    !closed.get() && BuildConfig.PIXELKIT_PDFIUM_ENABLED &&
                        Build.SUPPORTED_ABIS.any { it in packagedAbis },
                )
                "acquire" -> worker.execute { acquire(reply) }
                "release" -> {
                    val token = (call.arguments as? Map<*, *>)?.get("lease") as? String
                    if (token != null && release(token)) reply.success(null)
                    else reply.error("lease", null, null)
                }
                else -> reply.notImplemented()
            }
        }
    }

    private fun acquire(reply: MethodChannel.Result) {
        if (closed.get()) return
        if (!libraryAvailable()) {
            main.post { if (!closed.get()) reply.error("unavailable", null, null) }
            return
        }
        val roots = try {
            val cache = context.cacheDir.canonicalFile
            val input = File(cache, "pixelkit_pdf_input")
            val output = File(cache, "pixelkit_output")
            if (input.canonicalFile != input || output.canonicalFile != output) {
                throw IllegalStateException()
            }
            input.path to output.path
        } catch (_: Exception) {
            main.post { if (!closed.get()) reply.error("storage", null, null) }
            return
        }
        val token = synchronized(lock) {
            if (lease != null) null else UUID.randomUUID().toString().also { lease = Lease(owner, it) }
        }
        main.post {
            if (closed.get()) {
                // Dart never received this lease, so no PDFium worker started.
                if (token != null) release(token)
            } else if (token == null) reply.error("busy", null, null)
            else reply.success(
                mapOf("lease" to token, "inputRoot" to roots.first, "outputRoot" to roots.second),
            )
        }
    }

    private fun release(token: String): Boolean = synchronized(lock) {
        if (lease != Lease(owner, token)) return@synchronized false
        lease = null
        true
    }

    override fun close() {
        closed.set(true)
        channel.setMethodCallHandler(null)
        // An already delivered lease is deliberately not released here: the
        // old engine may still be unwinding native work. In that rare case,
        // keep the module busy until the Android process restarts.
    }

    private data class Lease(val owner: String, val token: String)

    private companion object {
        private val packagedAbis = setOf("arm64-v8a", "armeabi-v7a", "x86_64")
        private val lock = Any()
        private val worker = Executors.newSingleThreadExecutor()
        private var lease: Lease? = null
        private var present: Boolean? = null // Only accessed on the process worker.

        private fun libraryAvailable(): Boolean {
            if (!BuildConfig.PIXELKIT_PDFIUM_ENABLED) return false
            present?.let { return it }
            val loaded = try {
                System.loadLibrary("pdfium")
                true
            } catch (_: LinkageError) {
                false
            } catch (_: SecurityException) {
                false
            }
            present = loaded
            return loaded
        }
    }
}
