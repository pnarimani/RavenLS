package ravenls

import com.intellij.ide.trustedProjects.TrustedProjectsListener
import com.intellij.openapi.actionSystem.ActionUpdateThread
import com.intellij.openapi.actionSystem.AnActionEvent
import com.intellij.openapi.project.DumbAwareAction
import com.intellij.openapi.project.Project

class RestartServer : DumbAwareAction() {
	override fun getActionUpdateThread() = ActionUpdateThread.BGT

	override fun update(event: AnActionEvent) {
		event.presentation.isEnabledAndVisible = event.project != null
	}

	override fun actionPerformed(event: AnActionEvent) {
		event.project?.let(::restartServers)
	}

	class WhenTrusted : TrustedProjectsListener {
		override fun onProjectTrusted(project: Project) = restartServers(project)

		override fun onProjectUntrusted(project: Project) = restartServers(project)
	}
}
