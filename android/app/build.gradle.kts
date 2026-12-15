import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.sabiwallet.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "27.0.12077973"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
        freeCompilerArgs = listOf("-Werror=false")
    }

    defaultConfig {
        // Application ID (must match google-services.json package_name).
        applicationId = "com.sabiwallet.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = 35
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        multiDexEnabled = true
        // Sako App Link host (AndroidManifest.xml, SakoInboundActivity).
        // PLACEHOLDER: ".invalid" can never resolve or verify. The old
        // domains are not being renewed; the new one is chosen in January
        // 2027. Change only this value (and lib/features/sako/domain/
        // sako_links.dart) then; see docs/SAKO_APPLINKS_PENDING.md.
        manifestPlaceholders["sakoAppLinkHost"] = "sako-app-link-host.invalid"
        // Only build for ARM64 to avoid CMake x86_64 compilation errors
        ndk {
            abiFilters.add("arm64-v8a")
        }
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = keystoreProperties["storeFile"]?.let { file(it) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            // Enable code shrinking and obfuscation with ProGuard rules
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    // Support 16 KB page sizes for Android 15+ compatibility
    // Using useLegacyPackaging=true extracts native libs at install time
    // This bypasses the 16KB alignment requirement for memory-mapped libraries
    packaging {
        jniLibs {
            // Extract native libs at install time instead of memory-mapping from APK
            useLegacyPackaging = true
        }
        resources {
            excludes += listOf("META-INF/*.kotlin_module")
        }
    }

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.0.4")
}

flutter {
    source = "../.."
}
