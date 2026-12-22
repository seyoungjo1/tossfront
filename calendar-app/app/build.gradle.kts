plugins { id("com.android.application") }

// 버전: -PappVersion=1.2.3 → versionCode = 1_002_003 (올라가야 덮어쓰기 설치가 된다)
val appVersion: String = (findProperty("appVersion") as String?)?.removePrefix("v") ?: "1.0.0"
val vp = Regex("""^(\d+)\.(\d+)\.(\d+)""").find(appVersion)?.groupValues ?: error("appVersion 은 1.2.3 형식")
val vcode = vp[1].toInt() * 1_000_000 + vp[2].toInt() * 1_000 + vp[3].toInt()

// 서명: 환경 변수로 받는다 (키는 저장소에 넣지 않는다 — 공개 저장소). 없으면 디버그 키.
val ks = System.getenv("TFCAL_KEYSTORE")

android {
    namespace = "kr.tossfront.calendar"
    compileSdk = 35
    defaultConfig {
        applicationId = "kr.tossfront.calendar"
        minSdk = 26
        targetSdk = 35
        versionCode = vcode
        versionName = appVersion
    }
    signingConfigs {
        if (!ks.isNullOrBlank() && file(ks).exists()) {
            create("release") {
                storeFile = file(ks)
                storePassword = System.getenv("TFCAL_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("TFCAL_KEY_ALIAS") ?: "tfcal"
                keyPassword = System.getenv("TFCAL_KEY_PASSWORD") ?: System.getenv("TFCAL_KEYSTORE_PASSWORD")
            }
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = false
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    // 화면 파일은 저장소의 calendar/ 폴더를 그대로 앱에 넣는다 (한 곳만 고치면 웹·앱 둘 다 바뀐다)
    sourceSets["main"].assets.srcDir(layout.buildDirectory.dir("webassets"))
}

val copyWeb by tasks.registering(Copy::class) {
    from(rootProject.file("../calendar")) {
        exclude("uploader/**", "docs/**", "admin/**", "download/**", "keys/**", "README.md", "sw.js")
    }
    into(layout.buildDirectory.dir("webassets/calendar"))
}
tasks.named("preBuild") { dependsOn(copyWeb) }
