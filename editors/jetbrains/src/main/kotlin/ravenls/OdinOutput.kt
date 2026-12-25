package ravenls

import com.intellij.execution.filters.TextConsoleBuilderFactory
import com.intellij.execution.process.ProcessEvent
import com.intellij.execution.process.ProcessHandler
import com.intellij.execution.process.ProcessListener
import com.intellij.execution.process.ProcessOutputType
import com.intellij.execution.ui.ConsoleViewContentType
import com.intellij.openapi.Disposable
import com.intellij.openapi.actionSystem.AnActionEvent
import com.intellij.openapi.actionSystem.ActionUpdateThread
import com.intellij.openapi.components.Service
import com.intellij.openapi.components.service
import com.intellij.openapi.project.DumbAwareAction
import com.intellij.openapi.project.Project
import com.intellij.openapi.util.Disposer
import com.intellij.openapi.util.Key
import com.intellij.openapi.wm.ToolWindow
import com.intellij.openapi.wm.ToolWindowFactory
import com.intellij.openapi.wm.ToolWindowManager
import com.intellij.platform.lsp.api.LspServerNotificationsHandler
import org.eclipse.lsp4j.MessageParams
import java.lang.reflect.InvocationTargetException
import java.lang.reflect.Proxy

@Service(Service.Level.PROJECT)
class OdinOutput(private val project: Project) : Disposable {
	private val lines = ArrayDeque<String>()
	private var length = 0
	private var listener: ((String) -> Unit)? = null

	val text: String
		@Synchronized get() = lines.joinToString("")

	@Synchronized
	fun print(line: String) {
		val whole = line.trimEnd('\r', '\n').take(MOST_CHARACTERS - 1) + "\n"
		lines += whole
		length += whole.length
		while (length > MOST_CHARACTERS) length -= lines.removeFirst().length
		listener?.invoke(whole)
	}

	fun follow(process: ProcessHandler) {
		process.addProcessListener(object : ProcessListener {
			override fun onTextAvailable(event: ProcessEvent, outputType: Key<*>) {
				if (ProcessOutputType.isStderr(outputType)) print(event.text)
			}

			override fun processTerminated(event: ProcessEvent) = print("The server ended with code ${event.exitCode}")
		}, this)
	}

	fun listenTo(handler: LspServerNotificationsHandler): LspServerNotificationsHandler {
		val type = LspServerNotificationsHandler::class.java
		return Proxy.newProxyInstance(type.classLoader, arrayOf(type)) { _, method, arguments ->
			(arguments?.singleOrNull() as? MessageParams)?.let { if (method.name in MESSAGES) print(it.message) }
			try {
				method.invoke(handler, *arguments.orEmpty())
			} catch (problem: InvocationTargetException) {
				throw problem.targetException
			}
		} as LspServerNotificationsHandler
	}

	@Synchronized
	private fun showIn(window: ToolWindow) {
		val console = TextConsoleBuilderFactory.getInstance().createBuilder(project).console
		Disposer.register(this, console)
		window.contentManager.addContent(window.contentManager.factory.createContent(console.component, null, false))
		console.print(text, ConsoleViewContentType.NORMAL_OUTPUT)
		listener = { console.print(it, ConsoleViewContentType.NORMAL_OUTPUT) }
	}

	@Synchronized
	override fun dispose() {
		listener = null
	}

	class Window : ToolWindowFactory {
		override fun createToolWindowContent(project: Project, toolWindow: ToolWindow) =
			project.service<OdinOutput>().showIn(toolWindow)

		override suspend fun isApplicableAsync(project: Project) = true

		override fun init(toolWindow: ToolWindow) = toolWindow.setAvailable(false)
	}

	class Show : DumbAwareAction() {
		override fun getActionUpdateThread() = ActionUpdateThread.BGT

		override fun update(event: AnActionEvent) {
			event.presentation.isEnabledAndVisible = event.project != null
		}

		override fun actionPerformed(event: AnActionEvent) {
			showOdinOutput(event.project ?: return)
		}
	}

	private companion object {
		const val MOST_CHARACTERS = 4_000_000
		val MESSAGES = setOf("showMessage", "logMessage")
	}
}

fun showOdinOutput(project: Project) {
	val window = ToolWindowManager.getInstance(project).getToolWindow("RavenLS") ?: return
	window.isAvailable = true
	window.activate(null)
}
