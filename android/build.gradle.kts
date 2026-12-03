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

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)

    if (name == "desktop_drop" || name == "file_picker") {
        pluginManager.withPlugin("com.android.library") {
            pluginManager.apply("org.jetbrains.kotlin.android")
        }
    }
    if (name == "file_picker" || name == "desktop_drop") {
        val targetJvm = if (name == "file_picker") {
            org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
        } else {
            org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_1_8
        }
        pluginManager.withPlugin("org.jetbrains.kotlin.android") {
            tasks.withType(org.jetbrains.kotlin.gradle.tasks.KotlinJvmCompile::class.java)
                .configureEach {
                    compilerOptions.jvmTarget.set(targetJvm)
                }
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
