package com.example.pixelkit

import android.app.Activity
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.MediaController
import android.widget.TextView
import android.widget.VideoView
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.File

/** Debug-only playback of the current app's bounded private media tokens. */
class PixelVideoPreview(activity: Activity, engine: FlutterEngine) : AutoCloseable {
    private val active = linkedSetOf<Preview>()
    private var closed = false
    private val lifecycle = (activity as? LifecycleOwner)?.lifecycle
    private val observer = object : DefaultLifecycleObserver {
        override fun onPause(owner: LifecycleOwner) {
            active.toList().forEach(Preview::pause)
        }
    }

    init {
        check(engine.platformViewsController.registry.registerViewFactory(
            "pixelkit/video_preview",
            object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
                override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
                    val values = args as? Map<*, *>
                    val file = if (closed) null else privateFile(activity, values)
                    val start = number(values?.get("startMs"))
                    val end = number(values?.get("endMs")).takeIf { it > start }
                    val preview = Preview(context, file, start, end) { active.remove(it) }
                    if (!closed) active.add(preview)
                    return preview
                }
            },
        ))
        lifecycle?.addObserver(observer)
    }

    override fun close() {
        closed = true
        lifecycle?.removeObserver(observer)
        active.toList().forEach(Preview::dispose)
    }

    private class Preview(
        context: Context,
        file: File?,
        requestedStart: Int,
        requestedEnd: Int?,
        private val released: (Preview) -> Unit,
    ) : PlatformView {
        private val frame = FrameLayout(context)
        private val video = VideoView(context)
        private val ui = Handler(Looper.getMainLooper())
        private var disposed = false
        private var failed = false
        private var start = 0
        private var end: Int? = null
        private val limit = object : Runnable {
            override fun run() {
                if (disposed || failed) return
                try {
                    val boundary = end
                    if (boundary != null && video.isPlaying && video.currentPosition >= boundary) {
                        video.pause()
                        video.seekTo(start)
                    }
                } catch (_: RuntimeException) {
                    showFailure()
                    return
                }
                ui.postDelayed(this, 120)
            }
        }

        init {
            if (file == null) {
                showFailure()
            } else {
                frame.addView(
                    video, FrameLayout.LayoutParams(
                        FrameLayout.LayoutParams.MATCH_PARENT,
                        FrameLayout.LayoutParams.MATCH_PARENT,
                        Gravity.CENTER,
                    ),
                )
                video.contentDescription = "Local video preview. Tap for playback controls."
                val controls = MediaController(context)
                controls.setAnchorView(frame)
                video.setMediaController(controls)
                video.setOnPreparedListener { player ->
                    if (!disposed) {
                        val duration = player.duration.coerceAtLeast(1)
                        start = requestedStart.coerceIn(0, duration - 1)
                        end = requestedEnd?.coerceIn(0, duration)?.takeIf { it > start }
                        video.seekTo(start.coerceAtLeast(1))
                    }
                }
                video.setOnErrorListener { _, _, _ ->
                    if (!disposed) showFailure()
                    true
                }
                video.setOnCompletionListener { if (!disposed) video.seekTo(start) }
                video.setVideoURI(Uri.fromFile(file))
                ui.post(limit)
            }
        }

        override fun getView(): View = frame

        fun pause() {
            if (!disposed && !failed) {
                try { video.pause() } catch (_: RuntimeException) { /* No ready player. */ }
            }
        }

        private fun showFailure() {
            failed = true
            ui.removeCallbacks(limit)
            try { video.stopPlayback() } catch (_: RuntimeException) { /* Best effort. */ }
            frame.removeAllViews()
            frame.addView(TextView(frame.context).apply {
                gravity = Gravity.CENTER
                text = "This device could not preview the local video."
            }, FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT,
            ))
        }

        override fun dispose() {
            if (disposed) return
            disposed = true
            ui.removeCallbacks(limit)
            try { video.stopPlayback() } catch (_: RuntimeException) { /* Best effort. */ }
            frame.removeAllViews()
            released(this)
        }
    }

    private companion object {
        val tokenPattern = Regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")
        fun number(value: Any?): Int =
            (value as? Number)?.toLong()?.coerceIn(0, 300_000)?.toInt() ?: 0

        fun privateFile(context: Context, args: Map<*, *>?): File? {
            val token = args?.get("token") as? String ?: return null
            if (!tokenPattern.matches(token)) return null
            val scope = when (args["kind"]) {
                "input" -> "pixelkit_video_input"
                "output" -> "pixelkit_output"
                else -> return null
            }
            return try {
                val parent = File(context.cacheDir.canonicalFile, scope)
                val file = File(parent, token)
                if (parent.canonicalFile != parent || file.canonicalFile != file ||
                    !file.isFile || file.length() !in 1..(64L * 1024 * 1024)
                ) null else file
            } catch (_: Exception) {
                null
            }
        }
    }
}
