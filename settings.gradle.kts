rootProject.name = "compose-foundation"
includeBuild("gradle/compose-web-ui")
enableFeaturePreview("TYPESAFE_PROJECT_ACCESSORS")

pluginManagement {
    resolutionStrategy {
        eachPlugin {
            val version = requested.version
            if (version != null) {
                // These markers are POM-only. Use the implementation declared by each marker.
                when (requested.id.id) {
                    "com.android.application", "com.android.kotlin.multiplatform.library" ->
                        useModule("com.android.tools.build:gradle:$version")
                    "com.codingfeline.buildkonfig" ->
                        useModule("com.codingfeline.buildkonfig:buildkonfig-gradle-plugin:$version")
                    "com.vanniktech.maven.publish" ->
                        useModule("com.vanniktech:gradle-maven-publish-plugin:$version")
                    "io.github.takahirom.roborazzi" ->
                        useModule("io.github.takahirom.roborazzi:roborazzi-gradle-plugin:$version")
                    "io.gitlab.arturbosch.detekt" ->
                        useModule("io.gitlab.arturbosch.detekt:detekt-gradle-plugin:$version")
                    "org.gradle.toolchains.foojay-resolver-convention" ->
                        useModule("org.gradle.toolchains:foojay-resolver:$version")
                    "org.jetbrains.compose" -> useModule("org.jetbrains.compose:compose-gradle-plugin:$version")
                    "org.jetbrains.compose.hot-reload" ->
                        useModule("org.jetbrains.compose.hot-reload:hot-reload-gradle-plugin:$version")
                    "org.jetbrains.kotlin.jvm", "org.jetbrains.kotlin.multiplatform" ->
                        useModule("org.jetbrains.kotlin:kotlin-gradle-plugin:$version")
                    "org.jetbrains.kotlin.plugin.compose" ->
                        useModule("org.jetbrains.kotlin:compose-compiler-gradle-plugin:$version")
                    "org.jetbrains.kotlin.plugin.serialization" ->
                        useModule("org.jetbrains.kotlin:kotlin-serialization:$version")
                    "org.jlleitschuh.gradle.ktlint" -> useModule("org.jlleitschuh.gradle:ktlint-gradle:$version")
                    else -> Unit
                }
            }
        }
    }
    repositories {
        google {
            mavenContent {
                includeGroupAndSubgroups("androidx")
                includeGroupAndSubgroups("com.android")
                includeGroupAndSubgroups("com.google")
            }
        }
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositories {
        google {
            mavenContent {
                includeGroupAndSubgroups("androidx")
                includeGroupAndSubgroups("com.android")
                includeGroupAndSubgroups("com.google")
            }
        }
        mavenCentral()
    }
}

plugins {
    id("org.gradle.toolchains.foojay-resolver-convention") version "1.0.0"
}

include(":app:androidApp")
project(":app:androidApp").projectDir = file("shadcn/androidApp")
include(":app:desktopApp")
include(":app:shared")
include(":app:webApp")
include(":core")
include(":shadcn:core")
project(":shadcn:core").projectDir = file("shadcn/shared")
// Unique Gradle project name (not ":tailwind:core") — two leaf projects both named
// "core" make KMP/Gradle substitute one for the other and create a self-cycle.
include(":tailwind-core")
project(":tailwind-core").projectDir = file("tailwind/core")
