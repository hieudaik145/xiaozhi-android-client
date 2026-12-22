import java.security.MessageDigest

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The opt-in lock-screen experiment must not silently pull an opaque
// native dependency into release builds. See ROBOTAI-ANDROID-LOCK-WAKE.vi.md.
val lockWakeAar = file("local-deps/sherpa-onnx-lockwake.aar")
val lockWakeDigest = file("local-deps/sherpa-onnx-lockwake.sha256")
val lockWakeExpectedDigest = "733a861f807b9ba02e1debfbd37e986fb2baa77c2d11b3d2daac635852e406e5"
check(lockWakeAar.isFile && lockWakeDigest.isFile) {
    "Missing verified Sherpa lock-wake dependency. See ROBOTAI-ANDROID-LOCK-WAKE.vi.md."
}
val sha = MessageDigest.getInstance("SHA-256")
lockWakeAar.inputStream().use { input ->
    val bytes = ByteArray(65536)
    while (true) {
        val count = input.read(bytes)
        if (count < 0) break
        sha.update(bytes, 0, count)
    }
}
val lockWakeActualDigest = sha.digest().joinToString("") { "%02x".format(it.toInt() and 255) }
check(lockWakeDigest.readText().trim() == lockWakeActualDigest &&
    lockWakeActualDigest == lockWakeExpectedDigest) {
    "Sherpa lock-wake dependency SHA-256 mismatch."
}
dependencies {
    debugImplementation(files(lockWakeAar))
}

androidComponents {
    beforeVariants(selector().withBuildType("release")) { it.enable = false }
}

android {
    buildFeatures { buildConfig = true }
    namespace = "com.lhht.ai_assistant"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "27.0.12077973"

    // Local speech detection. Built from pinned sources; bundled redistribution notices.
    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    sourceSets.getByName("main").assets.srcDir("src/main/cpp/notices")

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.lhht.ai_assistant"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        externalNativeBuild {
            cmake {
                arguments += "-DANDROID_STL=c++_static"
            }
        }
    }

    buildTypes {
        release {
            // Do not sign distribution builds with a debug identity.
            // 启用R8优化
            isMinifyEnabled = true
            isDebuggable = false
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
        
        debug {
            applicationIdSuffix = ".robotai.debug"
            // 启用更好的调试性能
            isMinifyEnabled = false
            isShrinkResources = false
            isDebuggable = true
        }
    }
}

flutter {
    source = "../.."
}
