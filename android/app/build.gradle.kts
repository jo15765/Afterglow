import java.net.URI
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest

import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")

    id("dev.flutter.flutter-gradle-plugin")
}

val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
val hasReleaseKeystore = keystorePropertiesFile.exists()
if (hasReleaseKeystore) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

val vesperAlpha = (project.findProperty("vesperAlpha") as String?) == "true"

android {
    namespace = "com.nox.nox_iptv"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    buildFeatures {
        resValues = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {

        applicationId = if (vesperAlpha) "app.afterglow.tv.alpha" else "app.afterglow.tv"
        manifestPlaceholders += mapOf(
            "appLabel" to (if (vesperAlpha) "Afterglow TV Alpha" else "Afterglow TV"),
            "appIcon" to (if (vesperAlpha) "@mipmap/vespertv_alpha_launcher" else "@mipmap/vespertv_launcher"),
            "appBanner" to (if (vesperAlpha) "@drawable/vespertv_alpha_banner" else "@drawable/vespertv_banner"),

            "linkScheme" to (if (vesperAlpha) "afterglowtv-alpha" else "afterglowtv"),

            "pairHost" to (if (vesperAlpha) "alpha.pair.afterglow.invalid" else "pair.afterglow.invalid"),
        )

        resValue("string", "vesper_search_authority", "$applicationId.search")
        resValue("string", "vesper_search_label", if (vesperAlpha) "Afterglow TV Alpha" else "Afterglow TV")

        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion

        versionCode = flutter.versionCode
        versionName = flutter.versionName

        ndk {
            abiFilters += listOf("armeabi-v7a", "arm64-v8a")
        }
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
            }
        }
    }

    sourceSets {
        getByName("main") {
            jniLibs.srcDir(layout.buildDirectory.dir("generated/usenet/jniLibs").get().asFile)

            jniLibs.srcDir(layout.buildDirectory.dir("generated/wireguard/jniLibs").get().asFile)
            assets.srcDir(rootProject.file("wireguard/assets"))
            assets.srcDir(rootProject.file("usenet/assets"))
        }
    }
    packaging {
        jniLibs {
            useLegacyPackaging = true
            excludes += listOf("lib/x86/**", "lib/x86_64/**")
        }
    }

    buildTypes {
        debug {

            applicationIdSuffix = ".debug"
        }
        release {

            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("androidx.work:work-runtime:2.10.5")

    implementation("androidx.tvprovider:tvprovider:1.1.0")

    implementation("com.hierynomus:smbj:0.14.0")

    implementation("androidx.media3:media3-exoplayer:1.9.2")
    implementation("androidx.media3:media3-exoplayer-hls:1.9.2")
    implementation("androidx.media3:media3-session:1.9.2")
    testImplementation("junit:junit:4.13.2")

    testImplementation("org.json:json:20240303")
}

flutter {
    source = "../.."
}

fun usenetSha256(file: File): String {
    val digest = MessageDigest.getInstance("SHA-256")
    file.inputStream().use { input ->
        val buffer = ByteArray(65536)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            digest.update(buffer, 0, count)
        }
    }
    return digest.digest().joinToString("") { "%02x".format(it) }
}

val usenetRoot = rootProject.file("usenet")
val usenetGenerated = layout.buildDirectory.dir("generated/usenet/jniLibs")
val fetchUsenetEngine = tasks.register("fetchUsenetEngine") {
    val manifestFile = File(usenetRoot, "manifest.json")
    inputs.file(manifestFile)
    outputs.dir(usenetGenerated)
    doLast {
        val manifest = groovy.json.JsonSlurper().parse(manifestFile) as Map<*, *>
        val sums = manifest["binarySha256"] as Map<*, *>
        val baseUrl = manifest["downloadBaseUrl"] as String
        check(baseUrl.matches(Regex("https://github\\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/releases/download/[A-Za-z0-9_.-]+"))) {
            "Invalid usenet engine release URL"
        }
        for (abi in listOf("arm64-v8a", "armeabi-v7a")) {
            val expected = sums[abi] as String
            check(expected.matches(Regex("[0-9a-f]{64}"))) { "Invalid usenet engine checksum for $abi" }
            val prebuilt = File(usenetRoot, "prebuilt/$abi/libnuvio_usenet.so")
            if (!prebuilt.exists() || usenetSha256(prebuilt) != expected) {
                check(!gradle.startParameter.isOffline) { "Usenet engine for $abi is missing: build once online" }
                prebuilt.parentFile.mkdirs()
                val part = File(prebuilt.parentFile, "libnuvio_usenet.so.part")
                logger.lifecycle("Downloading the usenet engine for $abi")
                val connection = URI("$baseUrl/libnuvio_usenet-$abi.so").toURL().openConnection()
                connection.connectTimeout = 30000
                connection.readTimeout = 120000
                connection.getInputStream().use { input -> part.outputStream().use { input.copyTo(it) } }
                check(usenetSha256(part) == expected) {
                    part.delete()
                    "Usenet engine download for $abi failed its SHA-256 check"
                }
                Files.move(part.toPath(), prebuilt.toPath(),
                    StandardCopyOption.REPLACE_EXISTING)
            }
            val out = usenetGenerated.get().file("$abi/libnuvio_usenet.so").asFile
            out.parentFile.mkdirs()
            prebuilt.copyTo(out, overwrite = true)
        }
    }
}
tasks.named("preBuild") { dependsOn(fetchUsenetEngine) }

