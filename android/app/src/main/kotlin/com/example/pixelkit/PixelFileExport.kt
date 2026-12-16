package com.example.pixelkit

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** Permissionless Storage Access Framework adapter; no broad storage grants. */
internal class PixelFileExport(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "pixelkit/file_export")
    private val resolver = activity.applicationContext.contentResolver
    private val cache = File(activity.cacheDir, "pixelkit_output")
    private val shareCache = File(activity.cacheDir, "pixelkit_share")
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val closed = AtomicBoolean(false)
    private var current: Pending? = null // Main thread only.
    private var sharing = false // Main thread only.

    private class Failure(val code: String) : IOException()
    private class Pending(
        val token: String, val type: String, val reply: MethodChannel.Result,
        var verifying: Boolean = false,
    )

    init {
        worker.execute {
            prune(cache)
            prune(shareCache)
        }
        channel.setMethodCallHandler { call, reply ->
            when (call.method) {
                "allocate" -> allocate(reply)
                "release" -> release(call.argument<String>("token"), reply)
                "share" -> share(
                    call.argument<String>("token"),
                    call.argument<String>("displayName"),
                    call.argument<String>("mimeType"),
                    reply,
                )
                "save" -> save(
                    call.argument<String>("token"),
                    call.argument<String>("displayName"),
                    call.argument<String>("mimeType"),
                    reply,
                )
                else -> reply.notImplemented()
            }
        }
    }

    private fun allocate(reply: MethodChannel.Result) {
        worker.execute {
            try {
                if (!cache.isDirectory && !cache.mkdirs()) throw IOException()
                val token = UUID.randomUUID().toString()
                val stage = File(cache, token)
                if (!stage.createNewFile()) throw IOException()
                main.post {
                    if (!closed.get()) {
                        reply.success(mapOf("token" to token, "path" to stage.absolutePath))
                    } else {
                        // This stage was never returned to Dart.
                        stage.delete()
                    }
                }
            } catch (_: Exception) {
                main.post { if (!closed.get()) reply.error("storage", null, null) }
            }
        }
    }

    private fun stageFile(token: String): File {
        val file = File(cache, token)
        if (file.canonicalFile != File(cache.canonicalFile, token) || !file.isFile) throw Failure("stage")
        return file
    }

    private fun release(token: String?, reply: MethodChannel.Result) {
        if (token == null || !token.matches(tokenPattern)) {
            reply.error("stage", null, null)
            return
        }
        if (current?.token == token) {
            reply.error("busy", null, null)
            return
        }
        worker.execute {
            try {
                val file = File(cache, token)
                if (file.exists() && !stageFile(token).delete()) throw IOException()
                main.post { if (!closed.get()) reply.success(null) }
            } catch (_: Exception) {
                main.post { if (!closed.get()) reply.error("storage", null, null) }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun save(token: String?, requested: String?, type: String?, reply: MethodChannel.Result) {
        if (current != null || sharing) {
            reply.error("busy", null, null)
            return
        }
        val suffix = mimeExtensions[type]
        if (token == null || !token.matches(tokenPattern) ||
            type == null || requested == null || suffix == null
        ) {
            reply.error("stage", null, null)
            return
        }
        val name = requested.trim().take(120)
        if (!validDisplayName(name, 120) || !name.endsWith(".$suffix", ignoreCase = true)) {
            reply.error("name", null, null)
            return
        }
        val pending = Pending(token, type, reply)
        current = pending
        worker.execute {
            val ready = try {
                stageFile(token).length() in 1..MAX_BYTES
            } catch (_: Exception) {
                false
            }
            main.post {
                if (current !== pending || closed.get()) return@post
                if (!ready) {
                    current = null
                    reply.error("stage", null, null)
                    return@post
                }
                try {
                    activity.startActivityForResult(
                        Intent(Intent.ACTION_CREATE_DOCUMENT)
                            .addCategory(Intent.CATEGORY_OPENABLE)
                            .addFlags(READ_WRITE)
                            .setType(type)
                            .putExtra(Intent.EXTRA_TITLE, name),
                        CREATE_DOCUMENT,
                    )
                } catch (_: ActivityNotFoundException) {
                    current = null
                    reply.error("unavailable", null, null)
                } catch (_: SecurityException) {
                    current = null
                    reply.error("unavailable", null, null)
                }
            }
        }
    }

    private fun prune(directory: File) {
        val cutoff = System.currentTimeMillis() - RETAIN_MILLIS
        directory.listFiles()?.forEach {
            if (it.name.matches(tokenPattern) && it.isFile && it.lastModified() < cutoff) {
                it.delete()
            }
        }
    }

    private fun share(token: String?, name: String?, type: String?, reply: MethodChannel.Result) {
        if (current != null || sharing) {
            reply.error("busy", null, null)
            return
        }
        val extension = PixelShareProvider.shareTypes[type]
        if (token == null || !token.matches(tokenPattern) || type == null || extension == null ||
            name == null || !PixelShareProvider.validName(name) || !name.endsWith(".$extension", ignoreCase = true)
        ) {
            reply.error("name", null, null)
            return
        }
        sharing = true
        worker.execute {
            var snapshot: File? = null
            try {
                checkOpen()
                val source = stageFile(token)
                val length = source.length()
                if (length !in 1..MAX_BYTES) throw Failure("stage")
                if (!shareCache.isDirectory && !shareCache.mkdirs()) throw Failure("storage")
                prune(shareCache)
                val retained = shareCache.listFiles()?.filter { it.name.matches(tokenPattern) && it.isFile }
                    ?: emptyList()
                if (retained.size >= 64 || retained.sumOf { it.length() } + length > 128 * 1024 * 1024L ||
                    shareCache.usableSpace < length
                ) {
                    throw Failure("storage")
                }
                val id = UUID.randomUUID().toString()
                val file = File(shareCache, id)
                if (!file.createNewFile()) throw Failure("storage")
                snapshot = file
                val sent = file.outputStream().buffered().use { sink ->
                    source.inputStream().buffered().use { bytes ->
                        boundedDigest(bytes, length) { chunk, count -> sink.write(chunk, 0, count) }
                    }
                }
                val reopened = file.inputStream().buffered().use { data ->
                    boundedDigest(data, length) { _, _ -> }
                }
                if (!MessageDigest.isEqual(sent, reopened)) throw Failure("verify")
                checkOpen()
                val uri = Uri.Builder()
                    .scheme("content")
                    .authority("${activity.packageName}.pixelshare")
                    .appendPath("v1").appendPath(id).appendPath(name).build()
                main.post {
                    sharing = false
                    if (closed.get()) {
                        file.delete()
                        return@post
                    }
                    val send = Intent(Intent.ACTION_SEND)
                        .setType(type)
                        .putExtra(Intent.EXTRA_STREAM, uri)
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    send.clipData = ClipData.newUri(resolver, name, uri)
                    try {
                        activity.startActivity(Intent.createChooser(send, null))
                        // This acknowledges the chooser only, not user choice or delivery.
                        reply.success(null)
                    } catch (_: RuntimeException) {
                        file.delete()
                        reply.error("unavailable", null, null)
                    }
                }
            } catch (failure: Exception) {
                snapshot?.delete()
                main.post {
                    sharing = false
                    if (!closed.get()) reply.error((failure as? Failure)?.code ?: "storage", null, null)
                }
            }
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != CREATE_DOCUMENT) return false
        val pending = current ?: return true
        if (pending.verifying) return true
        if (resultCode != Activity.RESULT_OK) {
            current = null
            pending.reply.success(null)
            return true
        }
        val uri = data?.data
        if (uri == null || uri.scheme != "content" || !DocumentsContract.isDocumentUri(activity, uri) ||
            (data.flags and READ_WRITE) != READ_WRITE
        ) {
            // A non-document URI is never opened or deleted.
            current = null
            pending.reply.error("unavailable", null, null)
            return true
        }
        pending.verifying = true
        worker.execute { writeAndVerify(pending, uri) }
        return true
    }

    private fun writeAndVerify(pending: Pending, uri: Uri) {
        var canCleanNew = false
        var success: Map<String, Any>? = null
        var failure = "write"
        try {
            val before = try {
                readMetadata(uri)
            } catch (_: Exception) {
                // Do not unlink an unverified destination. SAF may already
                // have created it, so report that cleanup is unconfirmed.
                throw Failure("cleanup")
            }
            if (before.size != null && before.size != 0L) {
                // A conformant create-document picker returns a fresh document;
                // refuse to touch any unexpectedly non-empty result.
                throw Failure("unavailable")
            }
            canCleanNew = true
            checkOpen()
            val stage = stageFile(pending.token)
            val length = stage.length()
            if (length !in 1..MAX_BYTES) throw Failure("stage")
            val sent = resolver.openOutputStream(uri, "wt")?.use { sink ->
                stage.inputStream().buffered().use { source ->
                    boundedDigest(source, length) { chunk, count -> sink.write(chunk, 0, count) }
                }
            } ?: throw Failure("write")
            checkOpen()
            val saved = resolver.openInputStream(uri)?.use { actual ->
                boundedDigest(actual, length) { _, _ -> }
            } ?: throw Failure("verify")
            if (!MessageDigest.isEqual(sent, saved)) throw Failure("verify")
            val after = readMetadata(uri)
            val actualName = after.name ?: throw Failure("verify")
            if (!validDisplayName(actualName, 255) || (after.size != null && after.size != length)) {
                throw Failure("verify")
            }
            checkOpen()
            success = mapOf(
                "uri" to uri.toString(),
                "displayName" to actualName,
                "mimeType" to pending.type,
                "byteCount" to length,
            )
        } catch (e: Failure) {
            failure = e.code
        } catch (_: Exception) {
            failure = "write"
        } finally {
            if (success == null && canCleanNew) {
                val removed = try { DocumentsContract.deleteDocument(resolver, uri) } catch (_: Exception) { false }
                if (!removed) failure = "cleanup"
            }
        }
        main.post {
            if (current !== pending) return@post
            current = null
            if (success != null) pending.reply.success(success)
            else pending.reply.error(failure, null, null)
        }
    }

    private fun checkOpen() {
        if (closed.get() || Thread.currentThread().isInterrupted) throw Failure("write")
    }

    private fun boundedDigest(
        source: InputStream,
        length: Long,
        write: (ByteArray, Int) -> Unit,
    ): ByteArray {
        val sha = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(64 * 1024)
        var copied = 0L
        while (true) {
            checkOpen()
            val count = source.read(buffer)
            if (count < 0) break
            copied += count
            if (count == 0 || copied > length) throw Failure("verify")
            sha.update(buffer, 0, count)
            write(buffer, count)
        }
        if (copied != length) throw Failure("verify")
        return sha.digest()
    }

    private data class Metadata(val name: String?, val size: Long?)

    private fun readMetadata(uri: Uri): Metadata =
        resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)
            ?.use { row ->
                if (!row.moveToFirst()) throw Failure("verify")
                val name = row.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val size = row.getColumnIndex(OpenableColumns.SIZE)
                Metadata(
                    if (name >= 0 && !row.isNull(name)) row.getString(name) else null,
                    if (size >= 0 && !row.isNull(size)) row.getLong(size).takeIf { it >= 0 } else null,
                )
            } ?: throw Failure("verify")

    fun close() {
        channel.setMethodCallHandler(null)
        closed.set(true)
        current = null
        worker.shutdown()
    }

    private companion object {
        const val CREATE_DOCUMENT = 0x5A02
        const val READ_WRITE = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        const val MAX_BYTES = 64 * 1024 * 1024L
        const val RETAIN_MILLIS = 24 * 60 * 60 * 1000L
        val tokenPattern = Regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
        val mimeExtensions = mapOf(
            "image/jpeg" to "jpg", "image/png" to "png", "image/webp" to "webp",
            "application/pdf" to "pdf", "video/mp4" to "mp4", "text/plain" to "txt",
        )

        fun validDisplayName(value: String, maxLength: Int) =
            value.isNotBlank() && value.length <= maxLength &&
                value.none { it < ' ' || it == '\u007F' || it == '/' || it == '\\' }
    }
}
