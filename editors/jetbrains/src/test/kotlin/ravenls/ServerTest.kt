package ravenls

import com.google.gson.Gson
import com.intellij.ide.trustedProjects.TrustedProjects
import com.intellij.notification.Notification
import com.intellij.notification.Notifications
import com.intellij.openapi.application.WriteAction
import com.intellij.openapi.util.io.NioFiles
import com.intellij.openapi.vfs.newvfs.impl.VfsRootAccess
import com.intellij.openapi.components.service
import com.intellij.openapi.progress.EmptyProgressIndicator
import com.intellij.openapi.progress.ProgressManager
import com.intellij.platform.lsp.api.LspServerState
import com.intellij.testFramework.PsiTestUtil
import java.nio.file.Files
import java.nio.file.Path
import org.eclipse.lsp4j.Command
import org.eclipse.lsp4j.Position
import org.eclipse.lsp4j.TextDocumentIdentifier
import org.eclipse.lsp4j.TextDocumentPositionParams

class ServerTest : ServerTestCase() {
	fun `test the closest settings file decides the root`() {
		write("project/.git/HEAD")
		val main = open(folder.resolve("project/game/player.odin"))
		assertEquals(folder.resolve("project"), rootOf(serverFor(main)))

		write("project/tools/ravenls.json5", "{}")
		val tool = open(write("project/tools/source/tool.odin"))
		assertEquals(folder.resolve("project/tools"), rootOf(serverFor(tool)))
		assertSize(2, servers())
	}

	fun `test the git folder is the root without a settings file`() {
		write("other/.git/HEAD")
		assertEquals(folder.resolve("other"), rootOf(serverFor(open(write("other/a/b/health.odin")))))
	}

	fun `test files of an attached Odin installation use the server of the project`() {
		write("odin/.git/HEAD")
		write("odin/base/runtime/core.odin")
		val library = write("odin/core/health/health.odin")
		PsiTestUtil.addContentRoot(fixture.module, file(folder.resolve("odin")))
		service<OdinSettings>().trace = Trace.VERBOSE
		val server = serverFor(open(folder.resolve("project/main.odin")))
		open(library)
		val output = fixture.project.service<OdinOutput>()
		eventually("the library file at the server") {
			output.text.lines().any { "textDocument/didOpen" in it && "odin/core/health/health.odin" in it }
		}
		assertSame(server, servers().single())
	}

	fun `test a file without a marker belongs to the project folder`() {
		val outside = Files.createTempDirectory(Path.of(System.getenv("TMPDIR") ?: "/tmp"), "ravenls").toRealPath()
		try {
			VfsRootAccess.allowRootAccess(testRootDisposable, outside.toString())
			PsiTestUtil.addContentRoot(fixture.module, file(outside))
			Files.createDirectories(outside.resolve("vendor/foo/.git"))
			val vendored = Files.writeString(outside.resolve("vendor/foo/a.odin"), "package foo\n")
			val loose = Files.writeString(outside.resolve("loose.odin"), "package loose\n")
			assertEquals(outside.resolve("vendor/foo"), rootOf(serverFor(open(vendored))))
			assertEquals(folder.resolve("project"), rootOf(serverFor(open(loose))))
		} finally {
			NioFiles.deleteRecursively(outside)
		}
	}

	fun `test a restart keeps a server for each root`() {
		write("project/tools/ravenls.json5", "{}")
		serverFor(open(write("project/tools/x.odin")))
		serverFor(open(folder.resolve("project/main.odin")))
		val before = servers()
		restartServers(fixture.project)
		var roots = emptySet<Path>()
		eventually("a new server for each root") {
			roots = servers().filter { it !in before && it.state == LspServerState.Running }.map(::rootOf).toSet()
			roots == setOf(folder.resolve("project"), folder.resolve("project/tools"))
		}
	}

	fun `test a restart does not look for the server while the UI thread waits`() {
		val output = fixture.project.service<OdinOutput>()
		service<OdinSettings>().serverPath = "/no/such/ravenls"
		open(folder.resolve("project/main.odin"))
		eventually("the first report") { "/no/such/ravenls" in output.text }
		service<OdinSettings>().serverPath = "/no/such/other"
		WriteAction.run<RuntimeException> {
			restartServers(fixture.project)
			assertFalse(output.text, "/no/such/other" in output.text)
		}
		eventually("the report of the restart") { "/no/such/other" in output.text }
	}

	fun `test an empty setting starts the server that the plugin brings`() {
		service<OdinSettings>().serverPath = ""
		serverFor(open(folder.resolve("project/main.odin")))
		val output = fixture.project.service<OdinOutput>().text
		assertTrue(output, Regex("Starting \\S+/ravenls/server/(darwin|linux)-(arm64|x64)/ravenls in ").containsMatchIn(output))
	}

