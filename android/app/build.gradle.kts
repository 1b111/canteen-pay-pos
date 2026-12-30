plugins {
    id("com.android.application")
    id("kotlin-android")
    // Reads google-services.json (the Firebase project this app belongs to).
    id("com.google.gms.google-services")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    // Same id as the previous POS app, so it matches the Firebase setup.
    namespace = "com.zkfingerpos"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "com.zkfingerpos"
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // The fingerprint kit only ships for these two processor types.
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a")
        }
    }

    buildTypes {
        release {
            // TODO before handing out widely: sign with your own release key
            // (see README). Every update must be signed with the same key as
            // the build it replaces, or Android refuses to install it.
            signingConfig = signingConfigs.getByName("debug")

            // Left off on purpose: shrinking has been known to strip parts of
            // the fingerprint kit that are only reached from native code.
            isMinifyEnabled = false
            isShrinkResources = false
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

}

dependencies {
    // ZKTeco fingerprint kit (zkandroidcore, zkandroidfingerservice, zkandroidfpreader).
    implementation(fileTree(mapOf("dir" to "libs", "include" to listOf("*.jar"))))
    // FileProvider, used to hand a downloaded update to the installer.
    implementation("androidx.core:core-ktx:1.13.1")
}

flutter {
    source = "../.."
}
