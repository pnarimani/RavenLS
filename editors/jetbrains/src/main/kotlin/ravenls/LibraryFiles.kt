package ravenls

import com.intellij.markdown.utils.doc.DocMarkdownToHtmlConverter
import com.intellij.model.Pointer
import com.intellij.model.Symbol
import com.intellij.model.psi.ImplicitReferenceProvider
import com.intellij.model.psi.PsiSymbolReference
import com.intellij.navigation.NavigatableSymbol
import com.intellij.openapi.actionSystem.ActionManager
import com.intellij.openapi.actionSystem.AnAction
import com.intellij.openapi.actionSystem.AnActionEvent
import com.intellij.openapi.actionSystem.CommonDataKeys
import com.intellij.openapi.actionSystem.IdeActions
import com.intellij.openapi.actionSystem.ex.AnActionListener
import com.intellij.openapi.application.ApplicationManager
import com.intellij.openapi.application.readAction
import com.intellij.openapi.components.Service
import com.intellij.openapi.components.service
import com.intellij.openapi.editor.Document
import com.intellij.openapi.fileEditor.FileDocumentManager
import com.intellij.openapi.fileEditor.FileEditorManagerEvent
import com.intellij.openapi.fileEditor.FileEditorManagerListener
import com.intellij.openapi.project.Project
import com.intellij.openapi.roots.ProjectFileIndex
import com.intellij.openapi.util.TextRange
import com.intellij.openapi.util.text.StringUtil
import com.intellij.openapi.vfs.VirtualFile
import com.intellij.platform.backend.documentation.DocumentationResult
import com.intellij.platform.backend.documentation.DocumentationSymbol
import com.intellij.platform.backend.documentation.DocumentationTarget
import com.intellij.platform.backend.documentation.DocumentationTargetProvider
import com.intellij.platform.backend.navigation.NavigationRequest
import com.intellij.platform.backend.navigation.NavigationTarget
import com.intellij.platform.backend.presentation.TargetPresentation
import com.intellij.platform.lsp.api.LspServer
import com.intellij.platform.lsp.api.LspServerManager
import com.intellij.platform.lsp.api.LspServerState
import com.intellij.psi.PsiElement
import com.intellij.psi.PsiFile
import kotlinx.coroutines.future.await
import kotlinx.coroutines.withTimeoutOrNull
import org.eclipse.lsp4j.DefinitionParams
import org.eclipse.lsp4j.HoverParams
import org.eclipse.lsp4j.Position
import org.eclipse.lsp4j.Range
import java.util.concurrent.ConcurrentHashMap

private const val TIMEOUT = 5000

fun isLibraryFile(project: Project, file: VirtualFile) =
	file.isOdin && file.isInLocalFileSystem && !ProjectFileIndex.getInstance(project).isInContent(file)

@Service(Service.Level.PROJECT)
class LibraryOrigins(private val project: Project) {
	private val roots = ConcurrentHashMap<VirtualFile, VirtualFile>()

	@Volatile
	var askedIn: VirtualFile? = null

	fun selected(file: VirtualFile, from: VirtualFile) {
		val isAskedFor = from == askedIn
		askedIn = null
		if (!isLibraryFile(project, file) || !from.isOdin || !from.isInLocalFileSystem) return
		val root = (if (isLibraryFile(project, from)) roots[from] else rootOf(project, from)) ?: return
		if (isAskedFor) roots[file] = root else roots.putIfAbsent(file, root)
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
		event.manager.project.service<LibraryOrigins>().selected(file, from)
	}
}

class LibraryAsked : AnActionListener {
	private val declarations = setOf(IdeActions.ACTION_GOTO_DECLARATION, IdeActions.ACTION_GOTO_TYPE_DECLARATION)

