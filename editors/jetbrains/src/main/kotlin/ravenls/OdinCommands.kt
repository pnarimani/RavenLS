package ravenls

import com.google.gson.Gson
import com.google.gson.JsonElement
import com.intellij.openapi.actionSystem.ActionManager
import com.intellij.openapi.actionSystem.ActionPlaces
import com.intellij.openapi.actionSystem.IdeActions
import com.intellij.openapi.application.invokeLater
import com.intellij.openapi.fileEditor.FileDocumentManager
import com.intellij.openapi.fileEditor.FileEditorManager
import com.intellij.openapi.fileEditor.OpenFileDescriptor
import com.intellij.openapi.vfs.VirtualFile
import com.intellij.platform.lsp.api.LspServer
import com.intellij.platform.lsp.api.customization.LspCommandsSupport
import com.intellij.platform.lsp.util.getOffsetInDocument
import com.intellij.psi.PsiDocumentManager
import org.eclipse.lsp4j.Command
import org.eclipse.lsp4j.TextDocumentPositionParams

class OdinCommands : LspCommandsSupport() {
	override fun executeCommand(server: LspServer, contextFile: VirtualFile, command: Command) {
		if (command.command != "ravenls.rename") {
			return super.executeCommand(server, contextFile, command)
		}
		val place = Gson().fromJson(command.arguments.single() as JsonElement, TextDocumentPositionParams::class.java)
		val file = server.descriptor.findFileByUri(place.textDocument.uri) ?: return
		val project = server.project
		invokeLater {
			if (project.isDisposed) return@invokeLater
			val document = FileDocumentManager.getInstance().getDocument(file) ?: return@invokeLater
			PsiDocumentManager.getInstance(project).commitDocument(document)
			val offset = getOffsetInDocument(document, place.position) ?: return@invokeLater
			val target = OpenFileDescriptor(project, file, offset)
			val editor = FileEditorManager.getInstance(project).openTextEditor(target, true) ?: return@invokeLater
			val actions = ActionManager.getInstance()
			actions.tryToExecute(actions.getAction(IdeActions.ACTION_RENAME), null, editor.contentComponent, ActionPlaces.UNKNOWN, true)
		}
	}
}
