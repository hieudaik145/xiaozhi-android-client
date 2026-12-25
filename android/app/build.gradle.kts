import java.security.MessageDigest

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Keep locally prepared runtime/model artifacts out of source control and release.
fun sha256(inputFile: File): String {
    val sha = MessageDigest.getInstance("SHA-256")
    inputFile.inputStream().use { input ->
        val bytes = ByteArray(65536)
        while (true) {
            val count = input.read(bytes)
            if (count < 0) break
            sha.update(bytes, 0, count)
        }
    }
    return sha.digest().joinToString("") { "%02x".format(it.toInt() and 255) }
}

// Explicit private experiment only. The full native AAR has not been cleared
// for redistribution. Do not mix it with the separate verified KWS-only AAR.
val localBarge = providers.gradleProperty("robotaiLocalBarge").orNull == "true" ||
    providers.environmentVariable("ROBOTAI_LOCAL_BARGE_DEBUG").orNull == "true"
val bargeAar = file("local-deps/barge/sherpa-onnx-b49.aar")
val bargeAssets = file("local-deps/barge/assets")
if (localBarge) {
    check(bargeAar.isFile && sha256(bargeAar) ==
        "cb68749e7a5789d43a6e138a05729ab76b265ba426c7894397ae7902f163ba96") {
        "Missing or mismatched local B49 runtime. See ROBOTAI-B49-BARGE-VERIFY.vi.md."
    }
    val expected = mapOf(
        "robot-barge-asr/encoder.int8.onnx" to "571b7801b887b1ec65630ef3adcf6c3fed610ccdaf4b8c4f8af9d2bbe558331d",
        "robot-barge-asr/decoder.int8.onnx" to "7158b5a057fc56a03df5a95ebc5307d5a58bd67c3180b80c4068056104a9d41c",
        "robot-barge-asr/joiner.int8.onnx" to "857ed7495ac0d7b109fe881a45ed56e0b54de279adc35c9364bfc721358f599a",
        "robot-barge-asr/tokens.txt" to "bcf511255ff5a63c6572885accac84265203fba0be304b7243cb912c3975d1e4",
        "robot-barge-asr/LICENSE.apache2.txt" to "1eb85fc97224598dad1852b5d6483bbcf0aa8608790dcc657a5a2a761ae9c8c6",
        "robot-barge-asr/README.md" to "b5236483a3a570203607f4d36b69b9c779362d279f4b02d46f6e886d932a3cb1",
    )
    val actual = if (bargeAssets.isDirectory) bargeAssets.walkTopDown()
        .filter { it.isFile }.map { it.relativeTo(bargeAssets).invariantSeparatorsPath }.toSet()
        else emptySet()
    check(actual == expected.keys && expected.all { (name, hash) ->
        sha256(bargeAssets.resolve(name)) == hash
    }) { "Local B49 assets must match the six pinned files exactly." }
}

// Preserve the existing reviewed English KWS route whenever its prepared
// dependency is present. A clean public checkout can build without it; that
// route is unavailable rather than silently substituting another detector.
val lockWakeAar = file("local-deps/sherpa-onnx-lockwake.aar")
val lockWakeDigest = file("local-deps/sherpa-onnx-lockwake.sha256")
val localKws = !localBarge && (lockWakeAar.exists() || lockWakeDigest.exists())
if (localKws) {
    val expected = "733a861f807b9ba02e1debfbd37e986fb2baa77c2d11b3d2daac635852e406e5"
    check(lockWakeAar.isFile && lockWakeDigest.isFile &&
        lockWakeDigest.readText().trim() == expected && sha256(lockWakeAar) == expected) {
        "Missing or mismatched KWS-only runtime. See ROBOTAI-ANDROID-LOCK-WAKE.vi.md."
    }
}
dependencies {
    if (localKws) debugImplementation(files(lockWakeAar))
    if (localBarge) debugImplementation(files(bargeAar))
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
    sourceSets.getByName("debug").apply {
        java.srcDir(if (localKws) "src/lockWakeLocal/java" else "src/lockWakeUnavailable/java")
        java.srcDir(if (localBarge) "src/bargeLocal/java" else "src/bargeUnavailable/java")
        if (localBarge) assets.srcDir(bargeAssets)
    }
    // No optional debug dependency or model is compiled into profile/release.
    for (name in listOf("profile", "release")) {
        sourceSets.maybeCreate(name).apply {
            java.srcDir("src/lockWakeUnavailable/java")
            java.srcDir("src/bargeUnavailable/java")
        }
    }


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
        buildConfigField("boolean", "ROBOTAI_LOCAL_KWS", "false")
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
            buildConfigField("boolean", "ROBOTAI_LOCAL_KWS", localKws.toString())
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
