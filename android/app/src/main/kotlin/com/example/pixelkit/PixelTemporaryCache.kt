package com.example.pixelkit

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** Only an exact no-args command; paths and filters are never caller-supplied. */
internal class PixelTemporaryCache(
    context: Context,
    messenger: BinaryMessenger,
) {
    private val root = context.applicationContext.cacheDir
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val channel = MethodChannel(messenger, "pixelkit/temporary_cache")
    private val closed = AtomicBoolean(false)
    private var cleaning = false // Main thread only.

    init {
        channel.setMethodCallHandler { call, reply ->
            if (closed.get()) {
                reply.error("unavailable", null, null)
            } else if (call.arguments != null) {
                reply.error("invalidRequest", null, null)
            } else {
                when (call.method) {
                    "available" -> reply.success(true)
                    "clearExpired" -> clearExpired(reply)
                    else -> reply.notImplemented()
                }
            }
        }
    }

    private fun clearExpired(reply: MethodChannel.Result) {
        if (cleaning) {
            reply.error("busy", null, null)
            return
        }
        cleaning = true
        worker.execute {
            val result = PixelTemporaryCachePolicy.process.clearExpired(root)
            main.post {
                cleaning = false
                if (!closed.get()) {
                    reply.success(
                        mapOf(
                            "filesRemoved" to result.filesRemoved,
                            "bytesRemoved" to result.bytesRemoved,
                            "failedFiles" to result.failedFiles,
                            "scanIncomplete" to result.scanIncomplete,
                        ),
                    )
                }
            }
        }
    }

    fun close() {
        closed.set(true)
        channel.setMethodCallHandler(null)
        // An already requested local cleanup may finish safely. It still
        // holds process-wide ownership fences if this Activity is replaced.
        worker.shutdown()
    }
}