	fun `test the output keeps a limited amount of text`() {
		val output = fixture.project.service<OdinOutput>()
		repeat(12) { output.print("x".repeat(1_000_000)) }
		output.print("last")
		assertTrue("${output.text.length}", output.text.length <= 4_000_000)
		assertTrue(output.text.endsWith("x\nlast\n"))
	}

	fun `test nothing starts in an untrusted project until it is trusted`() {
		withTrustCheck {
			TrustedProjects.setProjectTrusted(fixture.project, false)
			val main = open(folder.resolve("project/main.odin"))
			giveTime(1000)
			assertEmpty(servers())
			TrustedProjects.setProjectTrusted(fixture.project, true)
			serverFor(main)
		}
	}

	fun `test a report survives the cancellation of the platform`() {
		val problems = fixture.project.service<ServerProblems>()
		val indicator = EmptyProgressIndicator()
		runCatching {
			ProgressManager.getInstance().runProcess({
				indicator.cancel()
				problems.missing("/no/such/ravenls")
			}, indicator)
		}
		problems.missing("/no/such/ravenls")
		assertTrue(fixture.project.service<OdinOutput>().text, "/no/such/ravenls" in fixture.project.service<OdinOutput>().text)
	}

	fun `test a missing program is reported once with a way out`() {
		val messages = mutableListOf<Notification>()
		fixture.project.messageBus.connect(testRootDisposable).subscribe(Notifications.TOPIC, object : Notifications {
			override fun notify(notification: Notification) {
				messages += notification
			}
		})
		service<OdinSettings>().serverPath = "/no/such/ravenls"
		val main = open(folder.resolve("project/main.odin"))
		eventually("a message") { messages.isNotEmpty() }
		open(folder.resolve("project/game/player.odin"))
		giveTime(1000)
		assertSize(1, messages)
		assertTrue(messages[0].content, "/no/such/ravenls" in messages[0].content && "make release" in messages[0].content)
		assertEquals(listOf("Open Settings"), messages[0].actions.map { it.templateText })
		assertEmpty(servers())

		OdinConfigurable().run {
			createComponent()
			reset()
			assertFalse(isModified)
			path.text = CANNED
			assertTrue(isModified)
			apply()
			disposeUIResources()
		}
		serverFor(main)
	}

	fun `test the settings file alone starts the server and hears about mistakes`() {
		service<OdinSettings>().serverPath = REAL
		val settings = write("project/ravenls.json5", "{\"colour\": 1}")
		open(settings)
		eventually("the mistake in the output") { "unknown setting \"colour\"" in fixture.project.service<OdinOutput>().text }
		val server = servers().single()
		assertEquals(folder.resolve("project"), rootOf(server))
		assertFalse(server.descriptor.isSupportedFile(file(settings)))
		assertSame(server, serverFor(open(folder.resolve("project/main.odin"))))
	}

	fun `test a restart replaces the server`() {
		val main = open(folder.resolve("project/main.odin"))
		val before = serverFor(main)
		fixture.performEditorAction("ravenls.restart")
		eventually("another server") {
			servers().any { it !== before && it.state == LspServerState.Running }
		}
		assertSize(1, servers())
	}

	fun `test the output tells what was started`() {
		serverFor(open(folder.resolve("project/main.odin")))
		val output = fixture.project.service<OdinOutput>()
		eventually("the start in the output") { "$CANNED in ${folder.resolve("project")}" in output.text }
		assertTrue(fixture.testAction(com.intellij.openapi.actionSystem.ActionManager.getInstance().getAction("ravenls.output")).isEnabledAndVisible)
	}

	fun `test the rename command goes to the character, not to the column`() {
		val code = "package game\n\nrun :: proc() {\n\tif true {\n\t\t_ = \"\uD835\uDEFC\"; value := 1\n\t}\n}\n"
		val file = open(write("project/indented.odin", code))
		val server = serverFor(file)
		val line = code.lines().indexOfFirst { "value" in it }
		val position = Position(line, code.lines()[line].indexOf("value"))
		val place = TextDocumentPositionParams(TextDocumentIdentifier(server.descriptor.getFileUri(file)), position)
		OdinCommands().executeCommand(server, file, Command("Rename", "ravenls.rename", listOf(Gson().toJsonTree(place))))
		val name = code.indexOf("value").let { it..it + "value".length }
		eventually("the caret at the name", 10) { fixture.editor.caretModel.offset in name }
	}

	private fun withTrustCheck(action: () -> Unit) {
		val key = "idea.trust.headless.disabled"
		val before = System.setProperty(key, "false")
		try {
			action()
		} finally {
			if (before == null) System.clearProperty(key) else System.setProperty(key, before)
		}
	}
}
