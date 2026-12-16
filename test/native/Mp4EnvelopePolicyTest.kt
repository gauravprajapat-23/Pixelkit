package com.example.pixelkit

import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.io.RandomAccessFile
import java.nio.file.Files
import java.io.File

object Mp4EnvelopePolicyTest {
    @JvmStatic
    fun main(args: Array<String>) {
        val policy = VideoIntakePolicy
        val sample = Files.createTempFile("pixelkit-mp4-envelope", ".mp4").toFile()
        var checks = 0
        fun assertThat(value: Boolean) { check(value) { "Case $checks failed" }; checks++ }
        fun checkCode(bytes: ByteArray, code: String?) {
            sample.writeBytes(bytes)
            assertThat(policy.checkContainer(sample) == code)
        }

        fun box(type: String, body: ByteArray, length: Int = body.size + 8): ByteArray {
            val bytes = ByteArrayOutputStream()
            DataOutputStream(bytes).use {
                it.writeInt(length)
                it.write(type.toByteArray(Charsets.US_ASCII))
                it.write(body)
            }
            return bytes.toByteArray()
        }
        fun extended(type: String, body: ByteArray): ByteArray {
            val bytes = ByteArrayOutputStream()
            DataOutputStream(bytes).use {
                it.writeInt(1)
                it.write(type.toByteArray(Charsets.US_ASCII))
                it.writeLong(body.size + 16L)
                it.write(body)
            }
            return bytes.toByteArray()
        }
        fun ftyp(brand: String = "isom") = box("ftyp", brand.toByteArray() + ByteArray(4))
        val moov = box("moov", ByteArray(3))
        val mdat = box("mdat", ByteArray(10))

        try {
            checkCode(ftyp() + moov + mdat, null)
            checkCode(ftyp("mp42") + mdat + moov, null)
            checkCode(box("free", ByteArray(4)) + ftyp() + moov + mdat, null)
            checkCode(ftyp() + moov + extended("mdat", ByteArray(10)), null)
            checkCode(ftyp() + moov + box("mdat", ByteArray(10), 0), null)
            checkCode(ftyp("qt  ") + moov + mdat, "unsupported")
            checkCode(ftyp("heic") + moov + mdat, "unsupported")
            checkCode(ftyp("avif") + moov + mdat, "unsupported")
            checkCode(box("moov", ByteArray(4)) + ftyp() + mdat, "unsupported")
            checkCode(ftyp() + mdat, "corrupt")
            checkCode(ftyp() + moov, "corrupt")
            checkCode(ftyp() + moov + box("mdat", ByteArray(0)), "corrupt")
            checkCode(ftyp() + moov + mdat + byteArrayOf(42), "corrupt")
            checkCode(ftyp() + moov + box("mdat", ByteArray(2), 30), "corrupt")
            checkCode(ftyp() + ftyp() + moov + mdat, "corrupt")
            checkCode(ftyp() + moov + box("moov", ByteArray(2)) + mdat, "corrupt")
            checkCode(ftyp() + box("pssh", ByteArray(8)) + moov + mdat, "protected")
            checkCode(box("free", ByteArray(2049)) + ftyp() + moov + mdat, "corrupt")
            RandomAccessFile(sample, "rw").use { it.setLength(policy.MAX_BYTES + 1) }
            assertThat(policy.checkContainer(sample) == "oversized")
            assertThat(policy.metadataMatches("Clip.MP4", "Video/MP4; stream=none"))
            assertThat(policy.metadataMatches(null, "application/octet-stream"))
            assertThat(!policy.metadataMatches("Clip.mov", "video/mp4"))
            assertThat(!policy.metadataMatches("Clip.mp4", "image/png"))
            assertThat(policy.safeName("../../camera-\u202E.MP4") == "camera-.mp4")
            assertThat(policy.safeName(null) == "selected-video.mp4")
            assertThat(policy.safeName("x".repeat(200) + ".mp4").length == 90)
            assertThat(policy.dimensionsAllowed(3840, 2160))
            assertThat(policy.dimensionsAllowed(2160, 3840))
            assertThat(!policy.dimensionsAllowed(3841, 1080))
            assertThat(!policy.dimensionsAllowed(2161, 2161))
            assertThat(policy.validTrackCodec("video/avc") && policy.validTrackCodec("audio/mp4a-latm"))
            assertThat(!policy.validTrackCodec("application/id3") && !policy.validTrackCodec("audio/"))
            args.forEach { assertThat(policy.checkContainer(File(it)) == null) }
            println("PixelKit MP4 envelope: $checks checks passed (${args.size} real files included)")
        } finally {
            sample.delete()
        }
    }
}
