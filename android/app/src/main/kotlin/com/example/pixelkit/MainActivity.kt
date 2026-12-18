package com.example.pixelkit

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var fileInput: PixelFileInput? = null
    private var pdfInput: PixelPdfInput? = null
    private var pdfPages: PixelPdfPagesGate? = null
    private var pdfiumNotices: PixelPdfiumNotices? = null
    private var videoInput: PixelVideoInput? = null
    private var fileExport: PixelFileExport? = null
    private var temporaryCache: PixelTemporaryCache? = null
    private var exportHistory: PixelExportHistory? = null
    private var nativePreview: MethodChannel? = null
    private var optionalVideo: AutoCloseable? = null
    private var optionalPreview: AutoCloseable? = null
    private var optionalOcr: AutoCloseable? = null
    private var optionalTestAds: AutoCloseable? = null
    private var unavailableTestAds: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        fileInput = PixelFileInput(this, flutterEngine.dartExecutor.binaryMessenger)
        pdfInput = PixelPdfInput(this, flutterEngine.dartExecutor.binaryMessenger)
        videoInput = PixelVideoInput(this, flutterEngine.dartExecutor.binaryMessenger)
        fileExport = PixelFileExport(this, flutterEngine.dartExecutor.binaryMessenger)
        exportHistory = PixelExportHistory(this, flutterEngine.dartExecutor.binaryMessenger)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        pdfPages = PixelPdfPagesGate(this, messenger)
        pdfiumNotices = PixelPdfiumNotices(
            this, messenger, BuildConfig.DEBUG && BuildConfig.PIXELKIT_PDFIUM_ENABLED,
        )
        temporaryCache = PixelTemporaryCache(this, messenger)
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            optionalVideo = loadOptional(
                "PixelVideoEdit", arrayOf(Activity::class.java, BinaryMessenger::class.java),
                this, messenger,
            )
            if (optionalVideo != null) {
                optionalPreview = loadOptional(
                    "PixelVideoPreview", arrayOf(Activity::class.java, FlutterEngine::class.java),
                    this, flutterEngine,
                )
            }
            optionalOcr = loadOptional(
                "PixelTextRecognition", arrayOf(Context::class.java, BinaryMessenger::class.java),
                this, messenger,
            )
            optionalTestAds = loadOptional(
                "PixelTestAds", arrayOf(Activity::class.java, BinaryMessenger::class.java),
                this, messenger,
            )
        }
        if (optionalTestAds == null) {
            unavailableTestAds = MethodChannel(messenger, "pixelkit/test_ads").also { channel ->
                channel.setMethodCallHandler { call, reply ->
                    when (call.method) {
                        "capabilities", "requestConsent", "showPrivacyOptions", "loadTestAd",
                        "cancelPending" -> reply.success(mapOf(
                            "available" to false, "status" to "unavailable",
                            "privacyOptionsRequired" to false, "outcome" to "unavailable",
                        ))
                        else -> reply.notImplemented()
                    }
                }
            }
        }
        nativePreview = MethodChannel(messenger, "pixelkit/native_preview").also { channel ->
            channel.setMethodCallHandler { call, reply ->
                if (call.method == "capabilities") {
                    reply.success(
                        mapOf(
                            "video" to (optionalVideo != null && optionalPreview != null),
                            "ocr" to (optionalOcr != null),
                        ),
                    )
                } else {
                    reply.notImplemented()
                }
            }
        }

    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        unavailableTestAds?.setMethodCallHandler(null)
        unavailableTestAds = null
        closeOptional(optionalTestAds)
        optionalTestAds = null
        nativePreview?.setMethodCallHandler(null)
        nativePreview = null
        closeOptional(optionalPreview)
        optionalPreview = null
        closeOptional(optionalVideo)
        optionalVideo = null
        closeOptional(optionalOcr)
        optionalOcr = null
        exportHistory?.close()
        exportHistory = null
        temporaryCache?.close()
        temporaryCache = null
        fileExport?.close()
        fileExport = null
        videoInput?.close()
        videoInput = null
        pdfiumNotices?.close()
        pdfiumNotices = null
        closeOptional(pdfPages)
        pdfPages = null
        pdfInput?.close()
        pdfInput = null
        fileInput?.close()
        fileInput = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    // The names below are literal build-time modules, never channel input.
    private fun loadOptional(
        name: String, args: Array<Class<*>>, vararg values: Any,
    ): AutoCloseable? = try {
        Class.forName("com.example.pixelkit.$name").getConstructor(*args)
            .newInstance(*values) as? AutoCloseable
    } catch (_: ReflectiveOperationException) {
        null
    } catch (_: LinkageError) {
        null
    } catch (_: SecurityException) {
        null
    }

    private fun closeOptional(module: AutoCloseable?) {
        try { module?.close() } catch (_: Exception) { /* Stop independent modules too. */ }
    }

    @Deprecated("Receives results from Android's system file selectors")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (fileInput?.onActivityResult(requestCode, resultCode, data) != true &&
            pdfInput?.onActivityResult(requestCode, resultCode, data) != true &&
            videoInput?.onActivityResult(requestCode, resultCode, data) != true &&
            fileExport?.onActivityResult(requestCode, resultCode, data) != true) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }
}
