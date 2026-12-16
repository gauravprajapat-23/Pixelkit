package com.example.pixelkit

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.OperationCanceledException
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.util.Locale
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** User-selected PDFs are copied into an app-owned cache; no retained URI grants. */
internal class PixelPdfInput(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "pixelkit/pdf_input")
    private val resolver = activity.applicationContext.contentResolver
    private val cache = File(activity.cacheDir, "pixelkit_pdf_input")
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private var selection: Selection? = null

    private class Selection(val reply: MethodChannel.Result, val batch: Boolean, val limit: Int) {
        val cancelled = AtomicBoolean()
        val signal = CancellationSignal()
        var copying = false // Main thread only.
    }

    private data class Asset(val uri: Uri, val name: String?)
    private class Failure(val code: String) : IOException()

    init {
        worker.execute {
            val cutoff = System.currentTimeMillis() - RETAIN_MILLIS
            cache.listFiles()?.forEach {
                if (it.name.matches(tokenPattern) && it.isFile && it.lastModified() < cutoff) remove(it)
            }
        }
        channel.setMethodCallHandler { call, reply ->
            when (call.method) {
                "pickPdf" -> launch(call.argument<Boolean>("localOnly") == true, false, 1, reply)
                "pickPdfs" -> {
                    val limit = call.argument<Int>("limit")
                    if (limit == null || limit !in 1..PdfIntakePolicy.MAX_COUNT) {
                        reply.error("tooMany", null, null)
                    } else {
                        launch(call.argument<Boolean>("localOnly") == true, true, limit, reply)
                    }
                }
                "cancel" -> {
                    cancelImport()
                    reply.success(null)
                }
                "release" -> release(call.argument<String>("token"), reply)
                else -> reply.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun launch(localOnly: Boolean, batch: Boolean, limit: Int, reply: MethodChannel.Result) {
        if (selection != null) {
            reply.error("busy", null, null)
            return
        }
        selection = Selection(reply, batch, limit)
        try {
            activity.startActivityForResult(
                Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    .setType(PdfIntakePolicy.MIME)
                    .putExtra(Intent.EXTRA_LOCAL_ONLY, localOnly)
                    .apply { if (limit > 1) putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true) },
                PICK_PDF,
            )
        } catch (_: ActivityNotFoundException) {
            selection = null
            reply.error("unavailable", null, null)
        } catch (_: SecurityException) {
            selection = null
            reply.error("denied", null, null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_PDF) return false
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
        val selected: List<Uri?> = if (clip == null) listOfNotNull(data?.data)
            else (0 until count).map { index ->
                val uri: Uri? = clip.getItemAt(index).uri
                uri
            }
        if (selected.isEmpty() ||
            selected.any { it == null || it.scheme != "content" || it.authority.isNullOrEmpty() }
        ) {
            selection = null
            current.reply.error("unavailable", null, null)
            return true
        }
        current.copying = true
        worker.execute { importBatch(current, selected.filterNotNull()) }
        return true
    }

    private fun importBatch(current: Selection, uris: List<Uri>) {
        val stages = ArrayList<File>(uris.size)
        var result: Any? = null
        var code: String? = null
        try {
            if (!cache.isDirectory && !cache.mkdirs()) throw Failure("storage")
            var declared = 0L
            val inputs = uris.map { uri ->
                checkpoint(current)
                val (name, bytes) = metadata(uri, current.signal)
                val type = try { resolver.getType(uri) } catch (_: RuntimeException) { null }
                if (!PdfIntakePolicy.metadataMatches(name, type)) throw Failure("unsupported")
                if (bytes != null && bytes >= 0) {
                    checkBudget(bytes, PdfIntakePolicy.MAX_BYTES - declared, current)
                    declared += bytes
                }
                Asset(uri, name)
            }
            var written = 0L
            val imported = inputs.map { asset ->
                checkpoint(current)
                val token = UUID.randomUUID().toString()
                val output = File(cache, token)
                if (!output.createNewFile()) throw Failure("storage")
                stages.add(output)
                val size = copy(asset.uri, output, current, PdfIntakePolicy.MAX_BYTES - written)
                written += size
                checkpoint(current)
                PdfIntakePolicy.checkPdf(output)?.let { throw Failure(it) }
                mapOf(
                    "token" to token,
                    "path" to output.absolutePath,
                    "displayName" to PdfIntakePolicy.safeName(asset.name),
                    "mimeType" to PdfIntakePolicy.MIME,
                    "byteCount" to size,
                )
            }
            checkpoint(current)
            result = if (current.batch) imported else imported.single()
        } catch (_: OperationCanceledException) {
            code = if (current.cancelled.get()) null else "unavailable"
        } catch (failure: Failure) {
            code = failure.code
        } catch (_: SecurityException) {
            code = "denied"
        } catch (_: IOException) {
            code = "storage"
        } catch (_: RuntimeException) {
            code = "unavailable"
        }
        if (result == null) stages.forEach(::remove)
        main.post {
            if (selection !== current) {
                if (result != null) stages.forEach(::remove)
                return@post
            }
            selection = null
            if (current.cancelled.get()) {
                if (result != null) stages.forEach(::remove)
                current.reply.success(null)
            } else if (code != null) {
                current.reply.error(code, null, null)
            } else {
                current.reply.success(result)
            }
        }
    }

    private fun copy(uri: Uri, output: File, current: Selection, remaining: Long): Long {
        checkpoint(current)
        val descriptor = try { resolver.openAssetFileDescriptor(uri, "r", current.signal) }
            catch (_: IOException) { throw Failure("unavailable") }
            ?: throw Failure("unavailable")
        descriptor.use {
            val stream = try { descriptor.createInputStream() }
                catch (_: IOException) { throw Failure("unavailable") }
            stream.use { source ->
                var written = 0L
                output.outputStream().buffered(64 * 1024).use { destination ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        checkpoint(current)
                        val count = try { source.read(buffer) }
                            catch (_: IOException) { throw Failure("unavailable") }
                        if (count < 0) break
                        if (count == 0) throw Failure("unavailable")
                        written += count
                        checkBudget(written, remaining, current)
                        destination.write(buffer, 0, count)
                    }
                }
                return written
            }
        }
    }

    private fun checkBudget(size: Long, remaining: Long, current: Selection) {
        if (size > PdfIntakePolicy.MAX_BYTES) throw Failure("oversized")
        if (size > remaining) throw Failure(if (current.batch) "batchOversized" else "oversized")
    }

    private fun checkpoint(current: Selection) {
        if (current.cancelled.get()) throw OperationCanceledException()
    }

    private fun metadata(uri: Uri, signal: CancellationSignal): Pair<String?, Long?> {
        // A provider can omit metadata or lie about its length. Actual bytes
        // and the PDF envelope are checked separately.
        return try {
            resolver.query(
                uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                null, null, null, signal,
            )?.use { row ->
                if (!row.moveToFirst()) return null to null
                val name = row.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val size = row.getColumnIndex(OpenableColumns.SIZE)
                val actualName = if (name >= 0 && !row.isNull(name)) row.getString(name) else null
                val actualSize = if (size >= 0 && !row.isNull(size)) row.getLong(size) else null
                actualName to actualSize
            } ?: (null to null)
        } catch (error: OperationCanceledException) {
            throw error
        } catch (_: RuntimeException) {
            null to null
        }
    }

    private fun release(token: String?, reply: MethodChannel.Result) {
        if (token == null || !token.matches(tokenPattern)) {
            reply.error("unavailable", null, null)
            return
        }
        worker.execute {
            val file = File(cache, token)
            val removed = try {
                file.canonicalFile == File(cache.canonicalFile, token) &&
                    (!file.exists() || (file.isFile && remove(file)))
            } catch (_: IOException) {
                false
            }
            main.post {
                if (removed) reply.success(null)
                else reply.error("storage", null, null)
            }
        }
    }

    private fun remove(file: File): Boolean = try { file.delete() } catch (_: SecurityException) { false }

    private fun cancelImport() {
        val current = selection ?: return
        current.cancelled.set(true)
        if (current.copying) canceller.execute { current.signal.cancel() }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        cancelImport()
        selection = null
        worker.shutdown()
    }

    private companion object {
        const val PICK_PDF = 0x5A03
        const val RETAIN_MILLIS = 24 * 60 * 60 * 1000L
        val canceller = Executors.newSingleThreadExecutor()
        val tokenPattern = Regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
    }
}

/** Minimal byte-envelope check, not a parser or encryption detector. */
internal object PdfIntakePolicy {
    const val MIME = "application/pdf"
    const val MAX_COUNT = 8
    const val MAX_BYTES = 32L * 1024 * 1024
    private const val MAX_TAIL = 1024
    private val headerPattern = Regex("%PDF-(1\\.[0-7]|2\\.0)")

    fun checkPdf(file: File): String? = RandomAccessFile(file, "r").use { source ->
        val size = source.length()
        if (size < 14) return "corrupt"
        val header = ByteArray(9)
        source.readFully(header)
        val marker = header.copyOfRange(0, 8).toString(Charsets.US_ASCII)
        if (!marker.startsWith("%PDF-")) return "unsupported"
        if (!headerPattern.matches(marker)) return "unsupported"
        if (header[8].toInt() !in setOf(10, 13)) return "corrupt"

        val tail = ByteArray(minOf(size, MAX_TAIL.toLong()).toInt())
        source.seek(size - tail.size)
        source.readFully(tail)
        var end = tail.lastIndex
        // A final line ending or padding is allowed. Any non-whitespace bytes
        // appended after the EOF marker cause a rejection.
        while (end >= 0 && tail[end].toInt() in setOf(9, 10, 12, 13, 32)) end--
        val start = end - 4
        if (start <= 0 || tail[start - 1].toInt() !in setOf(10, 13)) return "corrupt"
        if (tail.copyOfRange(start, end + 1).toString(Charsets.US_ASCII) != "%%EOF") return "corrupt"
        null
    }

    fun metadataMatches(name: String?, type: String?): Boolean {
        val mime = type?.substringBefore(';')?.trim()?.lowercase(Locale.ROOT)
        if (mime !in setOf(null, "", "*/*", "application/*", "application/octet-stream", "application/x-pdf", MIME)) {
            return false
        }
        val suffix = name.orEmpty().substringAfterLast('/').substringAfterLast('\\')
            .substringAfterLast('.', "").trim().lowercase(Locale.ROOT)
        return suffix.isEmpty() || suffix == "pdf"
    }

    fun safeName(name: String?): String {
        val base = name.orEmpty().substringAfterLast('/').substringAfterLast('\\')
            .filterNot { it.isISOControl() || Character.getType(it) == Character.FORMAT.toInt() }
            .trim().trim('.').trim()
        val stem = if (base.endsWith(".pdf", ignoreCase = true)) base.dropLast(4) else base
        val trimmed = stem.take(86).let {
            if (it.lastOrNull()?.isHighSurrogate() == true) it.dropLast(1) else it
        }.trim().trimEnd('.').trim()
        return trimmed.ifEmpty { "selected-document" } + ".pdf"
    }
}
