plugins {
  alias(libs.plugins.android.application)
  alias(libs.plugins.compose.compiler)
  alias(libs.plugins.kotlin.serialization)
}

// Version: VERSION file + commit count (the same number the Mac and desktop builds use).
val buildNumber = providers.exec {
  commandLine("git", "rev-list", "--count", "HEAD")
  isIgnoreExitValue = true
}.standardOutput.asText.map { it.trim().toIntOrNull() ?: 1 }
val appVersion = rootProject.file("../VERSION").readText().trim()

android {
  namespace = "com.tecnomanu.pasala"
  compileSdk = 36
  defaultConfig {
    applicationId = "com.tecnomanu.pasala"
    minSdk = 29
    targetSdk = 36
    versionCode = buildNumber.get()
    versionName = "$appVersion.${buildNumber.get()}"
  }

  buildTypes {
    release {
      // Same key as debug builds, so a release APK updates a phone that had a debug build (and vice versa).
      // CI writes the key to ~/.android/debug.keystore from a repository secret.
      signingConfig = signingConfigs.getByName("debug")
      isMinifyEnabled = false
      proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
    }
  }
  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }
  buildFeatures {
    compose = true
    buildConfig = true
    aidl = false
    shaders = false
  }
  packaging {
    resources {
      excludes += "/META-INF/{AL2.0,LGPL2.1}"
    }
  }
}

kotlin {
  jvmToolchain(17)
}

dependencies {
  implementation(project(":shared"))
  implementation(platform(libs.androidx.compose.bom))
  implementation(libs.androidx.core.ktx)
  implementation(libs.androidx.lifecycle.runtime.ktx)
  implementation(libs.androidx.lifecycle.runtime.compose)
  implementation(libs.androidx.lifecycle.viewmodel.compose)
  implementation(libs.androidx.lifecycle.process)
  implementation(libs.androidx.activity.compose)
  implementation(libs.androidx.compose.ui)
  implementation(libs.androidx.compose.ui.tooling.preview)
  implementation(libs.androidx.compose.material3)
  implementation(libs.androidx.compose.material.icons)
  debugImplementation(libs.androidx.compose.ui.tooling)

  implementation(libs.kotlinx.coroutines.android)
  implementation(libs.kotlinx.serialization.json)
  implementation(libs.okhttp)
  implementation(libs.coil.compose)
  implementation(libs.coil.video)
  implementation(libs.zxing.embedded) { isTransitive = false }
  implementation(libs.zxing.core)
}
