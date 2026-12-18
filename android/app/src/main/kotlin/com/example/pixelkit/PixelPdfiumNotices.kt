package com.example.pixelkit

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** Read-only capability for assets in the expressly enabled Android debug build. */
class PixelPdfiumNotices(context: Context, messenger: BinaryMessenger, private val enabled: Boolean) {
    private val assets = context.applicationContext.assets
    private val bundle = PixelPdfiumNoticeBundle { exactAssetPath -> assets.open(exactAssetPath) }
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var busy = false
    private var closed = false
    private val channel = MethodChannel(messenger, "pixelkit/pdfium_notices")

    init {
        channel.setMethodCallHandler { call, result -> handle(call, result) }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val request = when (call.method) {
            "available", "list" -> {
                if (call.arguments != null) {
                    result.error("invalidRequest", null, null)
                    return
                }
                null
            }
            "read" -> {
                val arguments = call.arguments as? Map<*, *>
                val name = arguments?.get("name") as? String
                if (arguments?.size != 1 || name == null || !bundle.contains(name)) {
                    result.error("invalidRequest", null, null)
                    return
                }
                name
            }
            else -> {
                result.notImplemented()
                return
            }
        }
        if (closed || !enabled) {
            if (call.method == "available") result.success(false) else result.error("unavailable", null, null)
            return
        }
        if (busy) {
            result.error("busy", null, null)
            return
        }
        busy = true
        val method = call.method
        worker.execute {
            val value = when (method) {
                "available" -> bundle.available()
                "list" -> bundle.names()
                else -> bundle.read(requireNotNull(request))
            }
            main.post {
                busy = false
                if (!closed) {
                    if (value != null) result.success(value) else result.error("unavailable", null, null)
                }
            }
        }
    }

    fun close() {
        if (closed) return
        closed = true
        channel.setMethodCallHandler(null)
        worker.shutdownNow()
    }
}
