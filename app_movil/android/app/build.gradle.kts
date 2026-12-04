import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Firma de release. Si existe android/key.properties se firma con ese almacen;
// si no, se sigue con la clave de depuracion para que `flutter build apk
// --release` funcione hoy. Cambiar la firma obliga a desinstalar la app del
// telefono (Android no actualiza sobre otra firma y se pierden PIN y ajustes),
// por eso el cambio solo ocurre cuando alguien crea key.properties.
val propiedadesFirma = Properties()
val ficheroFirma = rootProject.file("key.properties")
val hayFirmaPropia = ficheroFirma.exists()
if (hayFirmaPropia) {
    ficheroFirma.inputStream().use { propiedadesFirma.load(it) }
}

android {
    namespace = "mx.uteq.aula_remota"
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
        applicationId = "mx.uteq.aula_remota"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hayFirmaPropia) {
            create("release") {
                // storeFile se resuelve desde android/app; usa ruta absoluta si el .jks esta fuera.
                storeFile = file(propiedadesFirma.getProperty("storeFile"))
                storePassword = propiedadesFirma.getProperty("storePassword")
                keyAlias = propiedadesFirma.getProperty("keyAlias")
                keyPassword = propiedadesFirma.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hayFirmaPropia) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}
