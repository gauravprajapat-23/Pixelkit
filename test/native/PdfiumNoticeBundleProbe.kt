package com.example.pixelkit

import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileNotFoundException
import java.nio.file.Files

/** Run with the real, separately checksum-verified bundle; no Android or SDK startup. */
fun main(arguments: Array<String>) {
    val assets = File(arguments.single())
    val base = "pixelkit/pdfium-notices/chromium-8125/"
    val certificate = File("tool/pdf_pages_spike/android_pdfium_8125.sha256")
        .readLines().filter { it.contains("  assets/$base") }
        .map { it.substringAfter("  assets/") }
    check(certificate.size == 22)
    val opened = mutableListOf<String>()
    val bundle = PixelPdfiumNoticeBundle { name ->
        opened += name
        Files.newInputStream(File(assets, name).toPath())
    }
    check(bundle.read("../LICENSE") == null && bundle.read("licenses/icu.txt") == null)
    check(opened.isEmpty())
    check(bundle.available() && opened == certificate)
    val names = certificate.map { it.substringAfterLast('/') }
    check(bundle.names() == names && opened == certificate)
    for ((index, name) in names.withIndex()) {
        val bytes = File(assets, certificate[index]).readBytes()
        val encoding = if (name == "freetype.txt") Charsets.ISO_8859_1 else Charsets.UTF_8
        val notice = requireNotNull(bundle.read(name))
        check(notice.toByteArray(encoding).contentEquals(bytes))
        if (name == "freetype.txt") check('©' in notice && '\uFFFD' !in notice)
    }
    check(opened == certificate + certificate)

    val missing = PixelPdfiumNoticeBundle { name ->
        if (name == certificate.last()) throw FileNotFoundException()
        File(assets, name).inputStream()
    }
    check(!missing.available())
    check(missing.names() == null && missing.read("LICENSE") == null)

    val replaced = PixelPdfiumNoticeBundle { name ->
        if (name == certificate[1]) ByteArrayInputStream("not the notice".toByteArray())
        else File(assets, name).inputStream()
    }
    check(!replaced.available() && replaced.names() == null)

    val oversized = PixelPdfiumNoticeBundle {
        ByteArrayInputStream(ByteArray(32 * 1024 + 1) { 'x'.code.toByte() })
    }
    check(!oversized.available() && oversized.names() == null)
    var replacedAfterProbe = false
    val recheck = PixelPdfiumNoticeBundle { name ->
        if (replacedAfterProbe) ByteArrayInputStream("modified".toByteArray())
        else File(assets, name).inputStream()
    }
    check(recheck.available())
    replacedAfterProbe = true
    check(recheck.read("LICENSE") == null)
    println("PDFium notice asset probe passed: 22 exact indexed text files, allowlist, missing, replaced, oversized, rechecked.")
}
