package odinls

import com.intellij.execution.configurations.GeneralCommandLine
import com.intellij.execution.process.OSProcessHandler
import com.intellij.ide.trustedProjects.TrustedProjects
import com.intellij.notification.Notification
import com.intellij.notification.NotificationAction
import com.intellij.notification.NotificationType
import com.intellij.openapi.components.Service
import com.intellij.openapi.components.service
import com.intellij.openapi.options.ShowSettingsUtil
import com.intellij.openapi.project.Project
import com.intellij.openapi.util.SystemInfo
import com.intellij.openapi.vfs.VirtualFile
import com.intellij.platform.lsp.api.Lsp4jClient
import com.intellij.platform.lsp.api.LspServer
import com.intellij.platform.lsp.api.LspServerDescriptor
import com.intellij.platform.lsp.api.LspServerManager
import com.intellij.platform.lsp.api.LspServerNotificationsHandler
import com.intellij.platform.lsp.api.LspServerSupportProvider
import com.intellij.platform.lsp.api.LspServerSupportProvider.LspServerStarter
import com.intellij.platform.lsp.api.customization.LspCustomization
import com.intellij.platform.lsp.api.customization.LspFormattingSupport
import com.intellij.platform.lsp.api.lsWidget.LspServerWidgetItem
import com.intellij.util.EnvironmentUtil
import java.nio.file.Path

class OdinServerProvider : LspServerSupportProvider {
	override fun fileOpened(project: Project, file: VirtualFile, serverStarter: LspServerStarter) {
		if (!(file.isOdin || file.isOdinSettings) || !TrustedProjects.isProjectTrusted(project)) return
		val setting = service<OdinSettings>().serverPath
		val program = locateServer(setting, surroundings(project))
		if (program == null) {
			project.service<MissingServer>().report(setting)
			return
		}
		val roots = project.service<OdinRoots>()
		if (file.isOdin) roots.enter(file)
		roots.rootOf(file)?.let { serverStarter.ensureServerStarted(OdinServer(project, it, program)) }
	}

	override fun createLspServerWidgetItem(lspServer: LspServer, currentFile: VirtualFile?) =
		LspServerWidgetItem(lspServer, currentFile, OdinFileType.ICON, OdinConfigurable::class.java)

	private fun surroundings(project: Project) = Surroundings(
		project.basePath?.let(Path::of),
		Path.of(System.getProperty("user.home")),
		EnvironmentUtil.getValue("PATH").orEmpty(),
		SystemInfo.isWindows,
	)
}

private class OdinServer(project: Project, private val root: VirtualFile, private val program: Path) :
	LspServerDescriptor(project, "odinls", root) {
	override val lspCustomization = object : LspCustomization() {
		override val commandsCustomizer = OdinCommands()
		override val formattingCustomizer = object : LspFormattingSupport() {
			override fun shouldFormatThisFileExclusivelyByServer(file: VirtualFile, ideCanFormatThisFileItself: Boolean, serverExplicitlyWantsToFormatThisFile: Boolean) = true
		}
	}

	override fun isSupportedFile(file: VirtualFile) = file.isOdin && project.service<OdinRoots>().rootOf(file) == root

	override fun getLanguageId(file: VirtualFile) = "odin"

	override fun createCommandLine() = GeneralCommandLine(program.toString()).withWorkingDirectory(root.toNioPath())

	override fun startServerProcess(): OSProcessHandler {
		val output = project.service<OdinOutput>()
		output.print("Starting $program in ${root.path}")
		return super.startServerProcess().also(output::follow)
	}

	override fun createLsp4jClient(handler: LspServerNotificationsHandler) =
		object : Lsp4jClient(project.service<OdinOutput>().listenTo(handler)) {}
}

fun restartServers(project: Project) {
	project.service<MissingServer>().forget()
	LspServerManager.getInstance(project).stopAndRestartIfNeeded(OdinServerProvider::class.java)
}

@Service(Service.Level.PROJECT)
class MissingServer(private val project: Project) {
	private var reported: String? = null

	@Synchronized
	fun report(setting: String) {
		if (setting == reported) return
		reported = setting
		val text = "The Odin language server was not found at \"$setting\". Build it with \"make release\" and choose bin/odinls in the settings."
		project.service<OdinOutput>().print(text)
		Notification("odinls", text, NotificationType.ERROR)
			.addAction(NotificationAction.createSimple("Open Settings") {
				ShowSettingsUtil.getInstance().showSettingsDialog(project, OdinConfigurable::class.java)
			})
			.notify(project)
	}

	@Synchronized
	fun forget() {
		reported = null
	}
}
