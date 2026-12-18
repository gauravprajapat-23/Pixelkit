package com.example.pixelkit

import java.nio.file.Files

object PdfEnvelopePolicyTest {
    @JvmStatic
    fun main(args: Array<String>) {
        val policy = PdfIntakePolicy
        val sample = Files.createTempFile("pixelkit-pdf-envelope", ".pdf").toFile()
        var total = 0
        fun checkCode(text: String, expected: String?) {
            sample.writeText(text)
            check(policy.checkPdf(sample) == expected) { "Unexpected envelope outcome on case $total" }
            total += 1
        }
        fun checkCase(ok: Boolean) { check(ok); total += 1 }
        try {
            checkCode("%PDF-1.0\r%one\r%%EOF\r\n", null)
            checkCode("%PDF-1.7\nbody\n%%EOF\n", null)
            checkCode("%PDF-2.0\r\nbody\r\n%%EOF\t \r\n", null)
            checkCode("%PDF-2.0\nbody\n%%EOF", null)
            checkCode("%PDF-1.7\nbody\n%%EOF\nsecond revision\n%%EOF\n", null)
            checkCode("%PDF-1.8\nbody\n%%EOF\n", "unsupported")
            checkCode("%PDF-2.1\nbody\n%%EOF\n", "unsupported")
            checkCode("x%PDF-1.7\nbody\n%%EOF\n", "unsupported")
            checkCode("%PDF-1.7x\nbody\n%%EOF\n", "corrupt")
            checkCode("%PDF-1.7\nbody\n", "corrupt")
            checkCode("%PDF-1.7\nbody\n%%EOF appended\n", "corrupt")
            checkCode("%PDF-1.7\nbody %%EOF\n", "corrupt")
            checkCode("%PDF-1.7\nbody\n%%EOF\n" + " ".repeat(1024), "corrupt")
            checkCase(policy.metadataMatches("good.PDF", "Application/PDF; data=identity"))
            checkCase(policy.metadataMatches("no extension", "application/octet-stream"))
            checkCase(policy.metadataMatches(null, null))
            checkCase(!policy.metadataMatches("renamed.zip", "application/pdf"))
            checkCase(!policy.metadataMatches("report.pdf", "image/png"))
            checkCase(policy.safeName("../../other\u202E.PDF") == "other.pdf")
            checkCase(policy.safeName(null) == "selected-document.pdf")
            checkCase(policy.safeName("x".repeat(200) + ".pdf").length == 90)
            println("PixelKit PDF intake envelope and metadata: $total checks passed")
        } finally {
            sample.delete()
        }
    }
}
