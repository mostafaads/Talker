plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.talkerapp.talker"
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
        applicationId = "com.talkerapp.talker"
        val windowCaptureEnabled = providers.gradleProperty("talkerWindowCapturePrototype").orNull == "true"
        manifestPlaceholders["windowCapturePrototypeEnabled"] =
            windowCaptureEnabled && applicationId == "com.talkerapp.talker.windowprototype"
        manifestPlaceholders["windowCaptureFixtureEnabled"] =
            windowCaptureEnabled && applicationId == "com.talkerapp.receiptfixture"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

}

dependencies {
    val cameraXVersion = "1.5.3"
    implementation("androidx.activity:activity:1.10.1")
    implementation("androidx.camera:camera-camera2:$cameraXVersion")
    implementation("androidx.camera:camera-lifecycle:$cameraXVersion")
    implementation("androidx.camera:camera-view:$cameraXVersion")
    implementation("cz.adaptech.tesseract4android:tesseract4android:4.9.0")
}

flutter {
    source = "../.."
}
