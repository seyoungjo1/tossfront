plugins { id("com.android.application") }

// GSF ID 보기: Play 프로텍트 미인증 기기 등록(google.com/android/uncertified)에 넣을 숫자를 보여 주는 작은 앱.
val ks = System.getenv("TFCAL_KEYSTORE")

android {
    namespace = "kr.tossfront.gsfid"
    compileSdk = 35
    defaultConfig {
        applicationId = "kr.tossfront.gsfid"
        minSdk = 26
        targetSdk = 35
        versionCode = 3
        versionName = "1.0.2"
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
}
