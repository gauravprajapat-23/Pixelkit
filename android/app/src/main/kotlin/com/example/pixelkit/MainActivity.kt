package com.example.pixelkit

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var fileInput: PixelFileInput? = null
    private var pdfInput: PixelPdfInput? = null
    private var videoInput: PixelVideoInput? = null
    private var fileExport: PixelFileExport? = null
    private var exportHistory: PixelExportHistory? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        fileInput = PixelFileInput(this, flutterEngine.dartExecutor.binaryMessenger)
        pdfInput = PixelPdfInput(this, flutterEngine.dartExecutor.binaryMessenger)
        videoInput = PixelVideoInput(this, flutterEngine.dartExecutor.binaryMessenger)
        fileExport = PixelFileExport(this, flutterEngine.dartExecutor.binaryMessenger)
        exportHistory = PixelExportHistory(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        exportHistory?.close()
        exportHistory = null
        fileExport?.close()
        fileExport = null
        videoInput?.close()
        videoInput = null
        pdfInput?.close()
        pdfInput = null
        fileInput?.close()
        fileInput = null
        super.cleanUpFlutterEngine(flutterEngine)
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
