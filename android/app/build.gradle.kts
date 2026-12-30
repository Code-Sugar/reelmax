import com.flutter.gradle.tasks.FlutterTask
import groovy.json.JsonOutput
import groovy.json.JsonSlurper
import java.util.Base64

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val responseEnv = rootProject.file("../.env.reelmax.json")
val apiDefinesScript = rootProject.file("../tool/api_defines.dart")

// AOT builds use Flutter's normal compile-time defines without shipping a JSON asset.
tasks.withType<FlutterTask>().configureEach {
    if (name.endsWith("Release") || name.endsWith("Profile")) {
        inputs.files(responseEnv, apiDefinesScript)
        doFirst {
            val dartBin = requireNotNull(flutterRoot).resolve("bin/cache/dart-sdk/bin")
            val dart = dartBin.resolve(if (File.separatorChar == '\\') "dart.exe" else "dart")
            val existing = dartDefines.orEmpty()
            val config = providers.exec {
                commandLine(dart, apiDefinesScript)
                environment("DART_DEFINES", existing)
                isIgnoreExitValue = true
            }
            if (config.result.get().exitValue != 0) {
                throw GradleException(config.standardError.asText.get().trim())
            }
            dartDefines = config.standardOutput.asText.get().trim()
        }
    }
}

// flutter run also compiles Dart outside Gradle on hot restart.
val debugConfigDir = layout.buildDirectory.dir("generated/reelmaxDebugAssets")
val prepareDebugConfig = tasks.register("prepareReelMaxDebugConfig") {
    val env = responseEnv
    val explicitConfig = providers.gradleProperty("dart-defines").orNull.orEmpty()
        .split(',').filter { it.isNotEmpty() }.any {
            String(Base64.getDecoder().decode(it), Charsets.UTF_8).substringBefore('=') in
                setOf("API_RESPONSE_KEY", "API_RESPONSE_IV", "API_BASE_URL")
        }
    inputs.files(env)
    inputs.property("explicitConfig", explicitConfig)
    outputs.dir(debugConfigDir)
    doLast {
        val config = if (explicitConfig || !env.isFile) emptyMap<Any, Any>() else {
            runCatching { JsonSlurper().parse(env, "UTF-8") as Map<*, *> }
                .getOrElse { throw GradleException("Invalid .env.reelmax.json") }
        }
        val allowed = config.filterKeys { it == "API_RESPONSE_KEY" || it == "API_RESPONSE_IV" }
        if (allowed.isNotEmpty() && (allowed.size != 2 ||
                allowed.values.any { it !is String || it.toByteArray().size != 16 })) {
            throw GradleException("API_RESPONSE_KEY and API_RESPONSE_IV must both be 16 UTF-8 bytes")
        }
        val asset = debugConfigDir.get().file("flutter_assets/reelmax-debug.json").asFile
        asset.parentFile.mkdirs()
        asset.writeText(JsonOutput.toJson(allowed))
    }
}

tasks.matching { it.name == "mergeDebugAssets" }.configureEach {
    dependsOn(prepareDebugConfig)
}

android {
    sourceSets.getByName("debug").assets.srcDir(debugConfigDir)

    namespace = "com.reelmax.reelmax"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.reelmax.reelmax"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

flutter {
    source = "../.."
}
