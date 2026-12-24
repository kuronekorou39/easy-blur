plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.easyblur.easy_blur_app"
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
        applicationId = "com.easyblur.easy_blur_app"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            val keystorePath = System.getenv("KEYSTORE_PATH")
            if (!keystorePath.isNullOrEmpty()) {
                storeFile = file(keystorePath)
                storePassword = System.getenv("KEYSTORE_PASSWORD")
                keyAlias = System.getenv("KEY_ALIAS")
                keyPassword = System.getenv("KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        // 開発用のビルドは別アプリとして入るようにする。リリース版とは署名が
        // 違って上書きできず、入れ直すと編集中のプロジェクトが消えるため
        debug {
            applicationIdSuffix = ".dev"
        }
        maybeCreate("profile").applicationIdSuffix = ".dev"
        release {
            // KEYSTORE_PATH 環境変数がある場合は release signing、なければ debug signing
            signingConfig = if (!System.getenv("KEYSTORE_PATH").isNullOrEmpty()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

// 配布する APK は arm64 のみ。除外しないと、顔検出ライブラリの
// 他アーキテクチャ版まで同梱されて APK が約 15MB 大きくなる。
// デバッグビルドはエミュレータ（x86_64）でも動かせるよう対象外にする
androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        variant.packaging.jniLibs.excludes.addAll(
            "lib/x86/**",
            "lib/x86_64/**",
            "lib/armeabi-v7a/**",
        )
    }
}

flutter {
    source = "../.."
}

dependencies {
    // 顔検出（モデル同梱版。Play Services からのモデル取得を行わず端末内で完結する）
    implementation("com.google.mlkit:face-detection:16.1.7")
}
