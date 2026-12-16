package com.example.pixelkit

import android.annotation.SuppressLint
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.OperationCanceledException
import android.os.ext.SdkExtensions
import android.provider.MediaStore
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

internal class PixelFileInput(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "pixelkit/file_input")
    private val main = Handler(Looper.getMainLooper())
    private val resolver = activity.applicationContext.contentResolver
    private val cache = File(activity.cacheDir, "pixelkit_input")
    private val worker = Executors.newSingleThreadExecutor()
    private var selection: Selection? = null

    private class Selection(
        val reply: MethodChannel.Result,
        val batch: Boolean,
        val limit: Int,
    ) {
        val cancelled = AtomicBoolean()
        val signal = CancellationSignal()
        var copying = false // Main thread only.
    }

    private class Failure(val code: String) : Exception()
    private data class Asset(val uri: Uri, val name: String?)

    init {
        worker.execute {
            val cutoff = System.currentTimeMillis() - RETAIN_MILLIS
            cache.listFiles()?.forEach {
                if (isToken(it.name) && it.isFile && it.lastModified() < cutoff) it.delete()
            }
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "pickImage" -> launch(call.argument<Boolean>("localOnly") == true, false, 1, result)
                "pickImages" -> {
                    val limit = call.argument<Int>("limit")
                    if (limit == null || limit !in 1..ImageIntakePolicy.maxBatchItems) {
                        result.error("tooMany", null, null)
                    } else {
                        launch(call.argument<Boolean>("localOnly") == true, true, limit, result)
                    }
                }
                "cancel" -> {
                    cancelImport()
                    result.success(null)
                }
                "release" -> {
                    val token = call.argument<String>("token")
                    if (token == null || !isToken(token)) {
                        result.error("unavailable", null, null)
                    } else {
                        worker.execute {
                            val file = File(cache, token)
                            val deleted = !file.exists() || file.delete()
                            main.post {
                                if (deleted) result.success(null)
                                else result.error("storage", null, null)
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun cancelImport() {
        val current = selection ?: return
        current.cancelled.set(true)
        // CancellationSignal IPC can block. Schedule it away from the UI
        // thread; the separate cancel action may need to interrupt the reader.
        if (current.copying) canceller.execute { current.signal.cancel() }
    }

    @Suppress("DEPRECATION")
    @SuppressLint("NewApi") // ACTION_PICK_IMAGES is also provided by SDK extension R 2.
    private fun launch(localOnly: Boolean, batch: Boolean, limit: Int, reply: MethodChannel.Result) {
        if (selection != null) {
            reply.error("busy", null, null)
            return
        }
        selection = Selection(reply, batch, limit)
        if (!localOnly && hasPlatformPicker()) {
            try {
                val picker = Intent(MediaStore.ACTION_PICK_IMAGES).setType("image/*")
                if (limit > 1) {
                    val supportedLimit = MediaStore.getPickImagesMaxLimit()
                    if (supportedLimit <= 1) throw IllegalArgumentException()
                    picker.putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, minOf(limit, supportedLimit))
                }
                activity.startActivityForResult(picker, PICK_IMAGE)
                return
            } catch (_: ActivityNotFoundException) {
                // Devices without a platform Photo Picker use DocumentsUI.
            } catch (_: SecurityException) {
                // The document selector is the permissionless fallback.
            } catch (_: IllegalArgumentException) {
                // An OEM may not support this picker limit; use DocumentsUI.
            } catch (_: LinkageError) {
                // Allow SAF on extensions without an operational picker cap.
            }
        }
        try {
            activity.startActivityForResult(
                Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    .setType("image/*")
                    .putExtra(Intent.EXTRA_MIME_TYPES, ImageIntakePolicy.mimeTypes)
                    .putExtra(Intent.EXTRA_LOCAL_ONLY, localOnly)
                    .apply { if (limit > 1) putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true) },
                PICK_IMAGE,
            )
        } catch (_: ActivityNotFoundException) {
            selection = null
            reply.error("unavailable", null, null)
        } catch (_: SecurityException) {
            selection = null
            reply.error("denied", null, null)
        }
    }

    private fun hasPlatformPicker(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU ||
            (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
                SdkExtensions.getExtensionVersion(Build.VERSION_CODES.R) >= 2)

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_IMAGE) return false
        val current = selection ?: return true
        if (current.copying) return true
        if (resultCode != Activity.RESULT_OK || current.cancelled.get()) {
            selection = null
            current.reply.success(null)
            return true
        }
        val clip = data?.clipData
        val count = clip?.itemCount ?: if (data?.data != null) 1 else 0
        if (count > current.limit) {
            selection = null
            current.reply.error("tooMany", null, null)
            return true
        }
        val uris: List<Uri?> = if (clip == null) listOfNotNull(data?.data)
            else (0 until count).map { index ->
                val itemUri: Uri? = clip.getItemAt(index).uri
                itemUri
            }
        if (uris.isEmpty() || uris.any { it == null || it.scheme != "content" || it.authority.isNullOrEmpty() }) {
            selection = null
            current.reply.error("unavailable", null, null)
            return true
        }
        current.copying = true
        worker.execute { copyAndReply(uris.filterNotNull(), current) }
        return true
    }

    fun close() {
        channel.setMethodCallHandler(null)
        cancelImport()
        selection = null
        worker.shutdown()
    }

    private fun copyAndReply(uris: List<Uri>, current: Selection) {
        if (!cache.isDirectory && !cache.mkdirs()) {
            complete(current, code = "storage")
            return
        }
        val stages = ArrayList<File>(uris.size)
        var result: Any? = null
        var code: String? = null
        try {
            val budget = if (current.batch) ImageIntakePolicy.maxBatchBytes else Long.MAX_VALUE
            // Reject known oversized selections before writing any private byte.
            var declaredTotal = 0L
            val assets = uris.map { uri ->
                if (current.cancelled.get()) throw OperationCanceledException()
                val (name, declaredSize) = metadata(uri, current.signal)
                if (declaredSize != null && declaredSize >= 0) {
                    checkByteBudget(declaredSize, budget - declaredTotal)
                    declaredTotal += declaredSize
                }
                Asset(uri, name)
            }
            var actualTotal = 0L
            val copies = assets.map { asset ->
                if (current.cancelled.get()) throw OperationCanceledException()
                val token = UUID.randomUUID().toString()
                val output = File(cache, token)
                if (!output.createNewFile()) throw Failure("storage")
                stages.add(output)
                val (values, length) = copyAndInspect(asset, output, token, current, budget - actualTotal)
                actualTotal += length
                values
            }
            if (current.cancelled.get()) throw OperationCanceledException()
            result = if (current.batch) copies else copies.single()
        } catch (_: OperationCanceledException) {
            code = if (current.cancelled.get()) null else "unavailable"
        } catch (e: Failure) {
            code = e.code
        } catch (_: SecurityException) {
            code = "denied"
        } catch (_: IOException) {
            code = "storage"
        } catch (_: RuntimeException) {
            code = "unavailable"
        }
        if (result == null) {
            removeStages(stages)
            complete(current, code = code)
        } else {
            complete(current, result = result, stages = stages)
        }
    }

    private fun copyAndInspect(
        asset: Asset, output: File, token: String, current: Selection, remaining: Long,
    ): Pair<Map<String, Any>, Long> {
        val providerMime = try {
            resolver.getType(asset.uri)
        } catch (_: RuntimeException) {
            null // Inspect bounded content regardless of a provider's metadata.
        }
        val length = copy(asset.uri, output, current, remaining)
        val mime = output.inputStream().use {
            val header = ByteArray(12)
            var count = 0
            while (count < header.size) {
                val n = it.read(header, count, header.size - count)
                if (n <= 0) break
                count += n
            }
            ImageIntakePolicy.detectMime(header, count)
        } ?: throw Failure(if (length == 0L) "corrupt" else "unsupported")
        if (!ImageIntakePolicy.metadataMatches(asset.name, providerMime, mime)) throw Failure("unsupported")
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(output.path, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) throw Failure("corrupt")
        if (!ImageIntakePolicy.dimensionsAllowed(bounds.outWidth, bounds.outHeight)) throw Failure("oversized")
        if (current.cancelled.get()) throw OperationCanceledException()
        return mapOf(
            "token" to token,
            "path" to output.absolutePath,
            "displayName" to ImageIntakePolicy.safeName(asset.name, mime),
            "mimeType" to mime,
            "byteCount" to length,
            "width" to bounds.outWidth,
            "height" to bounds.outHeight,
        ) to length
    }

    private fun checkByteBudget(bytes: Long, remaining: Long) {
        when (ImageIntakePolicy.exceeded(bytes, remaining)) {
            ImageIntakePolicy.ByteLimit.single -> throw Failure("oversized")
            ImageIntakePolicy.ByteLimit.batch -> throw Failure("batchOversized")
            null -> Unit
        }
    }

    private fun removeStages(stages: List<File>) {
        stages.forEach {
            try { it.delete() } catch (_: SecurityException) {
                // If an app-private unlink fails, startup pruning will retry.
            }
        }
    }

    private fun complete(
        current: Selection,
        result: Any? = null,
        code: String? = null,
        stages: List<File> = emptyList(),
    ) {
        main.post {
            if (selection !== current) {
                // Close may already have shut down the worker. These are at
                // most eight unlinks of this selection's private files only.
                removeStages(stages)
                return@post
            }
            selection = null
            if (current.cancelled.get()) {
                removeStages(stages)
                current.reply.success(null)
            } else if (code != null) {
                current.reply.error(code, null, null)
            } else {
                current.reply.success(result)
            }
        }
    }

    private fun metadata(uri: Uri, signal: CancellationSignal): Pair<String?, Long?> {
        try {
            resolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                null, null, null, signal,
            )?.use {
                if (!it.moveToFirst()) return null to null
                val nameIndex = it.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeIndex = it.getColumnIndex(OpenableColumns.SIZE)
                val name = if (nameIndex >= 0 && !it.isNull(nameIndex)) it.getString(nameIndex) else null
                val size = if (sizeIndex >= 0 && !it.isNull(sizeIndex)) it.getLong(sizeIndex) else null
                return name to size
            }
        } catch (e: OperationCanceledException) {
            throw e
        } catch (_: RuntimeException) {
            // Metadata is optional and not trusted, even if query() succeeds.
        }
        return null to null
    }

    private fun copy(uri: Uri, output: File, current: Selection, remaining: Long): Long {
        if (current.cancelled.get()) throw OperationCanceledException()
        val descriptor = try {
            resolver.openAssetFileDescriptor(uri, "r", current.signal)
        } catch (_: IOException) {
            throw Failure("unavailable")
        } ?: throw Failure("unavailable")
        descriptor.use {
            val input = try {
                descriptor.createInputStream()
            } catch (_: IOException) {
                throw Failure("unavailable")
            }
            input.use {
                var total = 0L
                output.outputStream().buffered().use { sink ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        if (current.cancelled.get()) throw OperationCanceledException()
                        val read = try {
                            input.read(buffer)
                        } catch (_: IOException) {
                            throw Failure("unavailable")
                        }
                        if (read < 0) break
                        if (read == 0) throw Failure("unavailable")
                        total += read
                        checkByteBudget(total, remaining)
                        sink.write(buffer, 0, read)
                    }
                }
                return total
            }
        }
    }

    private companion object {
        const val PICK_IMAGE = 0x5A01
        const val RETAIN_MILLIS = 24 * 60 * 60 * 1000L
        val canceller = Executors.newSingleThreadExecutor()
        val idPattern = Regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
        fun isToken(token: String): Boolean = idPattern.matches(token)
    }
}
