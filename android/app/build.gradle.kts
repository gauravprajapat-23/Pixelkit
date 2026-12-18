import java.io.File
import java.nio.file.Files
import java.security.MessageDigest
import java.util.HexFormat

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// These opt-in source roots exist only in debug. Keep the normal and release
// dependency graphs unchanged so an untested backend cannot ship by default.
val enableNativeVideoPreview = providers.gradleProperty("pixelkit.dev.video")
    .map { it == "true" }.orElse(false)
val enableTestAdsPreview = providers.gradleProperty("pixelkit.dev.ads")
    .map { it == "true" }.orElse(false)
val enableNativeOcrPreview = providers.gradleProperty("pixelkit.dev.ocr")
    .map { it == "true" }.orElse(false)

// A supplied local bundle is an explicit *debug-only* opt-in. Nothing is
// downloaded by Gradle. Profile/release do not inherit these source roots.
val debugPdfiumAssets = providers.gradleProperty("pixelkit.dev.pdfAssetsDir")
    .map { path ->
        require(path.isNotBlank()) { "pixelkit.dev.pdfAssetsDir is blank" }
        rootProject.file(path)
    }.orNull
val pdfiumPins = rootProject.file("../tool/pdf_pages_spike/android_pdfium_8125.sha256")

// BEGIN stand-alone PDFium asset verifier (also exercised outside Gradle).
object PixelKitPdfiumVerification {
    fun verify(bundle: File, manifest: File) {
        val line = Regex("""([0-9a-f]{64})  ([A-Za-z0-9_./-]+)""")
        val expected = mutableMapOf<String, String>()
        manifest.readLines(Charsets.UTF_8).filter { it.isNotBlank() && !it.startsWith("#") }
            .forEach { value ->
                val match = requireNotNull(line.matchEntire(value)) { "Malformed PDFium asset pin" }
                val (digest, name) = match.destructured
                require(name.split('/').none { it.isEmpty() || it == "." || it == ".." }) {
                    "Invalid PDFium asset path"
                }
                require(expected.put(name, digest) == null) { "Duplicate PDFium asset pin" }
            }
        val libraries = setOf(
            "jniLibs/arm64-v8a/libpdfium.so",
            "jniLibs/armeabi-v7a/libpdfium.so",
            "jniLibs/x86_64/libpdfium.so",
        )
        val noticePrefix = "assets/pixelkit/pdfium-notices/chromium-8125/"
        require(expected.size == 25 && expected.keys.containsAll(libraries) &&
            expected.keys.all { it in libraries || it.startsWith(noticePrefix) }
        ) { "Invalid reviewed PDFium inventory" }
        val expectedDirectories = expected.keys.flatMap { name ->
            val parts = name.split('/')
            (1 until parts.size).map { length -> parts.take(length).joinToString("/") }
        }.toSet()
        val root = bundle.toPath().toAbsolutePath().normalize()
        require(Files.isDirectory(root) && !Files.isSymbolicLink(root)) {
            "A prepared PDFium bundle is required"
        }
        val seen = mutableSetOf<String>()
        Files.walk(root).use { paths ->
            paths.filter { it != root }.forEach { path ->
                val name = root.relativize(path).joinToString("/") { it.toString() }
                require(!Files.isSymbolicLink(path)) { "Symlink is not a PDFium asset: $name" }
                if (Files.isDirectory(path)) {
                    require(name in expectedDirectories) { "Unexpected PDFium asset directory: $name" }
                } else {
                    val expectedDigest = requireNotNull(expected[name]) {
                        "Unexpected PDFium asset: $name"
                    }
                    require(Files.isRegularFile(path)) { "Non-regular PDFium asset: $name" }
                    val hash = MessageDigest.getInstance("SHA-256")
                    Files.newInputStream(path).use { input ->
                        val buffer = ByteArray(32768)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            hash.update(buffer, 0, count)
                        }
                    }
                    require(HexFormat.of().formatHex(hash.digest()) == expectedDigest) {
                        "PDFium asset checksum mismatch: $name"
                    }
                    seen.add(name)
                }
            }
        }
        require(seen == expected.keys) {
            "Missing PDFium assets: ${(expected.keys - seen).sorted().joinToString(", ")}"
        }
    }
}
// END stand-alone PDFium asset verifier.

debugPdfiumAssets?.let { bundle ->
    // Fail on bad opt-in configuration immediately and check again before
    // debug build work, so edits after configuration are caught.
    PixelKitPdfiumVerification.verify(bundle, pdfiumPins)
    val verifyPdfium = tasks.register("verifyPixelKitDebugPdfiumAssets") {
        inputs.dir(bundle)
        inputs.file(pdfiumPins)
        doLast { PixelKitPdfiumVerification.verify(bundle, pdfiumPins) }
    }
    tasks.matching {
        it.name in setOf("preDebugBuild", "mergeDebugJniLibFolders", "mergeDebugAssets")
    }.configureEach { dependsOn(verifyPdfium) }
}

android {
    namespace = "com.example.pixelkit"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        buildConfig = true
    }

    defaultConfig {
        buildConfigField("boolean", "PIXELKIT_PDFIUM_ENABLED", "false")
        // Temporary development identity. Never use this ID in Play.
        applicationId = "com.example.pixelkit.dev"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26
        targetSdk = 36
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes.named("debug") {
        if (debugPdfiumAssets != null) {
            buildConfigField("boolean", "PIXELKIT_PDFIUM_ENABLED", "true")
        }
    }

    if (debugPdfiumAssets != null) {
        // Preserve the audited shared-object bytes; verify the final zip
        // alignment separately on an explicitly authorized Android artifact.
        packaging.jniLibs.keepDebugSymbols.add("**/libpdfium.so")
    }

    sourceSets.named("debug") {
        if (enableTestAdsPreview.get()) {
            // One manifest per app source set; this alternate preserves debug INTERNET.
            manifest.srcFile("src/nativeAds/AndroidManifest.xml")
            kotlin.srcDir("src/nativeAds/kotlin")
        }
        debugPdfiumAssets?.let { bundle ->
            jniLibs.srcDir(bundle.resolve("jniLibs"))
            assets.srcDir(bundle.resolve("assets"))
        }
        if (enableNativeVideoPreview.get()) {
            kotlin.srcDir("src/nativeVideo/kotlin")
            kotlin.srcDir(rootProject.file("../tool/media3_spike"))
        }
        if (enableNativeOcrPreview.get()) {
            kotlin.srcDir(rootProject.file("../tool/ocr_spike"))
        }
    }

}

// Keep Play-ready output disabled until the package and signing are approved.
androidComponents {
    beforeVariants(selector().withBuildType("release")) { variant ->
        variant.enable = false
    }
}

dependencies {
    if (enableTestAdsPreview.get()) {
        add("debugImplementation", "com.google.android.gms:play-services-ads:25.6.0")
        add("debugImplementation", "com.google.android.ump:user-messaging-platform:4.0.0")
    }
    if (enableNativeVideoPreview.get()) {
        add("debugImplementation", "androidx.media3:media3-transformer:1.11.1")
        add("debugImplementation", "androidx.media3:media3-effect:1.11.1")
    }
    if (enableNativeOcrPreview.get()) {
        // Bundled Latin model; never substitute Play Services' remote model.
        add("debugImplementation", "com.google.mlkit:text-recognition:16.0.1")
        add("debugImplementation", "androidx.exifinterface:exifinterface:1.4.2")
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
