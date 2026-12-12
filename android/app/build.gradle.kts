import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keyPropertiesFile = rootProject.file("key.properties")
val keyProperties = Properties().apply {
    if (keyPropertiesFile.exists()) keyPropertiesFile.inputStream().use { load(it) }
}

android {
    namespace = "ru.drblack.drblackfit"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "ru.drblack.drblackfit"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Конфигурация подписи создаётся только при наличии key.properties:
    // без неё `file("")` ломает конфигурацию Gradle для ЛЮБОЙ сборки,
    // включая debug, ещё до сообщения из taskGraph-проверки ниже.
    signingConfigs {
        if (keyPropertiesFile.exists()) {
            create("release") {
                val storePath = keyProperties.getProperty("storeFile")
                if (storePath.isNullOrBlank()) {
                    throw GradleException(
                        "В android/key.properties не указан storeFile — путь к хранилищу ключей."
                    )
                }
                storeFile = file(storePath)
                storePassword = keyProperties.getProperty("storePassword")
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            if (keyPropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                file("proguard-rules.pro"),
            )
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    implementation("androidx.window:window:1.0.0")
    implementation("androidx.window:window-java:1.0.0")
}

// Релизная сборка не должна уходить неподписанной: без key.properties падаем с понятным сообщением.
gradle.taskGraph.whenReady {
    val buildingRelease = allTasks.any { it.name.contains("Release") }
    if (buildingRelease && !keyPropertiesFile.exists()) {
        throw GradleException(
            "Не найден android/key.properties. Скопируйте key.properties.example в key.properties " +
                "и укажите путь к хранилищу ключей и пароль перед сборкой release."
        )
    }
}
