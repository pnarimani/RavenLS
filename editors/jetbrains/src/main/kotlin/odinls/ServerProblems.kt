package odinls

import com.intellij.notification.Notification
import com.intellij.notification.NotificationAction
import com.intellij.notification.NotificationType
import com.intellij.openapi.Disposable
import com.intellij.openapi.components.Service
import com.intellij.openapi.components.service
import com.intellij.openapi.options.ShowSettingsUtil
import com.intellij.openapi.project.Project
import com.intellij.platform.lsp.api.LspServer
import com.intellij.platform.lsp.api.LspServerManager
import com.intellij.platform.lsp.api.LspServerManagerListener
import com.intellij.platform.lsp.api.LspServerState
import java.nio.file.Path

private const val OLDEST_VERSION = "0.1.0"

@Service(Service.Level.PROJECT)
class ServerProblems(private val project: Project) : Disposable {
	private val reported = mutableSetOf<String>()

	init {
		val listener = object : LspServerManagerListener {
			override fun serverStateChanged(lspServer: LspServer) {
				val descriptor = lspServer.descriptor as? OdinServer ?: return
				if (lspServer.state == LspServerState.ShutdownUnexpectedly) stopped(descriptor.program)
			}
		}
		LspServerManager.getInstance(project).addLspServerManagerListener(listener, this, false)
	}

	@Synchronized
	fun missing(setting: String) = reportOnce(
		"The Odin language server was not found at \"$setting\". Build it with \"make release\" and choose bin/odinls in the settings.",
		openSettings(),
	)

	@Synchronized
	fun checkVersion(program: Path, version: String?) {
		if (version != null && !isOlder(version, OLDEST_VERSION)) return
		val found = version?.let { "is version $it" } ?: "does not tell its version"
		reportOnce(
			"The Odin language server at \"$program\" $found, and this plugin needs $OLDEST_VERSION or newer. Build a new one with \"make release\" and restart the server.",
			restart(),
			openSettings(),
		)
	}

	private fun stopped(program: Path) = report(
		"The Odin language server at \"$program\" stopped unexpectedly. The output shows why. Restart it, or build it again with \"make release\".",
		restart(),
		showOutput(),
		openSettings(),
	)

	@Synchronized
	fun forget() = reported.clear()

	override fun dispose() {}

	private fun reportOnce(text: String, vararg actions: NotificationAction) {
		if (reported.add(text)) report(text, *actions)
	}

	private fun report(text: String, vararg actions: NotificationAction) {
		project.service<OdinOutput>().print(text)
		val notification = Notification("odinls", text, NotificationType.ERROR)
		actions.forEach(notification::addAction)
		notification.notify(project)
	}

	private fun openSettings() = NotificationAction.createSimple("Open Settings") {
		ShowSettingsUtil.getInstance().showSettingsDialog(project, OdinConfigurable::class.java)
	}

	private fun restart() = NotificationAction.createSimpleExpiring("Restart Server") { restartServers(project) }

	private fun showOutput() = NotificationAction.createSimple("Show Output") { showOdinOutput(project) }
}

fun isOlder(version: String, than: String): Boolean {
	fun numbers(text: String) = text.substringBefore('-').split('.').map { it.toIntOrNull() ?: 0 }
	val first = numbers(version)
	val second = numbers(than)
	return (0 until maxOf(first.size, second.size))
		.map { first.getOrElse(it) { 0 }.compareTo(second.getOrElse(it) { 0 }) }
		.firstOrNull { it != 0 }
		?.let { it < 0 } == true
}
