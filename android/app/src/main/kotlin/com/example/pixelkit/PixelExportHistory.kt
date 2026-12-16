package com.example.pixelkit

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** Opens read-only URIs already accessible to the app, never the input file. */
internal class PixelExportHistory(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "pixelkit/export_history")
    private val resolver = activity.applicationContext.contentResolver
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val closed = AtomicBoolean(false)
    private var opening = false

    init {
        channel.setMethodCallHandler { call, reply ->
            when (call.method) {
                "journalPath" -> reply.success(
                    File(activity.filesDir, "pixelkit_history/exports.v1.json").absolutePath,
                )
                "open" -> open(call.argument<String>("uri"), call.argument<String>("mimeType"), reply)
                else -> reply.notImplemented()
            }
        }
    }

    private fun open(rawUri: String?, mimeType: String?, reply: MethodChannel.Result) {
        if (opening) {
            reply.error("busy", null, null)
            return
        }
        val uri = rawUri?.takeIf { it.length in 1..2048 }?.let(Uri::parse)
        if (uri == null || uri.scheme != "content" || uri.authority.isNullOrBlank() ||
            !uri.isHierarchical || mimeType !in approvedTypes
        ) {
            reply.error("missing", null, null)
            return
        }
        opening = true
        worker.execute {
            val readable = try {
                resolver.openAssetFileDescriptor(uri, "r")?.use { true } ?: false
            } catch (_: Exception) {
                false
            }
            main.post {
                opening = false
                if (closed.get()) return@post
                if (!readable) {
                    reply.error("missing", null, null)
                    return@post
                }
                val intent = Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, mimeType)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                intent.clipData = ClipData.newRawUri(null, uri)
                try {
                    activity.startActivity(intent)
                    // Only confirms launch, not external rendering or delivery.
                    reply.success(null)
                } catch (_: ActivityNotFoundException) {
                    reply.error("noViewer", null, null)
                } catch (_: SecurityException) {
                    reply.error("missing", null, null)
                }
            }
        }
    }

    fun close() {
        closed.set(true)
        channel.setMethodCallHandler(null)
        worker.shutdown()
    }

    private companion object {
        val approvedTypes = setOf(
            "image/jpeg", "image/png", "image/webp", "application/pdf",
            "video/mp4", "text/plain",
        )
    }
}
