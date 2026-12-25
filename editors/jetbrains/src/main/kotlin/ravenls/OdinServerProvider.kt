package ravenls

import com.intellij.execution.ExecutionException
import com.intellij.execution.configurations.GeneralCommandLine
import com.intellij.execution.process.OSProcessHandler
import com.intellij.execution.process.ProcessEvent
import com.intellij.execution.process.ProcessListener
import com.intellij.ide.trustedProjects.TrustedProjects
import com.intellij.openapi.application.PathManager
import com.intellij.openapi.application.ModalityState
import com.intellij.openapi.application.ReadAction
import com.intellij.openapi.components.Service
import com.intellij.openapi.components.service
import com.intellij.openapi.fileEditor.FileEditorManager
import com.intellij.openapi.project.Project
import com.intellij.openapi.roots.ProjectFileIndex
import com.intellij.openapi.util.SystemInfo
import com.intellij.openapi.vfs.VirtualFile
import com.intellij.platform.lsp.api.Lsp4jClient
import com.intellij.platform.lsp.api.LspServer
import com.intellij.platform.lsp.api.LspServerDescriptor
import com.intellij.platform.lsp.api.LspServerListener
import com.intellij.platform.lsp.api.LspServerManager
import com.intellij.platform.lsp.api.LspServerNotificationsHandler
import com.intellij.platform.lsp.api.LspServerSupportProvider
import com.intellij.platform.lsp.api.LspServerSupportProvider.LspServerStarter
import com.intellij.platform.lsp.api.customization.LspCustomization
import com.intellij.platform.lsp.api.customization.LspFormattingSupport
import com.intellij.platform.lsp.api.lsWidget.LspServerWidgetItem
import com.intellij.util.EnvironmentUtil
import com.intellij.util.system.CpuArch
import com.intellij.util.concurrency.AppExecutorUtil
import com.intellij.util.execution.ParametersListUtil
import org.eclipse.lsp4j.InitializeResult
import java.nio.file.Path
import java.util.concurrent.Callable
import java.util.concurrent.atomic.AtomicBoolean

class OdinServerProvider : LspServerSupportProvider {
	override fun fileOpened(project: Project, file: VirtualFile, serverStarter: LspServerStarter) {
		if (!(file.isOdin || file.isOdinSettings) || !TrustedProjects.isProjectTrusted(project)) return
		val setting = service<OdinSettings>().serverPath
		val program = locateServer(setting, surroundings(project))
		if (program == null) {
			project.service<ServerProblems>().missing(setting)
			return
		}
		rootOf(project, file)?.let { serverStarter.ensureServerStarted(OdinServer(project, it, program)) }
	}

	override fun createLspServerWidgetItem(lspServer: LspServer, currentFile: VirtualFile?) =
		LspServerWidgetItem(lspServer, currentFile, OdinFileType.ICON, OdinConfigurable::class.java)

	private fun surroundings(project: Project) = Surroundings(
		project.basePath?.let(Path::of),
		Path.of(System.getProperty("user.home")),
		EnvironmentUtil.getValue("PATH").orEmpty(),
		SystemInfo.isWindows,
		bundledServer(),
	)

	private fun bundledServer(): Path? {
		val system = when {
			SystemInfo.isMac -> "darwin"
			SystemInfo.isLinux -> "linux"
			else -> return null
		}
		val processor = if (CpuArch.isArm64()) "arm64" else "x64"
		val library = PathManager.getJarPathForClass(OdinServerProvider::class.java) ?: return null
		return Path.of(library).parent?.parent?.resolve("server/$system-$processor/ravenls")
	}
}

private class OdinServer(project: Project, private val root: VirtualFile, private val program: Path) :
	LspServerDescriptor(project, "RavenLS", root) {
	@Volatile
	private var isInitialized = false
	private val isEndReported = AtomicBoolean()

	override val lspCustomization = object : LspCustomization() {
		override val commandsCustomizer = OdinCommands()
		override val semanticTokensCustomizer = OdinColours()
		override val formattingCustomizer = object : LspFormattingSupport() {
			override fun shouldFormatThisFileExclusivelyByServer(file: VirtualFile, ideCanFormatThisFileItself: Boolean, serverExplicitlyWantsToFormatThisFile: Boolean) = true
		}
	}

	override val lspServerListener = object : LspServerListener {
		override fun serverInitialized(params: InitializeResult) {
			isInitialized = true
			project.service<ServerProblems>().checkVersion(program, params.serverInfo?.version)
		}

		override fun serverStopped(shutdownNormally: Boolean) {
			if (!shutdownNormally) reportEnd()
		}
	}

	override fun isSupportedFile(file: VirtualFile) = file.isOdin && rootOf(project, file) == root

	override fun getLanguageId(file: VirtualFile) = "odin"

	override fun createCommandLine() = GeneralCommandLine(program.toString())
		.withParameters(ParametersListUtil.parse(service<OdinSettings>().serverArguments))
		.withCharset(Charsets.UTF_8)
		.withWorkingDirectory(root.toNioPath())

	override fun startServerProcess(): OSProcessHandler {
		val output = project.service<OdinOutput>()
		output.print("Starting $program in ${root.path}")
		val trace = service<OdinSettings>().trace
		val process = try {
			if (trace == Trace.OFF) super.startServerProcess() else TracedProcess(createCommandLine(), trace, output::print)
		} catch (problem: ExecutionException) {
			project.service<ServerProblems>().notStarted(program, problem.message)
			throw problem
		}
		process.addProcessListener(reportEndDuringStart())
		return process.also(output::follow)
	}

	private fun reportEndDuringStart() = object : ProcessListener {
		override fun processTerminated(event: ProcessEvent) {
			if (!isInitialized) reportEnd()
		}
	}

	private fun reportEnd() {
		if (isEndReported.compareAndSet(false, true)) project.service<ServerProblems>().stopped(program)
	}

	override fun createLsp4jClient(handler: LspServerNotificationsHandler) =
		object : Lsp4jClient(project.service<OdinOutput>().listenTo(handler)) {}
}

fun restartServers(project: Project) {
	project.service<ServerProblems>().forget()
	val manager = LspServerManager.getInstance(project)
	manager.stopServers(OdinServerProvider::class.java)
	ReadAction.nonBlocking(Callable { serversForOpenFiles(project) })
		.expireWhen { project.isDisposed }
		.coalesceBy(OdinServerProvider::class.java, project)
		.finishOnUiThread(ModalityState.any()) { found -> found.forEach { manager.ensureServerStarted(OdinServerProvider::class.java, it) } }
		.submit(AppExecutorUtil.getAppExecutorService())
}

private fun serversForOpenFiles(project: Project): List<LspServerDescriptor> {
	val found = mutableListOf<LspServerDescriptor>()
	val collect = object : LspServerStarter {
		override fun ensureServerStarted(descriptor: LspServerDescriptor) {
			found += descriptor
		}
	}
	val provider = OdinServerProvider()
	val index = ProjectFileIndex.getInstance(project)
	FileEditorManager.getInstance(project).openFiles.filter(index::isInContent).forEach { provider.fileOpened(project, it, collect) }
	return found
}
