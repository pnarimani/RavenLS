import org.jetbrains.intellij.platform.gradle.TestFrameworkType
import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.dsl.KotlinVersion
import org.jetbrains.kotlin.gradle.tasks.KotlinCompile

plugins {
	id("org.jetbrains.kotlin.jvm") version "2.4.21"
	id("org.jetbrains.intellij.platform") version "2.20.1"
}

version = "0.1.0"
layout.buildDirectory = file("../../bin/jetbrains/build")

val idea = providers.gradleProperty("idea")
val otherIdes = providers.gradleProperty("otherIdes").map { it.split(":") }.orElse(emptyList())

repositories {
	mavenCentral()
	intellijPlatform {
		defaultRepositories()
	}
}

dependencies {
	intellijPlatform {
		local(idea)
		bundledPlugin("org.jetbrains.plugins.textmate")
		testFramework(TestFrameworkType.Platform)
	}
	testImplementation("junit:junit:4.13.2")
}

kotlin {
	jvmToolchain(25)
	compilerOptions {
		languageVersion = KotlinVersion.KOTLIN_2_3
		apiVersion = KotlinVersion.KOTLIN_2_3
		allWarningsAsErrors = true
	}
}

java {
	sourceCompatibility = JavaVersion.VERSION_21
	targetCompatibility = JavaVersion.VERSION_21
}

intellijPlatform {
	instrumentCode = false
	buildSearchableOptions = false
	pluginConfiguration {
		ideaVersion {
			sinceBuild = "261"
			untilBuild = provider { null }
		}
	}
	pluginVerification {
		ides {
			local(idea)
			otherIdes.get().forEach { local(it) }
		}
	}
}

tasks {
	withType<KotlinCompile> {
		compilerOptions.jvmTarget = JvmTarget.JVM_21
	}
	withType<org.jetbrains.intellij.platform.gradle.tasks.PrepareSandboxTask> {
		from("../vscode") {
			include("package.json", "language-configuration.json", "syntaxes/**")
			into(pluginName.map { "$it/textmate" })
		}
	}
	test {
		val repository = file("../..")
		val temporary = layout.buildDirectory.dir("temporary").get().asFile
		doFirst { temporary.mkdirs() }
		systemProperty("java.io.tmpdir", temporary.path)
		systemProperty("java.awt.headless", "true")
		systemProperty("odinls.editors", "$repository/editors")
		systemProperty("odinls.canned", "$repository/bin/canned-server")
		systemProperty("odinls.real", "$repository/bin/odinls")
	}
}
