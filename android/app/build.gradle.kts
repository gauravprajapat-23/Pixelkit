plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// These opt-in source roots exist only in debug. Keep the normal and release
// dependency graphs unchanged so an untested backend cannot ship by default.
val enableNativeVideoPreview = providers.gradleProperty("pixelkit.dev.video")
    .map { it == "true" }.orElse(false)
val enableNativeOcrPreview = providers.gradleProperty("pixelkit.dev.ocr")
    .map { it == "true" }.orElse(false)

android {
    namespace = "com.example.pixelkit"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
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

    sourceSets.named("debug") {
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
