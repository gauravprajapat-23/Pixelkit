package com.example.pixelkit

import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.security.MessageDigest

/** Only reads original notices pinned in tool/pdf_pages_spike/android_pdfium_8125.sha256. */
internal class PixelPdfiumNoticeBundle(private val openAsset: (String) -> InputStream) {
    // This instance has one worker owner. Android assets cannot change while this process is
    // running; reopening a notice still checks its digest before displaying it.
    private var verified = false

    fun contains(name: String): Boolean = name.length <= 48 && name in notices

    fun available(): Boolean {
        if (verified) return true
        var remaining = MAX_TOTAL_BYTES
        for ((_, entry) in notices) {
            val raw = readPinned(entry, minOf(MAX_NOTICE_BYTES, remaining)) ?: return false
            if (strictText(raw, entry) == null) return false
            remaining -= raw.size
        }
        verified = true
        return true
    }

    fun names(): List<String>? = if (available()) notices.keys.toList() else null

    fun read(name: String): String? {
        if (!contains(name) || !available()) return null
        val entry = notices.getValue(name)
        val raw = readPinned(entry, MAX_NOTICE_BYTES) ?: return null
        return strictText(raw, entry)
    }

    private fun readPinned(entry: Notice, byteLimit: Int): ByteArray? = try {
        if (byteLimit <= 0) {
            null
        } else {
            openAsset(PREFIX + entry.assetName).use { input ->
                val content = ByteArrayOutputStream()
                val buffer = ByteArray(4096)
                while (true) {
                    if (Thread.currentThread().isInterrupted) return null
                    val count = input.read(buffer, 0, minOf(buffer.size, byteLimit - content.size() + 1))
                    if (count == -1) break
                    if (count == 0 || count > byteLimit - content.size()) return null
                    content.write(buffer, 0, count)
                }
                val bytes = content.toByteArray()
                val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
                val hexadecimal = digest.joinToString("") { "%02x".format(it) }
                bytes.takeIf { bytes.isNotEmpty() && hexadecimal == entry.sha256 }
            }
        }
    } catch (_: Exception) {
        // No asset path, expected hash, PDF data or implementation exception escapes channel.
        null
    }

    private fun strictText(raw: ByteArray, entry: Notice): String? = try {
        // This exact pinned FreeType notice includes an original Latin-1 copyright byte.
        // Preserve that character instead of replacing it or normalizing the packaged source.
        val encoding = if (entry.assetName == "licenses/freetype.txt") Charsets.ISO_8859_1
            else Charsets.UTF_8
        encoding.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
            .decode(ByteBuffer.wrap(raw)).toString()
    } catch (_: java.nio.charset.CharacterCodingException) {
        null
    }

    private data class Notice(val assetName: String, val sha256: String)

    private companion object {
        const val PREFIX = "pixelkit/pdfium-notices/chromium-8125/"
        const val MAX_NOTICE_BYTES = 32 * 1024
        const val MAX_TOTAL_BYTES = 192 * 1024
        val notices = linkedMapOf(
            "LICENSE" to Notice(
                "LICENSE",
                "ba26c1263131696b86c10496b5066b918a20b7161822a80c274d0080105f6c93",
            ),
            "abseil.txt" to Notice(
                "licenses/abseil.txt",
                "c79a7fea0e3cac04cd43f20e7b648e5a0ff8fa5344e644b0ee09ca1162b62747",
            ),
            "agg23.txt" to Notice(
                "licenses/agg23.txt",
                "c110d3ea2ad77467ce0dcff7d3337e6c8be8049a5103f4b9bd5fd911a77972e5",
            ),
            "catapult.txt" to Notice(
                "licenses/catapult.txt",
                "f0df289ba9d03d857ad1c2f5918861376b1510b71588ffc60eff5c7a7bfedb09",
            ),
            "cpu_features.txt" to Notice(
                "licenses/cpu_features.txt",
                "af272c1b4dd08dd61d43e001d3134119d03ca7a2b057a64f7355fdf27fbea3dd",
            ),
            "dragonbox-Apache2-LLVM.txt" to Notice(
                "licenses/dragonbox-Apache2-LLVM.txt",
                "9e45e856bedccee9f67254082ca11851d954de2fed7448c4bed19ad9aab99a91",
            ),
            "dragonbox-Boost.txt" to Notice(
                "licenses/dragonbox-Boost.txt",
                "c9bff75738922193e67fa726fa225535870d2aa1059f91452c411736284ad566",
            ),
            "fast_float.txt" to Notice(
                "licenses/fast_float.txt",
                "e562f3f974ced7e69dd1db77b820b36bcf8f30377f1aa105723fba449c53c4e6",
            ),
            "freetype.txt" to Notice(
                "licenses/freetype.txt",
                "f4b133e25df1f86ad3ffea453aa0e613f0474f34778dbbb3e437e7b2724937d8",
            ),
            "harfbuzz.txt" to Notice(
                "licenses/harfbuzz.txt",
                "ba8f810f2455c2f08e2d56bb49b72f37fcf68f1f4fade38977cfd7372050ad64",
            ),
            "highway.txt" to Notice(
                "licenses/highway.txt",
                "c71d239df91726fc519c6eb72d318ec65820627232b2f796219e87dcf35d0ab4",
            ),
            "icu.txt" to Notice(
                "licenses/icu.txt",
                "e55522d81edc687a341a4411e0776e54ca654e90147f354a90458aaced4116af",
            ),
            "lcms.txt" to Notice(
                "licenses/lcms.txt",
                "7312b68c5b25e9bf2b828706fb4e29588f22705112f411fd42e1f7d84c3d139a",
            ),
            "libjpeg_turbo.ijg" to Notice(
                "licenses/libjpeg_turbo.ijg",
                "75815e3bf6484201a3c3d17a1bbf10f2e8e3237f84df10a2357ea896db2a81d6",
            ),
            "libjpeg_turbo.md" to Notice(
                "licenses/libjpeg_turbo.md",
                "96f5b328adbb78eeaaec6980d73fd558cb1e4d62560ed615646bc3cf5e532430",
            ),
            "libopenjpeg.txt" to Notice(
                "licenses/libopenjpeg.txt",
                "c5ab0890a737c2dfa7ba675036554f6d17741d98629b0c2a145354d00617e6b2",
            ),
            "libpng.txt" to Notice(
                "licenses/libpng.txt",
                "bdb0a645ea18c60507d0368379b1ac5474b92255fcc2d115e07486a7672ba526",
            ),
            "libunwind.txt" to Notice(
                "licenses/libunwind.txt",
                "b5efebcaca80879234098e52d1725e6d9eb8fb96a19fce625d39184b705f7b6d",
            ),
            "llvm-libc.txt" to Notice(
                "licenses/llvm-libc.txt",
                "ebcd9bbf783a73d05c53ba4d586b8d5813dcdf3bbec50265860ccc885e606f47",
            ),
            "pdfium.txt" to Notice(
                "licenses/pdfium.txt",
                "961eacd9633fff6d051db7208b755e9210e30efac7adec3e6a6d52798f0ccf0e",
            ),
            "simdutf.txt" to Notice(
                "licenses/simdutf.txt",
                "fc8dbc04e03ad4efc08a647ffe7f995b811a95bc04c0e85a56d5277c6593fa5f",
            ),
            "zlib.txt" to Notice(
                "licenses/zlib.txt",
                "33fd641c9f3b0e0be64bc78fea9e94807674cdd70c48477599226cb8956565fe",
            ),
        )
    }
}
