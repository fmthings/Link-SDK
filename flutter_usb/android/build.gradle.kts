group = "com.fmthings.fmlink_usb"
version = "0.1.0"

plugins {
    id("com.android.library")
}

android {
    namespace = "com.fmthings.fmlink_usb"
    compileSdk = 36

    defaultConfig {
        minSdk = 24
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}
