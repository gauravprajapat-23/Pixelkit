package com.example.pixelkit

import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.attribute.FileTime

/** Pure host regressions; no Android app build, storage access or Gallery. */
fun main() {
    val base = Files.createTempDirectory("pixelkit-temporary-cache-probe-").toFile()
    val now = 5 * PixelTemporaryCachePolicy.RETAIN_MILLIS
    val old = now - PixelTemporaryCachePolicy.RETAIN_MILLIS - 1000
    val boundary = now - PixelTemporaryCachePolicy.RETAIN_MILLIS
    fun uuid(n: Int) = "12345678-aaaa-bbbb-cccc-" + n.toString().padStart(12, '0')
    fun setTime(file: File, millis: Long) {
        Files.setLastModifiedTime(file.toPath(), FileTime.fromMillis(millis))
    }
    fun stale(parent: File, n: Int, data: String = "old"): File =
        File(parent, uuid(n)).apply {
            checkNotNull(parentFile).mkdirs()
            writeText(data)
            setTime(this, old)
        }

    try {
        val policy = PixelTemporaryCachePolicy { now }
        val input = File(base, "pixelkit_input")
        val pdf = File(base, "pixelkit_pdf_input")
        val video = File(base, "pixelkit_video_input")
        val output = File(base, "pixelkit_output")

        val oldInput = stale(input, 1, "one")
        val oldPdf = stale(pdf, 2, "twelve bytes")
        val oldVideo = stale(video, 3, "123456789")
        val oldStage = stale(output, 4, "")
        val originals = stale(File(base, "originals"), 5, "keep original")
        val exports = stale(File(base, "Downloads"), 6, "keep exports")
        val share = stale(File(base, "pixelkit_share"), 7, "still shared")
        val scratch = stale(File(base, "pixelkit_video_spike"), 8, "active codec scratch")
        val unrelated = stale(File(base, "webViewCache"), 9, "unrelated")

        val history = File(base, "pixelkit_history/exports.v1.json")
        checkNotNull(history.parentFile).mkdirs()
        history.writeText("[local receipt]")
        setTime(history, old)

        val scopedName = File(output, "not-an-owned-token.txt")
        scopedName.writeText("skip naming mismatch")
        setTime(scopedName, old)
        val nested = stale(File(input, uuid(10)), 11, "do not recurse")
        val alias = File(output, uuid(12))
        Files.createSymbolicLink(alias.toPath(), exports.toPath())
        val recent = stale(pdf, 13)
        setTime(recent, boundary)
        val future = stale(video, 14)
        setTime(future, now + 5_000)
        val unknown = stale(video, 15)
        setTime(unknown, 0)
        val live = policy.createOwned(input, uuid(16))
        val livePdf = policy.createOwned(pdf, uuid(17))
        val liveVideo = policy.createOwned(video, uuid(18))
        val liveOutput = policy.createOwned(output, uuid(19))

        for (item in listOf(live, livePdf, liveVideo, liveOutput)) {
            item.writeText("still in use")
            setTime(item, old)
        }
        live.outputStream().use { pendingWrite ->
            pendingWrite.write("before".toByteArray())
            setTime(live, old)
            // Simulate the same process registering a new Activity/engine:
            // no lifecycle event releases any of the known live UUIDs.
            check(policy.pruneExpired(input) == PixelTemporaryCachePolicy.Result(1, 3))
            val result = policy.clearExpired(base)
            check(result == PixelTemporaryCachePolicy.Result(3, 21)) { result }
            pendingWrite.write("after".toByteArray())
        }
        check(live.readText() == "beforeafter")
        check(!oldInput.exists() && !oldPdf.exists() && !oldVideo.exists() && !oldStage.exists())
        check(listOf(originals, exports, share, scratch, unrelated, history, scopedName, nested).all(File::isFile))
        check(listOf(recent, future, unknown, live, livePdf, liveVideo, liveOutput).all(File::isFile))
        check(Files.isSymbolicLink(alias.toPath()))
        check(!policy.releaseOwned(alias))
        check(exports.readText() == "keep exports")

        check(policy.releaseOwned(live))
        check(policy.releaseOwned(live)) // Already gone is harmless and retires ownership.
        check(policy.releaseOwned(livePdf))
        check(policy.releaseOwned(liveVideo))
        // Only a new process could lose the registry. It cannot restore draft
        // paths from the old process; expired survivors are orphan candidates.
        val freshProcess = PixelTemporaryCachePolicy { now }
        check(freshProcess.clearExpired(base) == PixelTemporaryCachePolicy.Result(1, 12))
        check(!liveOutput.exists() && exports.isFile)

        val otherCache = File(base, "otherCache").apply { mkdirs() }
        val outsideFile = stale(File(base, "externalBucket"), 999, "not owned")
        Files.createSymbolicLink(
            File(otherCache, "pixelkit_output").toPath(),
            checkNotNull(outsideFile.parentFile).toPath(),
        )
        check(policy.clearExpired(otherCache) == PixelTemporaryCachePolicy.Result(scanIncomplete = true))
        check(outsideFile.readText() == "not owned")

        val denseRoot = File(base, "dense").apply { mkdirs() }
        val dense = File(denseRoot, "pixelkit_input")
        repeat(PixelTemporaryCachePolicy.MAX_DIRECTORY_ENTRIES + 1) { index ->
            stale(dense, 1_000 + index, "x")
        }
        val partial = policy.clearExpired(denseRoot)
        check(partial.filesRemoved == PixelTemporaryCachePolicy.MAX_DIRECTORY_ENTRIES)
        check(partial.bytesRemoved == partial.filesRemoved.toLong() && partial.scanIncomplete)
        check(policy.clearExpired(denseRoot) == PixelTemporaryCachePolicy.Result(1, 1))

        println("PixelKit temporary cache policy: age, four buckets, active IO, recreation, orphan lifecycle, no symlinks/recursion, protected outputs and bounded receipts passed")
    } finally {
        // Unlink test symlinks before deleting our synthetic fixture tree.
        Files.walk(base.toPath()).use { paths ->
            paths.sorted(Comparator.reverseOrder()).forEach { path ->
                if (Files.exists(path, LinkOption.NOFOLLOW_LINKS)) Files.deleteIfExists(path)
            }
        }
    }
}
