plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseKeystore = providers.environmentVariable("MANU_ANDROID_KEYSTORE_PATH").orNull
val releaseStorePassword = providers.environmentVariable("MANU_ANDROID_STORE_PASSWORD").orNull
val releaseKeyAlias = providers.environmentVariable("MANU_ANDROID_KEY_ALIAS").orNull
val releaseKeyPassword = providers.environmentVariable("MANU_ANDROID_KEY_PASSWORD").orNull
val signingValues = listOf(releaseKeystore, releaseStorePassword, releaseKeyAlias, releaseKeyPassword)
val useReleaseKey = signingValues.any { !it.isNullOrBlank() }
require(!useReleaseKey || signingValues.none { it.isNullOrBlank() }) {
    "Set all four MANU_ANDROID signing variables to sign with the release key."
}

android {
    namespace = "app.manuanime.manu_anime"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "app.manuanime.manu_anime"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        val targetPlatforms = providers.gradleProperty("target-platform").orNull
        val splitPerAbi = providers.gradleProperty("split-per-abi").orNull.toBoolean()
        if (targetPlatforms != null && !splitPerAbi) {
            // Filter plugin libraries as well as Flutter's compiled code in a multi-ABI APK.
            val platformAbis = mapOf(
                "android-arm" to "armeabi-v7a",
                "android-arm64" to "arm64-v8a",
                "android-x64" to "x86_64",
            )
            ndk {
                abiFilters.clear()
                abiFilters.addAll(targetPlatforms.split(",").map(platformAbis::getValue))
            }
        }
    }

    signingConfigs {
        if (useReleaseKey) {
            create("distribution") {
                storeFile = file(requireNotNull(releaseKeystore))
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (useReleaseKey) "distribution" else "debug")
        }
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

dependencies {
    implementation("com.unity3d.ads:unity-ads:4.22.0")
}