	override fun beforeActionPerformed(action: AnAction, event: AnActionEvent) {
		val project = event.project ?: return
		val editor = event.getData(CommonDataKeys.EDITOR)?.takeIf { ActionManager.getInstance().getId(action) in declarations }
		project.service<LibraryOrigins>().askedIn = editor?.let { FileDocumentManager.getInstance().getFile(it.document) }
	}
}

private fun position(document: Document, offset: Int): Position {
	val line = document.getLineNumber(offset)
	return Position(line, offset - document.getLineStartOffset(line))
}

private fun wordAt(text: CharSequence, offset: Int): TextRange? {
	fun isPart(at: Int) = text[at].isLetterOrDigit() || text[at] == '_'
	var start = offset
	var end = offset
	while (start > 0 && isPart(start - 1)) start--
	while (end < text.length && isPart(end)) end++
	return if (start < end) TextRange(start, end) else null
}

class LibraryDeclaration : ImplicitReferenceProvider {
	override fun getImplicitReference(element: PsiElement, offsetInElement: Int): PsiSymbolReference? {
		if (ApplicationManager.getApplication().isDispatchThread || element.firstChild != null) return null
		val project = element.project
		val file = element.containingFile.virtualFile ?: return null
		if (!isLibraryFile(project, file)) return null
		val document = FileDocumentManager.getInstance().getDocument(file) ?: return null
		val start = element.textRange.startOffset
		val offset = start + offsetInElement
		val word = wordAt(document.charsSequence, offset) ?: return null
		val server = project.service<LibraryOrigins>().serverFor(file) ?: return null
		val parameters = DefinitionParams(server.getDocumentIdentifier(file), position(document, offset))
		val answer = server.sendRequestSync(TIMEOUT) { it.textDocumentService.definition(parameters) } ?: return null
		val places = if (answer.isLeft) answer.left.map { it.uri to it.range } else answer.right.map { it.targetUri to it.targetSelectionRange }
		val elsewhere = places.mapNotNull { (uri, range) -> place(project, server, uri, range) }
			.filterNot { it.file == file && word.containsOffset(it.offset) }
		if (elsewhere.isEmpty()) return null
		return LibraryReference(element, word.shiftLeft(start), elsewhere)
	}

	private fun place(project: Project, server: LspServer, uri: String, range: Range): LibraryPlace? {
		val file = server.descriptor.findFileByUri(uri) ?: return null
		val document = FileDocumentManager.getInstance().getDocument(file) ?: return null
		val line = range.start.line
		if (line >= document.lineCount) return null
		val start = document.getLineStartOffset(line)
		val declaration = document.getText(TextRange(start, document.getLineEndOffset(line))).trim()
		return LibraryPlace(project, file, (start + range.start.character).coerceAtMost(document.textLength), declaration)
	}
}

private class LibraryReference(
	private val element: PsiElement,
	private val range: TextRange,
	private val places: List<LibraryPlace>,
) : PsiSymbolReference {
	override fun getElement() = element

	override fun getRangeInElement() = range

	override fun resolveReference(): Collection<Symbol> = places
}

private data class LibraryPlace(val project: Project, val file: VirtualFile, val offset: Int, val declaration: String) :
	NavigatableSymbol, DocumentationSymbol, DocumentationTarget {
	override fun createPointer() = Pointer { takeIf { file.isValid } }

	override fun getNavigationTargets(project: Project) = listOf(LibraryTarget(this))

	override fun getDocumentationTarget() = this

	override fun computePresentation() = TargetPresentation.builder(declaration).locationText(file.name).presentation()

	override fun computeDocumentationHint() =
		"<code>${StringUtil.escapeXmlEntities(declaration)}</code><br/>${StringUtil.escapeXmlEntities(file.name)}"
}

private data class LibraryTarget(val place: LibraryPlace) : NavigationTarget {
	override fun createPointer() = Pointer { takeIf { place.file.isValid } }

	override fun computePresentation() = place.computePresentation()

	override fun navigationRequest() = NavigationRequest.sourceNavigationRequest(place.project, place.file, place.offset)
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
