package com.example.pixelkit

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import java.io.File
import java.io.FileNotFoundException

/** Exposes only one staged copy per exact, temporary chooser URI grant. */
class PixelShareProvider : ContentProvider() {
    private data class SharedFile(val file: File, val name: String, val mime: String)

    override fun onCreate(): Boolean = true

    private fun resolve(uri: Uri): SharedFile {
        val app = context ?: throw FileNotFoundException()
        val parts = uri.pathSegments
        if (uri.scheme != "content" || uri.authority != "${app.packageName}.pixelshare" ||
            parts.size != 3 || parts[0] != "v1" || !tokenPattern.matches(parts[1]) ||
            !validName(parts[2]) || uri.query != null || uri.fragment != null
        ) {
            throw FileNotFoundException()
        }
        val name = parts[2]
        val mime = shareTypes.entries.firstOrNull {
            name.endsWith(".${it.value}", ignoreCase = true)
        }?.key ?: throw FileNotFoundException()
        val root = File(app.cacheDir, "pixelkit_share").canonicalFile
        val file = File(root, parts[1])
        if (file.canonicalFile != file || !file.isFile) throw FileNotFoundException()
        return SharedFile(file, name, mime)
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw FileNotFoundException()
        return ParcelFileDescriptor.open(resolve(uri).file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun getType(uri: Uri): String? =
        try { resolve(uri).mime } catch (_: FileNotFoundException) { null }

    override fun query(
        uri: Uri, projection: Array<out String>?, selection: String?,
        selectionArgs: Array<out String>?, sortOrder: String?,
    ): Cursor? {
        val shared = try { resolve(uri) } catch (_: FileNotFoundException) { return null }
        val columns = (projection ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE))
            .filter { it == OpenableColumns.DISPLAY_NAME || it == OpenableColumns.SIZE }
            .toTypedArray()
        return MatrixCursor(columns, 1).apply {
            addRow(columns.map { if (it == OpenableColumns.DISPLAY_NAME) shared.name else shared.file.length() })
        }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = throw UnsupportedOperationException()
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int =
        throw UnsupportedOperationException()
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int =
        throw UnsupportedOperationException()

    internal companion object {
        val tokenPattern = Regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
        val shareTypes = mapOf(
            "image/jpeg" to "jpg", "image/png" to "png", "image/webp" to "webp",
            "application/pdf" to "pdf", "video/mp4" to "mp4", "text/plain" to "txt",
        )
        fun validName(value: String) = value.isNotBlank() && value.length <= 120 &&
            value.none { it < ' ' || it == '\u007F' || it == '/' || it == '\\' }
    }
}
