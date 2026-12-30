// ANDROID_PREFS_ROOT workaround (retired).
//
// Android Studio used to export ANDROID_PREFS_ROOT and AGP 8.7.x resolved
// AndroidLocationsBuildService from it, crashing the build when the IDE and
// the command line disagreed about the SDK path. The old fix mutated the
// process environment through reflection onto System.getenv()'s internal map,
// which is unsupported, silently fails on JDK 17+ (strong encapsulation) and
// hid the real error when it did. AGP 8.9.1 resolves the SDK from
// local.properties / ANDROID_HOME instead, so the hack is gone: if a build
// ever fails inside AndroidLocationsBuildService, unset ANDROID_PREFS_ROOT in
// the shell that launches Gradle rather than patching it at runtime.
if (System.getenv("ANDROID_PREFS_ROOT") != null) {
    println(
        "WARNING: ANDROID_PREFS_ROOT is set (${System.getenv("ANDROID_PREFS_ROOT")}); " +
            "AGP < 8.9 could mislocate the Android SDK. Safe to ignore if the build succeeds.",
    )
}

pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "8.9.1" apply false
    id("org.jetbrains.kotlin.android") version "2.1.0" apply false
    id("com.google.gms.google-services") version "4.4.4" apply false
    id("com.google.firebase.crashlytics") version "3.0.8" apply false
}

include(":app")
