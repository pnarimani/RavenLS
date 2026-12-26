import org.gradle.api.tasks.testing.logging.TestExceptionFormat
import org.gradle.api.tasks.testing.logging.TestLogEvent
import org.jetbrains.intellij.platform.gradle.IntelliJPlatformType
import org.jetbrains.intellij.platform.gradle.TestFrameworkType
import org.jetbrains.intellij.platform.gradle.tasks.VerifyPluginTask
import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.dsl.KotlinVersion
import org.jetbrains.kotlin.gradle.tasks.KotlinCompile

plugins {
	id("org.jetbrains.kotlin.jvm") version "2.4.21"
	id("org.jetbrains.intellij.platform") version "2.20.1"
}

version = Regex("\"version\": \"([^\"]+)\"").find(file("../vscode/package.json").readText())!!.groupValues[1]
layout.buildDirectory = file("../../bin/jetbrains/build")

val idea = providers.gradleProperty("idea")
fun ides(property: String) = providers.gradleProperty(property).orNull.orEmpty().split(":").filter { it.isNotEmpty() }

repositories {
	mavenCentral()
	intellijPlatform {
		defaultRepositories()
	}
}

dependencies {
	intellijPlatform {
		local(idea)
		bundledPlugin("com.intellij.modules.json")
		bundledPlugin("org.jetbrains.plugins.textmate")
		testFramework(TestFrameworkType.Platform)
		testBundledModule("intellij.platform.vcs.impl")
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

intellijPlatformTesting {
	testIde {
		ides("testIdes").forEachIndexed { index, ide ->
			register("testOther$index") {
				if ('/' in ide) {
					localPath = file(ide)
				} else {
					type = IntelliJPlatformType.IntellijIdea
					version = ide
				}
				testFramework(TestFrameworkType.Platform)
				plugins {
					bundledPlugin("com.intellij.modules.json")
					bundledPlugin("org.jetbrains.plugins.textmate")
				}
				task {
					filter.excludeTestsMatching("*.test a program that ends at once is reported")
					val tests = sourceSets.test.get().output
					testClassesDirs = tests.classesDirs
					classpath += tests
				}
			}
		}
	}
}

intellijPlatform {
	sandboxContainer = layout.projectDirectory.dir("../../bin/jetbrains/sandbox")
	instrumentCode = false
	buildSearchableOptions = false
	pluginConfiguration {
		ideaVersion {
			sinceBuild = "261"
			untilBuild = "263.*"
		}
	}
	signing {
		certificateChain = providers.environmentVariable("CERTIFICATE_CHAIN")
		privateKey = providers.environmentVariable("PRIVATE_KEY")
		password = providers.environmentVariable("PRIVATE_KEY_PASSWORD")
	}
	publishing {
		token = providers.environmentVariable("PUBLISH_TOKEN")
	}
	pluginVerification {
		ides {
			local(idea)
			ides("verifyIdes").forEach { local(it) }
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
		from("../../bin/servers") {
			into(pluginName.map { "$it/server" })
		}
	}
	processResources {
		from("../vscode/schemas") {
			into("schemas")
		}
		from("../../LICENSE") {
			into("META-INF")
		}
	}
	val temporary = layout.buildDirectory.dir("temporary").get().asFile
	val home = layout.buildDirectory.dir("home").get().asFile
	withType<VerifyPluginTask> {
		systemProperty("plugin.verifier.home.dir", layout.buildDirectory.dir("verifier").get().asFile.path)
		systemProperty("user.home", home.path)
	}
	withType<Test> {
		val repository = file("../..")
		doFirst {
			temporary.mkdirs()
			home.mkdirs()
		}
		environment("HOME", home.path)
		environment("CFFIXED_USER_HOME", home.path)
		systemProperty("java.io.tmpdir", temporary.path)
		systemProperty("user.home", home.path)
		systemProperty("java.util.prefs.PreferencesFactory", "ravenls.MemoryPreferences")
		systemProperty("jetbrainsd.discovery.enabled", "false")
		systemProperty("jetbrainsd.launch.on.start", "false")
		systemProperty("jetbrainsd.uri.handling.enabled", "false")
		systemProperty("java.awt.headless", "true")
		systemProperty("ravenls.editors", "$repository/editors")
		systemProperty("ravenls.canned", "$repository/bin/canned-server")
		systemProperty("ravenls.real", "$repository/bin/ravenls")
		outputs.upToDateWhen { false }
		testLogging {
			events(TestLogEvent.FAILED)
			exceptionFormat = TestExceptionFormat.SHORT
		}
		val results = Regex("^(ok|pending|too old|FAILED) .*\\n")
		addTestOutputListener { _, output -> results.find(output.message)?.let { print(it.value) } }
		doFirst { println("$name") }
		afterSuite(KotlinClosure2({ suite: TestDescriptor, result: TestResult ->
			if (suite.parent == null) println("${result.successfulTestCount} of ${result.testCount} tests passed")
		}))
	}
	named("verifyPluginSignature") {
		dependsOn("signPlugin")
	}
	register("testAll") {
		dependsOn(withType<Test>())
	}
}
