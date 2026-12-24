allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

// universal_ble 3.x zakłada wbudowany Kotlin z AGP 9 i nie dołącza wtyczki Kotlina.
// Przy AGP 8 dokładamy ją takim wtyczkom (są źródła Kotlina, a skrypt nie stosuje KGP).
subprojects {
    pluginManager.withPlugin("com.android.library") {
        val script = if (buildFile.exists()) buildFile.readText() else ""
        val hasKgp = script.contains("kotlin-android") || script.contains("org.jetbrains.kotlin.android")
        if (!hasKgp && file("src/main/kotlin").exists()) {
            apply(plugin = "org.jetbrains.kotlin.android")
        }
    }
}

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
