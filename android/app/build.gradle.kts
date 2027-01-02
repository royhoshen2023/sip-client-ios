import groovy.json.JsonSlurper
import java.util.Properties

plugins {
  alias(libs.plugins.android.application)
  alias(libs.plugins.compose.compiler)
}

// Release signing (the Play upload key): from android/upload.properties on your computer, or from the
// environment in CI. Neither is in the repository. Without them the release build is left unsigned.
val upload = Properties().apply {
  val file = rootProject.file("upload.properties")
  if (file.exists()) file.inputStream().use { load(it) }
}
fun uploadValue(name: String): String? = upload.getProperty(name) ?: System.getenv("SIPPHONE_UPLOAD_${name.uppercase()}")

// Firebase Cloud Messaging wakes the app for calls after it was closed. Its settings come from
// app/google-services.json (Firebase console → Project settings → Your apps), read here instead of by
// Google's Gradle plugin. The file isn't secret. Without it the app builds and works, but calls ring only
// while it runs (the Account tab says so).
val appId = "com.royhoshen2023.sipphone"

// Android Auto (car/ and src/car/): in test builds always, in a release build only with -PandroidAuto=true.
// Google takes calling apps for cars on Play's internal and closed testing tracks only while the category is
// in beta, and rejects them in open testing and production, so the tag workflow's Play build leaves it out.
val androidAuto = providers.gradleProperty("androidAuto").map { it.toBoolean() }.getOrElse(false)
val googleServices = file("google-services.json").takeIf { it.exists() }?.let { JsonSlurper().parse(it) as Map<*, *> }

/** The values Firebase reads from the app's resources at start-up, for this package, or none. */
fun firebaseValues(packageName: String): Map<String, String> {
  val json = googleServices ?: return emptyMap()
  val project = json["project_info"] as Map<*, *>
  val client = (json["client"] as List<*>).map { it as Map<*, *> }.firstOrNull {
    ((it["client_info"] as Map<*, *>)["android_client_info"] as Map<*, *>)["package_name"] == packageName
  } ?: run {
    logger.warn("google-services.json has no app $packageName: that build can't receive pushes")
    return emptyMap()
  }
  val values = mapOf(
    "google_app_id" to (client["client_info"] as Map<*, *>)["mobilesdk_app_id"],
    "gcm_defaultSenderId" to project["project_number"],
    "google_api_key" to ((client["api_key"] as List<*>).first() as Map<*, *>)["current_key"],
    "project_id" to project["project_id"],
    "google_storage_bucket" to project["storage_bucket"],
  )
  return values.mapNotNull { (name, value) -> (value as? String)?.let { name to it } }.toMap()
}

/** Firebase's resource values and the project id (BuildConfig.PUSH_PROJECT, "" for no push) of a build type. */
fun com.android.build.api.dsl.ApplicationBuildType.push(packageName: String) {
  val values = firebaseValues(packageName)
  values.forEach { (name, value) -> resValue("string", name, value) }
  buildConfigField("String", "PUSH_PROJECT", "\"${values["project_id"] ?: ""}\"")
}

android {
  namespace = "com.royhoshen2023.sipphone"
  compileSdk {
    version = release(37) { minorApiLevel = 2 }
  }
  defaultConfig {
    applicationId = appId
    minSdk = 28
    targetSdk = 36
    versionCode = 7
    versionName = "0.2.0"
    manifestPlaceholders["appLabel"] = "SipPhone"
    // Phones from the last ten years; leaves out the emulator-only x86 builds of linphone.
    ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a") }
  }

  signingConfigs {
    // A fixed debug key, so a newer test build installs over an older one wherever it was built.
    // It is public: it signs only the test app (com.royhoshen2023.sipphone.dev), never the Play app.
    getByName("debug") {
      storeFile = file("debug.keystore")
      storePassword = "android"
      keyAlias = "androiddebugkey"
      keyPassword = "android"
    }
    create("upload") {
      uploadValue("storeFile")?.let { storeFile = rootProject.file(it) }
      storePassword = uploadValue("storePassword")
      keyAlias = uploadValue("keyAlias")
      keyPassword = uploadValue("keyPassword")
    }
  }

  buildTypes {
    debug {
      // Its own app next to the Play one, named "SipPhone Dev".
      applicationIdSuffix = ".dev"
      versionNameSuffix = "+debug"
      manifestPlaceholders["appLabel"] = "SipPhone Dev"
      push("$appId.dev")
    }
    release {
      isMinifyEnabled = true
      isShrinkResources = true
      proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
      if (uploadValue("storeFile") != null) signingConfig = signingConfigs.getByName("upload")
      push(appId)
    }
  }
  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }
  buildFeatures {
    compose = true
    buildConfig = true
    resValues = true
  }
  sourceSets {
    fun com.android.build.api.dsl.AndroidSourceSet.car() {
      kotlin.directories += "src/car/kotlin"
      res.directories += "src/car/res"
      manifest.srcFile("src/car/AndroidManifest.xml")
    }
    getByName("debug").car()
    if (androidAuto) getByName("release").car()
  }
  testOptions {
    unitTests.isReturnDefaultValues = true
  }
  packaging {
    resources { excludes += "/META-INF/{AL2.0,LGPL2.1}" }
    // Compressed in the APK: a test build to download is about half the size. Android unpacks them on install.
    jniLibs { useLegacyPackaging = true }
    dex { useLegacyPackaging = true }
  }
}

kotlin {
  jvmToolchain(21)
}

dependencies {
  implementation(libs.linphone)
  implementation(libs.androidx.core.ktx)
  implementation(libs.androidx.core.telecom)
  implementation(libs.androidx.activity.compose)
  implementation(libs.androidx.lifecycle.runtime.compose)
  implementation(libs.androidx.lifecycle.process)
  // linphone plays the phone's own ringtone only with this library present.
  implementation(libs.androidx.media)
  implementation(libs.kotlinx.coroutines.android)
  // Android Auto (see androidAuto above).
  debugImplementation(libs.androidx.car.app)
  if (androidAuto) releaseImplementation(libs.androidx.car.app)
  // Pushes that wake the app for calls (see push/PushService.kt).
  implementation(platform(libs.firebase.bom))
  implementation(libs.firebase.messaging)

  implementation(platform(libs.androidx.compose.bom))
  implementation(libs.androidx.compose.ui)
  implementation(libs.androidx.compose.ui.tooling.preview)
  implementation(libs.androidx.compose.material3)
  // The few extra icons the call screen uses are copied into ui/icons instead of the whole icon library.
  implementation(libs.androidx.compose.material.icons.core)
  debugImplementation(libs.androidx.compose.ui.tooling)

  testImplementation(libs.junit)
  // Android's own org.json is only a stub in unit tests.
  testImplementation(libs.json)
}
