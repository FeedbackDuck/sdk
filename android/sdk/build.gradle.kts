plugins {
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.maven.publish)
}

group = "com.eslamx.feedbackduck"
version = "3.3.2"

// Publishing is inert until both the Central credentials and the GPG signing key exist.
// They come from env vars (ORG_GRADLE_PROJECT_*) or ~/.gradle/gradle.properties only.
// The normal build and verify.sh never need them.
val hasCentralCredentials =
    providers.gradleProperty("mavenCentralUsername").isPresent &&
        providers.gradleProperty("mavenCentralPassword").isPresent
val hasSigningKey = providers.gradleProperty("signingInMemoryKey").isPresent
val canPublishToCentral = hasCentralCredentials && hasSigningKey

android {
    namespace = "com.eslamx.feedbackduck"
    compileSdk = 36

    defaultConfig {
        minSdk = 26
        consumerProguardFiles("consumer-rules.pro")
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_21
        targetCompatibility = JavaVersion.VERSION_21
    }

    buildFeatures {
        compose = true
    }

    testOptions {
        unitTests {
            isIncludeAndroidResources = true
        }
    }

    lint {
        abortOnError = true
        warningsAsErrors = true
        disable += setOf("AndroidGradlePluginVersion", "GradleDependency", "NewerVersionAvailable", "OldTargetApi")
    }
}

tasks.withType<Test>().configureEach {
    inputs.file(rootProject.file("../contract/vectors.json"))
}

dependencies {
    implementation(libs.androidx.core)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.foundation)
    implementation(libs.androidx.compose.ui.tooling.preview)

    debugImplementation(libs.androidx.compose.ui.tooling)
    debugImplementation(libs.androidx.compose.ui.test.manifest)

    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(libs.org.json)
    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.test.core.ktx)
    testImplementation(libs.androidx.compose.ui.test.junit4)
}

mavenPublishing {
    if (canPublishToCentral) {
        publishToMavenCentral()
        signAllPublications()
    }
    coordinates("com.eslamx.feedbackduck", "sdk", "3.3.2")
    pom {
        name = "Feedback Duck SDK"
        description = "In-app feedback for iOS and Android. Each report becomes a GitHub issue."
        inceptionYear = "2026"
        url = "https://github.com/FeedbackDuck/sdk"
        licenses {
            license {
                name = "MIT"
                url = "https://opensource.org/licenses/MIT"
                distribution = "repo"
            }
        }
        developers {
            developer {
                id = "eslam"
                name = "Eslam Hamouda"
                url = "https://github.com/FeedbackDuck"
            }
        }
        scm {
            url = "https://github.com/FeedbackDuck/sdk"
            connection = "scm:git:git://github.com/FeedbackDuck/sdk.git"
            developerConnection = "scm:git:ssh://git@github.com/FeedbackDuck/sdk.git"
        }
    }
}
