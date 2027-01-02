import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

android {
    namespace = "com.ari1008.tribune"
    compileSdk { version = release(37) { minorApiLevel = 2 } }

    defaultConfig {
        applicationId = "com.ari1008.tribune"
        minSdk = 24
        // Not 37: Android 17 would then close the home network, where the server is, until a permission is given. 36 keeps it open.
        targetSdk = 36
        versionCode = 34
        versionName = "2.10"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        buildConfigField("boolean", "UPDATES_ITSELF", "true")
    }
    // The key that signs what is sent to Google Play. It stays on the machine that sends it, never in the repository.
    val playKey = rootProject.file("keystore.properties").takeIf { it.exists() }?.let { file -> Properties().apply { file.inputStream().use(::load) } }
    if (playKey != null) signingConfigs.create("play") {
        storeFile = file(playKey.getProperty("storeFile"))
        keyAlias = playKey.getProperty("keyAlias")
        // Given at the time by whoever builds: no password is written in a file.
        storePassword = providers.environmentVariable("PLAY_KEY_PASSWORD").orNull
        keyPassword = storePassword
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            // A test build people install by hand: signed with this machine's debug key, never a key in the repository.
            signingConfig = signingConfigs.getByName("debug")
        }
        // For Google Play, which updates the app itself and forbids it to do so: ./gradlew bundlePlay
        create("play") {
            initWith(getByName("release"))
            matchingFallbacks += "release"
            signingConfig = signingConfigs.findByName("play")
            buildConfigField("boolean", "UPDATES_ITSELF", "false")
        }
    }
    sourceSets.getByName("play").kotlin.directories += "src/release/java"
    buildFeatures { compose = true; buildConfig = true }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }
    testOptions { unitTests.isReturnDefaultValues = true }
    androidResources { generateLocaleConfig = false }
    // The libraries' own words come in eighty languages otherwise.
    androidResources { localeFilters += listOf("en", "fr") }
    packaging {
        resources.excludes += listOf("META-INF/{AL2.0,LGPL2.1}", "kotlin/**", "DebugProbesKt.bin")
        // Compressed: Tailscale's code alone weighs 37 MB otherwise in a file people download by hand.
        jniLibs.useLegacyPackaging = true
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.foundation)
    implementation(libs.compose.material3)
    implementation(libs.activity.compose)
    implementation(libs.lifecycle.compose)
    implementation(libs.media3.exoplayer)
    implementation(libs.media3.hls)
    implementation(libs.media3.okhttp)
    implementation(libs.media3.session)
    implementation(libs.media3.ui)
    implementation(libs.okhttp)
    implementation(libs.coil.compose)
    implementation(libs.coil.okhttp)
    implementation(libs.serialization.json)
    implementation(libs.coroutines.android)
    implementation(libs.zxing)
    implementation(libs.camera.camera2)
    implementation(libs.camera.view)
    testImplementation(libs.junit)
    testImplementation(libs.okhttp.mockwebserver)
    testImplementation(libs.coroutines.test)
    androidTestImplementation(libs.junit)
    androidTestImplementation(libs.test.runner)
}
