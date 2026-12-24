package odinls

import com.intellij.codeInsight.navigation.actions.GotoDeclarationHandler
import com.intellij.markdown.utils.doc.DocMarkdownToHtmlConverter
import com.intellij.model.Pointer
import com.intellij.openapi.application.ApplicationManager
import com.intellij.openapi.application.readAction
import com.intellij.openapi.components.Service
import com.intellij.openapi.components.service
import com.intellij.openapi.editor.Document
import com.intellij.openapi.editor.Editor
import com.intellij.openapi.fileEditor.FileDocumentManager
import com.intellij.openapi.fileEditor.FileEditorManager
import com.intellij.openapi.fileEditor.FileEditorManagerEvent
import com.intellij.openapi.fileEditor.FileEditorManagerListener
import com.intellij.openapi.fileEditor.OpenFileDescriptor
import com.intellij.openapi.progress.util.ProgressIndicatorUtils
import com.intellij.openapi.project.Project
import com.intellij.openapi.roots.ProjectFileIndex
import com.intellij.openapi.vfs.VirtualFile
import com.intellij.platform.backend.documentation.DocumentationResult
import com.intellij.platform.backend.documentation.DocumentationTarget
import com.intellij.platform.backend.documentation.DocumentationTargetProvider
import com.intellij.platform.backend.presentation.TargetPresentation
import com.intellij.platform.lsp.api.LspServer
import com.intellij.platform.lsp.api.LspServerManager
import com.intellij.platform.lsp.api.LspServerState
import com.intellij.psi.PsiElement
import com.intellij.psi.PsiFile
import com.intellij.psi.PsiManager
import com.intellij.psi.impl.FakePsiElement
import com.intellij.util.concurrency.AppExecutorUtil
import kotlinx.coroutines.future.await
import kotlinx.coroutines.withTimeoutOrNull
import org.eclipse.lsp4j.DefinitionParams
import org.eclipse.lsp4j.HoverParams
import org.eclipse.lsp4j.Position
import org.eclipse.lsp4j.Range
import java.util.concurrent.Callable
import java.util.concurrent.ConcurrentHashMap

private const val TIMEOUT = 5000

fun isLibraryFile(project: Project, file: VirtualFile) = file.isOdin && !ProjectFileIndex.getInstance(project).isInContent(file)

@Service(Service.Level.PROJECT)
class LibraryOrigins(private val project: Project) {
	private val roots = ConcurrentHashMap<VirtualFile, VirtualFile>()

	fun cameFrom(file: VirtualFile, from: VirtualFile) {
		if (!isLibraryFile(project, file) || !from.isOdin) return
		val root = (if (isLibraryFile(project, from)) roots[from] else rootOf(project, from)) ?: return
		roots[file] = root
	}

	fun serverFor(file: VirtualFile): LspServer? {
		val running = LspServerManager.getInstance(project).getServersForProvider(OdinServerProvider::class.java)
			.filter { it.state == LspServerState.Running }
		val root = roots[file] ?: return running.firstOrNull()
		return running.find { it.descriptor.roots.single() == root }
	}
}

class LibrarySelected : FileEditorManagerListener {
	override fun selectionChanged(event: FileEditorManagerEvent) {
		val from = event.oldFile ?: return
		val file = event.newFile ?: return
		event.manager.project.service<LibraryOrigins>().cameFrom(file, from)
	}
}

private fun position(document: Document, offset: Int): Position {
	val line = document.getLineNumber(offset)
	return Position(line, offset - document.getLineStartOffset(line))
}

class LibraryDeclaration : GotoDeclarationHandler {
	override fun getGotoDeclarationTargets(sourceElement: PsiElement?, offset: Int, editor: Editor): Array<PsiElement>? {
		val project = editor.project ?: return null
		val file = FileDocumentManager.getInstance().getFile(editor.document) ?: return null
		if (ApplicationManager.getApplication().isDispatchThread || !isLibraryFile(project, file)) return null
		val server = project.service<LibraryOrigins>().serverFor(file) ?: return null
		val parameters = DefinitionParams(server.getDocumentIdentifier(file), position(editor.document, offset))
		val asked = AppExecutorUtil.getAppExecutorService().submit(Callable {
			server.sendRequestSync(TIMEOUT) { it.textDocumentService.definition(parameters) }
		})
		val answer = try {
			ProgressIndicatorUtils.awaitWithCheckCanceled(asked)
		} finally {
			asked.cancel(true)
		} ?: return null
		val places = if (answer.isLeft) answer.left.map { it.uri to it.range } else answer.right.map { it.targetUri to it.targetSelectionRange }
		return places.mapNotNull { (uri, range) -> target(project, server, uri, range) }.toTypedArray()
	}

	private fun target(project: Project, server: LspServer, uri: String, range: Range): PsiElement? {
		val file = server.descriptor.findFileByUri(uri) ?: return null
		val psi = PsiManager.getInstance(project).findFile(file) ?: return null
		val document = FileDocumentManager.getInstance().getDocument(file) ?: return null
		if (range.start.line >= document.lineCount) return null
		val offset = (document.getLineStartOffset(range.start.line) + range.start.character).coerceAtMost(document.textLength)
		return LibraryTarget(psi, offset)
	}
}

private class LibraryTarget(private val file: PsiFile, private val offset: Int) : FakePsiElement() {
	override fun getParent() = file

	override fun getTextOffset() = offset

	override fun getName() = file.name

	override fun canNavigate() = true

	override fun navigate(requestFocus: Boolean) {
		val place = OpenFileDescriptor(project, file.virtualFile, offset)
		FileEditorManager.getInstance(project).openTextEditor(place, requestFocus)
	}

	override fun equals(other: Any?) = other is LibraryTarget && other.file == file && other.offset == offset

	override fun hashCode() = 31 * file.hashCode() + offset
}

class LibraryDocumentation : DocumentationTargetProvider {
	override fun documentationTargets(file: PsiFile, offset: Int): List<DocumentationTarget> {
		val virtual = file.virtualFile ?: return emptyList()
		if (!isLibraryFile(file.project, virtual)) return emptyList()
		return listOf(LibraryHover(file.project, virtual, offset))
	}
}

private class LibraryHover(private val project: Project, private val file: VirtualFile, private val offset: Int) : DocumentationTarget {
	override fun createPointer() = Pointer { this }

	override fun computePresentation() = TargetPresentation.builder(file.name).presentation()

	override fun computeDocumentation() = DocumentationResult.asyncDocumentation {
		val server = project.service<LibraryOrigins>().serverFor(file) ?: return@asyncDocumentation null
		val parameters = readAction {
			val document = FileDocumentManager.getInstance().getDocument(file)
			document?.takeIf { offset <= it.textLength }?.let { HoverParams(server.getDocumentIdentifier(file), position(it, offset)) }
		} ?: return@asyncDocumentation null
		val hover = withTimeoutOrNull(TIMEOUT.toLong()) {
			server.sendRequest { it.textDocumentService.hover(parameters) }
		}
		val markdown = hover?.contents?.takeIf { it.isRight }?.right?.value?.takeIf(String::isNotEmpty) ?: return@asyncDocumentation null
		DocumentationResult.documentation(readAction { DocMarkdownToHtmlConverter.convert(project, markdown) })
	}
}
