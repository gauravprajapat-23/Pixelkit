package com.example.pixelkit

import java.io.File
import java.io.IOException
import java.nio.file.DirectoryIteratorException
import java.nio.file.FileAlreadyExistsException
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.NoSuchFileException
import java.nio.file.Path
import java.nio.file.attribute.BasicFileAttributes

/**
 * Process-wide ownership of private imports and staged outputs. Activity/engine
 * cleanup does not clear ownership. A token is retained until its corresponding
 * app-owned file has actually gone; age never invalidates a live token.
 *
 * All eligible producers use createOwned() before handing any path to their
 * workers or to Dart. Do not put persistent drafts, content URIs, share copies,
 * exported files or history in the four private, non-persistent buckets.
 */
internal class PixelTemporaryCachePolicy(
    private val nowMillis: () -> Long = System::currentTimeMillis,
) {
    internal data class Result(
        val filesRemoved: Int = 0,
        val bytesRemoved: Long = 0,
        val failedFiles: Int = 0,
        val scanIncomplete: Boolean = false,
    ) {
        operator fun plus(other: Result): Result = Result(
            filesRemoved + other.filesRemoved,
            bytesRemoved + other.bytesRemoved,
            failedFiles + other.failedFiles,
            scanIncomplete || other.scanIncomplete,
        )
    }

    private val gate = Any()
    private val owned = HashSet<Path>()

    fun createOwned(directory: File, token: String): File = synchronized(gate) {
        if (!tokenPattern.matches(token) || owned.size >= MAX_ACTIVE_FILES) throw IOException()
        val path = bucketPath(directory)
        val parent = path.parent ?: throw IOException()
        if (!Files.isDirectory(parent, LinkOption.NOFOLLOW_LINKS)) throw IOException()
        try {
            Files.createDirectory(path)
        } catch (_: FileAlreadyExistsException) {
            // Another legitimate app operation may have created the directory.
        }
        if (!Files.isDirectory(path, LinkOption.NOFOLLOW_LINKS)) throw IOException()
        val file = path.resolve(token)
        Files.createFile(file)
        owned.add(file)
        file.toFile()
    }

    /** Does not follow a symlink, even if it uses a seemingly valid UUID. */
    fun releaseOwned(file: File): Boolean = synchronized(gate) {
        try {
            if (!tokenPattern.matches(file.name)) return@synchronized false
            val path = bucketPath(file.parentFile ?: return@synchronized false)
            val bucket = attributes(path)
            if (bucket == null) {
                owned.remove(path.resolve(file.name))
                return@synchronized true
            }
            if (!bucket.isDirectory) return@synchronized false
            val target = path.resolve(file.name)
            val item = attributes(target)
            if (item != null && !item.isRegularFile) return@synchronized false
            Files.deleteIfExists(target)
            owned.remove(target)
            true
        } catch (_: IOException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }

    fun clearExpired(cacheRoot: File): Result {
        val cutoff = cutoff()
        return directoryNames.fold(Result()) { total, name ->
            total + pruneDirectory(File(cacheRoot, name), cutoff)
        }
    }

    /** Same guards apply to maintenance performed when a bridge is attached. */
    fun pruneExpired(directory: File): Result = pruneDirectory(directory, cutoff())

    private fun cutoff(): Long {
        val now = nowMillis()
        return if (now > RETAIN_MILLIS) now - RETAIN_MILLIS else 0
    }

    private fun pruneDirectory(directory: File, cutoff: Long): Result {
        if (cutoff <= 0) return Result()
        var total = Result()
        try {
            val path = bucketPath(directory)
            val bucket = attributes(path) ?: return total
            if (!bucket.isDirectory) return total.copy(scanIncomplete = true)
            Files.newDirectoryStream(path).use { directoryStream ->
                val entries = directoryStream.iterator()
                var scanned = 0
                while (entries.hasNext()) {
                    if (scanned++ >= MAX_DIRECTORY_ENTRIES) {
                        total += Result(scanIncomplete = true)
                        break
                    }
                    val name = entries.next().fileName.toString()
                    if (!tokenPattern.matches(name)) continue
                    total += pruneOne(path, name, cutoff)
                }
            }
        } catch (_: IOException) {
            total += Result(scanIncomplete = true)
        } catch (_: SecurityException) {
            total += Result(scanIncomplete = true)
        } catch (_: DirectoryIteratorException) {
            total += Result(scanIncomplete = true)
        }
        return total
    }

    private fun pruneOne(path: Path, token: String, cutoff: Long): Result = synchronized(gate) {
        val target = path.resolve(token)
        if (target in owned) return@synchronized Result()
        val item = try {
            // Recheck the bucket for a symlink before each removal.
            if (attributes(path)?.isDirectory != true) {
                return@synchronized Result(scanIncomplete = true)
            }
            attributes(target) ?: return@synchronized Result()
        } catch (_: IOException) {
            return@synchronized Result(scanIncomplete = true)
        } catch (_: SecurityException) {
            return@synchronized Result(scanIncomplete = true)
        }
        val written = item.lastModifiedTime().toMillis()
        if (!item.isRegularFile || written <= 0 || written >= cutoff) {
            return@synchronized Result()
        }
        try {
            if (Files.deleteIfExists(target)) {
                Result(filesRemoved = 1, bytesRemoved = item.size())
            } else {
                Result()
            }
        } catch (_: IOException) {
            Result(failedFiles = 1)
        } catch (_: SecurityException) {
            Result(failedFiles = 1)
        }
    }

    private fun bucketPath(directory: File): Path {
        if (directory.name !in directoryNames) throw IOException()
        // Android exposes both /data/user/0 and /data/data aliases; canonicalize
        // the trusted cache parent, never the bucket or deletion target.
        val parent = directory.parentFile?.canonicalFile ?: throw IOException()
        return parent.toPath().resolve(directory.name)
    }

    private fun attributes(path: Path): BasicFileAttributes? = try {
        Files.readAttributes(path, BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS)
    } catch (_: NoSuchFileException) {
        null
    }

    companion object {
        val process = PixelTemporaryCachePolicy()
        const val RETAIN_MILLIS = 24L * 60L * 60L * 1000L
        const val MAX_DIRECTORY_ENTRIES = 1024
        private const val MAX_ACTIVE_FILES = 4096
        private val directoryNames = listOf(
            "pixelkit_input", "pixelkit_pdf_input", "pixelkit_video_input", "pixelkit_output",
        )
        private val tokenPattern = Regex(
            "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}",
        )
    }
}
