package odinls

import com.intellij.ide.trustedProjects.TrustedProjects
import com.intellij.notification.Notification
import com.intellij.notification.Notifications
import com.intellij.openapi.components.service
import com.intellij.platform.lsp.api.LspServerState

class ServerTest : ServerTestCase() {
	fun `test the closest settings file decides the root`() {
		write("project/.git/HEAD")
		val main = open(folder.resolve("project/game/player.odin"))
		assertEquals(folder.resolve("project"), rootOf(serverFor(main)))

		write("project/tools/odinls.json", "{}")
		val tool = open(write("project/tools/source/tool.odin"))
		assertEquals(folder.resolve("project/tools"), rootOf(serverFor(tool)))
		assertSize(2, servers())
	}

	fun `test the git folder is the root without a settings file`() {
		write("other/.git/HEAD")
		assertEquals(folder.resolve("other"), rootOf(serverFor(open(write("other/a/b/health.odin")))))
	}

	fun `test library files use the server of the file before`() {
		write("odin/.git/HEAD")
		write("odin/base/runtime/core.odin")
		val library = write("odin/core/health/health.odin")
		val loose = write("loose/health.odin")
		write("collection/.git/HEAD")
		val collection = write("collection/health.odin")
		write("other/.git/HEAD")
		val main = open(folder.resolve("project/main.odin"))
		val first = serverFor(main)
		assertSame(first, serverFor(open(library)))
		assertSame(first, serverFor(open(loose)))
		assertSame(first, serverFor(open(collection)))
		assertSize(1, servers())

		val second = serverFor(open(write("other/health.odin")))
		assertNotSame(first, second)
		assertSame(second, serverFor(open(write("odin/core/health/second.odin"))))
		open(folder.resolve("project/main.odin"))
		assertSame(first, serverFor(open(write("odin/core/health/third.odin"))))
		assertSize(2, servers())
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

	fun `test a missing program is reported once with a way out`() {
		val messages = mutableListOf<Notification>()
		fixture.project.messageBus.connect(testRootDisposable).subscribe(Notifications.TOPIC, object : Notifications {
			override fun notify(notification: Notification) {
				messages += notification
			}
		})
		service<OdinSettings>().serverPath = "/no/such/odinls"
		val main = open(folder.resolve("project/main.odin"))
		eventually("a message") { messages.isNotEmpty() }
		open(folder.resolve("project/game/player.odin"))
		giveTime(1000)
		assertSize(1, messages)
		assertTrue(messages[0].content, "/no/such/odinls" in messages[0].content && "make release" in messages[0].content)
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
		val settings = write("project/odinls.json", "{\"colour\": 1}")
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
		fixture.performEditorAction("odinls.restart")
		eventually("another server") {
			servers().any { it !== before && it.state == LspServerState.Running }
		}
		assertSize(1, servers())
	}

	fun `test the output tells what was started`() {
		serverFor(open(folder.resolve("project/main.odin")))
		val output = fixture.project.service<OdinOutput>()
		eventually("the start in the output") { "$CANNED in ${folder.resolve("project")}" in output.text }
		assertTrue(fixture.testAction(com.intellij.openapi.actionSystem.ActionManager.getInstance().getAction("odinls.output")).isEnabledAndVisible)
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
