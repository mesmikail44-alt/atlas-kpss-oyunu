import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.kpssoyun.kpss_tarih_cografya_oyunu"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.kpssoyun.kpss_tarih_cografya_oyunu"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // İmza anahtarı (key.properties + .jks) depoda yoktur. Yoksa release
    // derlemesi deneme anahtarıyla imzalanır; Play'e yükleme için gerçek
    // anahtar android/ klasörüne konmalıdır.
    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = rootProject.file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            // WorkManager/Room sınıflarını R8'den korur (bkz. proguard-rules.pro).
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

// Bu bilgisayardaki derleme sorunu için javac JAVA_HOME'dan ayrı süreçte
// çalıştırılır; JAVA_HOME tanımlı değilse varsayılan davranış kullanılır.
val javaHome: String? = System.getenv("JAVA_HOME")
if (javaHome != null && file("$javaHome/bin/javac.exe").exists()) {
    tasks.withType<org.gradle.api.tasks.compile.JavaCompile>().configureEach {
        options.isFork = true
        options.forkOptions.executable = "$javaHome\\bin\\javac.exe"
    }
}

flutter {
    source = "../.."
}
