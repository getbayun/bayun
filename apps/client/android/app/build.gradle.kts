plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.getbayun.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.getbayun.app"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Bayun Dev installs next to Bayun and has early versions (ADR-0094).
    flavorDimensions += "app"
    productFlavors {
        create("stable") {
            dimension = "app"
            manifestPlaceholders["appName"] = "Bayun"
        }
        create("dev") {
            dimension = "app"
            applicationIdSuffix = ".dev"
            manifestPlaceholders["appName"] = "Bayun Dev"
        }
    }

    buildTypes {
        release {
            // GitHub signs releases in a separate job, so that Gradle never sees the key (ADR-0088).
            // A release build on a computer has the debug key.
            signingConfig =
                if (providers.environmentVariable("BAYUN_UNSIGNED").isPresent) null else signingConfigs.getByName("debug")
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
    // Here only for its settings in BayunApplication. It may be newer than what background_downloader asks for.
    implementation("androidx.work:work-runtime:2.12.0")
}
