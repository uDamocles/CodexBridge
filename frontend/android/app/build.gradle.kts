import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val publicRelease = providers.environmentVariable("CODEX_BRIDGE_PUBLIC_RELEASE").orNull == "true"
val signingPath = providers.environmentVariable("CODEX_BRIDGE_ANDROID_SIGNING_FILE").orNull
    ?: if (publicRelease) "${System.getProperty("user.home")}/.config/codex-bridge/release/android-signing.properties" else null
val releaseProperties = Properties()
signingPath?.let { path ->
    val signingFile = file(path)
    if (signingFile.exists()) signingFile.inputStream().use { releaseProperties.load(it) }
}
fun signingValue(property: String, environment: String): String? =
    providers.environmentVariable(environment).orNull ?: releaseProperties.getProperty(property)
val releaseStore = signingValue("storeFile", "CODEX_BRIDGE_ANDROID_KEYSTORE")
val releaseStorePassword = signingValue("storePassword", "CODEX_BRIDGE_ANDROID_STORE_PASSWORD")
val releaseAlias = signingValue("keyAlias", "CODEX_BRIDGE_ANDROID_KEY_ALIAS")
val releaseKeyPassword = signingValue("keyPassword", "CODEX_BRIDGE_ANDROID_KEY_PASSWORD")
val releaseSigningReady = listOf(releaseStore, releaseStorePassword, releaseAlias, releaseKeyPassword).all { !it.isNullOrBlank() }
if (publicRelease && !releaseSigningReady) {
    throw GradleException("Public releases require a private Android signing configuration. Run scripts/create-android-signing.py first.")
}

android {
    namespace = "dev.codexbridge.codex_bridge"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.codexbridge.codex_bridge"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        multiDexEnabled = true
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseSigningReady) {
            create("publicRelease") {
                storeFile = file(releaseStore!!)
                storePassword = releaseStorePassword
                keyAlias = releaseAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (releaseSigningReady) "publicRelease" else "debug")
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