fun wireguardGo(): String? {
    val exe = if (System.getProperty("os.name").lowercase().contains("windows")) "go.exe" else "go"
    val local = Properties().also { props ->
        val f = rootProject.file("local.properties")
        if (f.exists()) FileInputStream(f).use { props.load(it) }
    }
    val roots = listOfNotNull(local.getProperty("go.dir"), System.getenv("GOROOT"), "C:/src/go")
    for (root in roots) {
        val go = File(root, "bin/$exe")
        if (go.canExecute()) return go.absolutePath
    }
    for (dir in (System.getenv("PATH") ?: "").split(File.pathSeparator)) {
        val go = File(dir, exe)
        if (go.canExecute()) return go.absolutePath
    }
    return null
}

val wireguardRoot = rootProject.file("wireguard")
val wireguardGenerated = layout.buildDirectory.dir("generated/wireguard/jniLibs")
val wireguardAbis = ((project.findProperty("wireguardAbis") as String?) ?: "arm64-v8a,armeabi-v7a")
    .split(",").map { it.trim() }.filter { it.isNotEmpty() }
val wireguardNdk = File(android.sdkDirectory, "ndk/${android.ndkVersion}")
val buildWireGuardEngine = tasks.register("buildWireGuardEngine") {
    inputs.files(fileTree(wireguardRoot) {
        include("*.go", "go.mod", "go.sum")
        exclude("*_test.go")
    })
    inputs.property("abis", wireguardAbis.joinToString(","))
    outputs.dir(wireguardGenerated)
    doLast {
        val go = wireguardGo()
        if (go == null) {
            logger.warn("WireGuard engine not built: no Go toolchain (local.properties go.dir)")
            return@doLast
        }
        val windows = System.getProperty("os.name").lowercase().contains("windows")
        val host = when {
            windows -> "windows-x86_64"
            System.getProperty("os.name").lowercase().contains("mac") -> "darwin-x86_64"
            else -> "linux-x86_64"
        }
        val clang = File(wireguardNdk, "toolchains/llvm/prebuilt/$host/bin")
        val suffix = if (windows) ".cmd" else ""

        val targets = mapOf(
            "arm64-v8a" to Pair("arm64", null),
            "armeabi-v7a" to Pair("arm", "armv7a-linux-androideabi21-clang$suffix"),
            "x86_64" to Pair("amd64", "x86_64-linux-android21-clang$suffix"),
        )
        for (abi in wireguardAbis) {
            val (arch, cc) = targets[abi] ?: error("Unknown WireGuard ABI $abi")
            val out = wireguardGenerated.get().file("$abi/libvesper_wg.so").asFile
            out.parentFile.mkdirs()
            val builder = ProcessBuilder(go, "build", "-trimpath", "-buildvcs=false",
                "-ldflags=-s -w -buildid=", "-o", out.absolutePath, ".")
                .directory(wireguardRoot)
                .redirectErrorStream(true)
            val env = builder.environment()
            env["GOOS"] = "android"
            env["GOARCH"] = arch
            env["GOARM"] = "7"
            env["GOFLAGS"] = "-mod=readonly"
            if (cc != null) {
                env["CGO_ENABLED"] = "1"
                env["CC"] = File(clang, cc).absolutePath
            } else {
                env["CGO_ENABLED"] = "0"
            }
            logger.lifecycle("Building the WireGuard engine for $abi")
            val process = builder.start()
            val output = process.inputStream.bufferedReader().readText()
            check(process.waitFor() == 0) { "WireGuard engine build for $abi failed: $output" }
        }
    }
}
tasks.named("preBuild") { dependsOn(buildWireGuardEngine) }
