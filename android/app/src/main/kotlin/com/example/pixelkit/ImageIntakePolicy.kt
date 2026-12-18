package com.example.pixelkit

import java.util.Locale

internal object ImageIntakePolicy {
    const val maxBytes = 32L * 1024 * 1024
    const val maxBatchItems = 8
    const val maxBatchBytes = 64L * 1024 * 1024

    enum class ByteLimit { single, batch }

    // Compare with remaining budget rather than adding untrusted hints.
    fun exceeded(bytes: Long, remainingBatch: Long = Long.MAX_VALUE): ByteLimit? = when {
        bytes > maxBytes -> ByteLimit.single
        bytes > remainingBatch -> ByteLimit.batch
        else -> null
    }
    private const val maxPixels = 24_000_000L
    private const val maxEdge = 16_384
    val mimeTypes: Array<String> get() = arrayOf("image/jpeg", "image/png", "image/webp")

    fun detectMime(bytes: ByteArray, validBytes: Int = bytes.size): String? {
        require(validBytes in 0..bytes.size)
        fun at(index: Int) = bytes[index].toInt() and 0xff
        fun asciiEquals(offset: Int, expected: String): Boolean =
            validBytes >= offset + expected.length &&
                expected.indices.all { at(offset + it) == expected[it].code }
        return when {
            validBytes >= 3 && at(0) == 0xff && at(1) == 0xd8 && at(2) == 0xff -> "image/jpeg"
            validBytes >= 8 && at(0) == 0x89 && asciiEquals(1, "PNG\r\n\u001a\n") -> "image/png"
            asciiEquals(0, "RIFF") && asciiEquals(8, "WEBP") -> "image/webp"
            else -> null
        }
    }

    fun dimensionsAllowed(width: Int, height: Int): Boolean =
        width in 1..maxEdge && height in 1..maxEdge && width.toLong() * height <= maxPixels

    fun metadataMatches(name: String?, reportedMime: String?, sniffedMime: String): Boolean {
        val reported = when (val mime = reportedMime?.substringBefore(';')?.trim()?.lowercase(Locale.ROOT)) {
            "image/jpg", "image/pjpeg" -> "image/jpeg"
            null, "", "*/*", "image/*", "application/octet-stream" -> null
            else -> mime
        }
        val extension = name?.substringAfterLast('.', "")?.lowercase(Locale.ROOT)
        val named = when (extension) {
            "jpg", "jpeg", "jpe", "jfif" -> "image/jpeg"
            "png" -> "image/png"
            "webp" -> "image/webp"
            "gif", "bmp", "tif", "tiff", "heif", "heic", "avif", "svg", "pdf", "mp4", "zip" ->
                "unsupported"
            else -> null // Do not require every provider to supply an extension.
        }
        return (reported == null || reported == sniffedMime) &&
            (named == null || named == sniffedMime)
    }

    fun safeName(name: String?, mime: String): String {
        val ext = when (mime) {
            "image/jpeg" -> "jpg"
            "image/png" -> "png"
            else -> "webp"
        }
        val stripped = name.orEmpty()
            .substringAfterLast('/').substringAfterLast('\\')
            .filterNot { it.isISOControl() || Character.getType(it) == Character.FORMAT.toInt() }
            .trim().trim('.').trim()
        val bounded = stripped.take(96).let { if (it.lastOrNull()?.isHighSurrogate() == true) it.dropLast(1) else it }
        return bounded.ifBlank { "selected-image.$ext" }
    }
}
