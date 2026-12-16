pluginManagement {
    resolutionStrategy {
        eachPlugin {
            val version = requested.version
            if (requested.id.id == "org.jetbrains.kotlin.plugin.compose" && version != null) {
                // The plugin marker publishes a POM only.
                useModule("org.jetbrains.kotlin:compose-compiler-gradle-plugin:$version")
            }
        }
    }
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "jetpack-sheet-animation"
