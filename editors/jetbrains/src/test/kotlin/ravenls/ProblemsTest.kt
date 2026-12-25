package ravenls

import com.intellij.notification.Notification
import com.intellij.notification.Notifications
import com.intellij.openapi.components.service
import com.intellij.platform.lsp.api.LspServerManager
import com.intellij.platform.lsp.api.LspServerState
import java.nio.file.Files
import java.nio.file.Path

class ProblemsTest : ServerTestCase() {
	private val messages = mutableListOf<Notification>()

	override fun setUp() {
		super.setUp()
		fixture.project.messageBus.connect(testRootDisposable).subscribe(Notifications.TOPIC, object : Notifications {
			override fun notify(notification: Notification) {
				messages += notification
			}
		})
	}

	private val started get() = folder.resolve("started")

	override fun tearDown() {
		if (Files.exists(started)) {
			LspServerManager.getInstance(fixture.project).stopServers(OdinServerProvider::class.java)
			ProcessHandle.of(Files.readString(started).trim().toLong()).ifPresent { it.destroyForcibly() }
			eventually("the IDE to give up on the script", 150) {
				Thread.getAllStackTraces().keys.none { "server.sh" in it.name || "OdinServer@" in it.name }
			}
		}
		super.tearDown()
	}

	fun `test a server that is too old is reported`() {
		val answer = """{"jsonrpc":"2.0","id":"1","result":{"capabilities":{},"serverInfo":{"name":"ravenls","version":"0.0.9"}}}"""
		service<OdinSettings>().serverPath = script(
			"head -c 1 >/dev/null",
			"printf 'Content-Length: ${answer.length}\\r\\n\\r\\n%s' '$answer'",
			"exec cat >/dev/null",
		)
		open(folder.resolve("project/main.odin"))
		val message = firstMessage()
		assertTrue(message.content, "is version 0.0.9" in message.content && "0.1.0 or newer" in message.content)
		assertEquals(listOf("Restart Server", "Open Settings"), message.actions.map { it.templateText })
	}

	fun `test a server that crashes is reported and can be restarted`() {
		service<OdinSettings>().serverPath = script("exec '$CANNED'")
		val main = open(folder.resolve("project/main.odin"))
		serverFor(main)
		giveTime(1000)
		assertEmpty(messages)
		val process = ProcessHandle.of(Files.readString(started).trim().toLong()).get()
		process.destroyForcibly()
		val message = firstMessage()
		assertTrue(message.content, "stopped unexpectedly" in message.content && "make release" in message.content)
		assertEquals(listOf("Restart Server", "Show Output", "Open Settings"), message.actions.map { it.templateText })
		assertTrue(output(), "The server ended with code" in output())
		restartServers(fixture.project)
		serverFor(main)
	}

	fun `test a program that ends at once is reported`() {
		service<OdinSettings>().serverPath = script("echo 'no such library' >&2", "exit 3")
		open(folder.resolve("project/main.odin"))
		val message = firstMessage()
		assertTrue(message.content, "stopped unexpectedly" in message.content)
		eventually("the reason in the output") { "no such library" in output() && "ended with code 3" in output() }
		giveTime(1000)
		assertSize(1, messages)
	}

	fun `test a program that cannot be launched is reported`() {
		val path = folder.resolve("server.sh")
		Files.writeString(path, "#!/no/such/shell\n")
		assertTrue(path.toFile().setExecutable(true))
		service<OdinSettings>().serverPath = path.toString()
		open(folder.resolve("project/main.odin"))
		val message = firstMessage()
		assertTrue(message.content, "could not be started" in message.content && "$path" in message.content)
		assertEquals(listOf("Show Output", "Open Settings"), message.actions.map { it.templateText })
		giveTime(1000)
		assertSize(1, messages)
	}

	fun `test a server that is stopped or restarted is not reported`() {
		val main = open(folder.resolve("project/main.odin"))
		serverFor(main)
		restartServers(fixture.project)
		eventually("the new server") { servers().any { it.state == LspServerState.Running } }
		giveTime(1000)
		assertEmpty(messages)
	}

	fun `test the arguments reach the server`() {
		service<OdinSettings>().serverPath = script("echo \"got <$1> <$2>\" >&2", "exec '$CANNED'")
		service<OdinSettings>().serverArguments = "--one \"two words\""
		serverFor(open(folder.resolve("project/main.odin")))
		eventually("the arguments") { "got <--one> <two words>" in output() }
	}

	fun `test the trace names the messages`() {
		service<OdinSettings>().trace = Trace.MESSAGES
		serverFor(open(folder.resolve("project/main.odin")))
		runCatching { eventually("the traffic") {
			listOf("-> initialize \"1\"", "<- response \"1\"", "-> initialized", "-> textDocument/didOpen").all { it in output() }
		} }.onFailure { fail(output()) }
		assertFalse(output(), "jsonrpc" in output())
	}

	fun `test the verbose trace shows whole messages`() {
		service<OdinSettings>().trace = Trace.VERBOSE
		val path = write("project/notes.odin", "package main\n\n// héllo wörld 𝔘\n")
		serverFor(open(path))
		eventually("the text in the output") { "héllo wörld 𝔘" in output() && "\"method\":\"textDocument/didOpen\"" in output() }
		runCatching { eventually("the answer in the output") { "<- {" in output() } }.onFailure { fail(output().take(3000)) }
	}

	fun `test the settings page keeps arguments and trace`() {
		OdinConfigurable().run {
			createComponent()
			reset()
			arguments.text = "--one"
			assertTrue(isModified)
			trace.item = Trace.VERBOSE
			apply()
			assertFalse(isModified)
			disposeUIResources()
		}
		assertEquals("--one", service<OdinSettings>().serverArguments)
		assertEquals(Trace.VERBOSE, service<OdinSettings>().trace)
	}

	private fun output() = fixture.project.service<OdinOutput>().text

	private fun firstMessage(): Notification {
		eventually("a message; the output says ${output()}") { messages.isNotEmpty() }
		return messages.first()
	}

	private fun script(vararg lines: String): String {
		val path: Path = folder.resolve("server.sh")
		Files.writeString(path, (listOf("#!/bin/sh", "echo $$ >'$started'") + lines).joinToString("\n", postfix = "\n"))
		assertTrue(path.toFile().setExecutable(true))
		return path.toString()
	}
}
