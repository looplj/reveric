import java.util.Properties
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 正式签名读取 android/key.properties（CI 由 secrets 生成，不入库）；文件不存在时沿用 debug 签名。
val keystoreProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) {
        file.inputStream().use { load(it) }
    }
}

// FFmpegKit 打包运行库。这里只解出链接所需的文件，不向 APK 重复添加 jniLibs。
val ffmpegKit = configurations.create("ffmpegKitLink") {
    isTransitive = false
}
val ffmpegLibs = layout.buildDirectory.dir("ffmpeg-kit-link")
val extractFfmpegKit = tasks.register<Sync>("extractFfmpegKit") {
    from(ffmpegKit.elements.map { zipTree(it.single().asFile) })
    include("jni/*/libavcodec.so", "jni/*/libavformat.so", "jni/*/libavutil.so", "jni/*/libswscale.so")
    into(ffmpegLibs)
}
tasks.configureEach {
    if (name.startsWith("configureCMake")) {
        dependsOn(extractFfmpegKit)
    }
}

android {
    externalNativeBuild {
        cmake {
            path = file("CMakeLists.txt")
            version = "3.22.1"
        }
    }

    namespace = "ai.reveric"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // flutter_local_notifications 要求：插件使用了需要脱糖的 java.time API。
        isCoreLibraryDesugaringEnabled = true
    }

    splits {
        abi {
            reset()
            include("arm64-v8a")
        }
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "ai.reveric"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // 开启脱糖后方法数会增长，flutter_local_notifications 文档要求一并开启。
        multiDexEnabled = true
        externalNativeBuild {
            cmake {
                arguments += "-DFFMPEG_KIT_LIBS=${ffmpegLibs.get().asFile.invariantSeparatorsPath}/jni"
            }
        }
    }

    signingConfigs {
        if (!keystoreProperties.isEmpty) {
            create("release") {
                storeFile = rootProject.file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
        }
        release {
            signingConfig = if (keystoreProperties.isEmpty) {
                signingConfigs.getByName("debug")
            } else {
                signingConfigs.getByName("release")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = JvmTarget.JVM_17
    }
}

dependencies {
    add(ffmpegKit.name, "com.antonkarpenko:ffmpeg-kit-full-gpl:2.2.3@aar")
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.multidex:multidex:2.0.1")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}
