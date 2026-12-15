pluginManagement {
    resolutionStrategy {
        eachPlugin {
            val version = requested.version
            if (version != null) {
                // These markers are POM-only. Use the implementation declared by each marker.
                when (requested.id.id) {
                    "com.android.application" -> useModule("com.android.tools.build:gradle:$version")
                    "org.jetbrains.kotlin.plugin.compose" ->
                        useModule("org.jetbrains.kotlin:compose-compiler-gradle-plugin:$version")
                    else -> Unit
                }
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
