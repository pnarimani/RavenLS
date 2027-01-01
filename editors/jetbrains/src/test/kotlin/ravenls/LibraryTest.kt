package ravenls

import com.intellij.codeInsight.navigation.CtrlMouseData
import com.intellij.codeInsight.navigation.actions.GotoDeclarationOrUsageHandler2
import com.intellij.diff.DiffContentFactory
import com.intellij.diff.contents.DocumentContent
import com.intellij.openapi.actionSystem.IdeActions
import com.intellij.openapi.application.ReadAction
import com.intellij.openapi.application.WriteAction
import com.intellij.openapi.application.runReadActionBlocking
import com.intellij.openapi.components.service
import com.intellij.openapi.editor.Editor
import com.intellij.openapi.editor.EditorFactory
import com.intellij.openapi.fileEditor.FileDocumentManager
import com.intellij.openapi.fileEditor.FileEditorManager
import com.intellij.openapi.progress.EmptyProgressIndicator
import com.intellij.openapi.progress.ProgressManager
import com.intellij.openapi.roots.ProjectFileIndex
import com.intellij.openapi.util.Computable
import com.intellij.openapi.util.TextRange
import com.intellij.openapi.vcs.LocalFilePath
import com.intellij.openapi.vcs.vfs.VcsVirtualFile
import com.intellij.openapi.vfs.VirtualFile
import com.intellij.openapi.vfs.newvfs.impl.VfsRootAccess
import com.intellij.platform.backend.documentation.impl.computeDocumentationBlocking
import com.intellij.platform.lsp.api.LspServerManager
import com.intellij.platform.lsp.api.LspServerState
import com.intellij.platform.backend.documentation.DocumentationTargetProvider
import com.intellij.psi.PsiDocumentManager
import com.intellij.util.concurrency.AppExecutorUtil
import java.nio.file.Files
import java.nio.file.Path
import java.util.concurrent.Callable

class LibraryTest : ServerTestCase() {
	override fun setUp() {
		super.setUp()
		VfsRootAccess.allowRootAccess(testRootDisposable, EDITORS.parent.toString())
		service<OdinSettings>().serverPath = REAL
		write("project/ravenls.json5", """{"collections": {"shared": "../libraries/shared", "engine": "../libraries/one"}}""")
		write("other/ravenls.json5", """{"collections": {"shared": "../libraries/shared", "engine": "../libraries/two"}}""")
		write("libraries/shared/tools/tools.odin", "package tools\n\nimport \"engine:core\"\n\nrun :: proc() {\n\tcore.start()\n}\n")
		write("libraries/one/core/core.odin", "package core\n\n// Starts the first engine.\nstart :: proc() {}\n")
		write("libraries/two/core/core.odin", "package core\n\n// Starts the second engine.\nstart :: proc() {}\n")
		for (name in listOf("project", "other")) {
			write("$name/app/app.odin", "package app\n\nimport \"shared:tools\"\n\nmain :: proc() {\n\ttools.run()\n}\n")
		}
	}

	fun `test go to definition reaches a library file and goes on from there`() {
		openProject("project")
		goTo("run", "libraries/shared/tools/tools.odin", "run :: proc() {")
		assertFalse(isInContent(current()))
		goTo("start", "libraries/one/core/core.odin", "start :: proc() {}")
		assertFalse(isInContent(current()))
	}

	fun `test a library file is answered by the server of the project it was opened from`() {
		openProject("other")
		openProject("project")
		goTo("run", "libraries/shared/tools/tools.odin", "run :: proc() {")
		goTo("start", "libraries/one/core/core.odin", "start :: proc() {}")
		openProject("other")
		goTo("run", "libraries/shared/tools/tools.odin", "run :: proc() {")
		goTo("start", "libraries/two/core/core.odin", "start :: proc() {}")
		openProject("project")
		goTo("run", "libraries/shared/tools/tools.odin", "run :: proc() {")
		goTo("start", "libraries/one/core/core.odin", "start :: proc() {}")
	}

	fun `test hovering in a library file shows what the server knows`() {
		openProject("project")
		goTo("run", "libraries/shared/tools/tools.odin", "run :: proc() {")
		moveTo("start")
		var shown = ""
		eventually("the documentation, found $shown") {
			shown = documentation()
			"Starts the first engine." in shown && "start" in shown
		}
	}

	fun `test the libraries of Odin are followed`() {
		VfsRootAccess.allowRootAccess(testRootDisposable, odinRoot().toString())
		write("project/app/app.odin", "package app\n\nimport \"core:fmt\"\n\nmain :: proc() {\n\tfmt.println(1)\n}\n")
		openProject("project")
		goTo("println", "core/fmt/fmt_os.odin", "println ")
		moveTo("stdout")
		goDown()
		eventually("a file of core:os, at ${current().path}") { "/core/os/" in current().path && "stdout" in currentLine() }
		assertFalse(isInContent(current()))
	}

	fun `test looking at a tab of another project keeps the server of a library file`() {
		openProject("other")
		openProject("project")
		goTo("run", "libraries/shared/tools/tools.odin", "run :: proc() {")
		open(folder.resolve("other/app/app.odin"))
		open(folder.resolve("libraries/shared/tools/tools.odin"))
		goTo("start", "libraries/one/core/core.odin", "start :: proc() {}")
	}

	fun `test only the word under the mouse is underlined, with its declaration as the hint`() {
		openProject("project")
		goTo("run", "libraries/shared/tools/tools.odin", "run :: proc() {")
		val editor = editor()
		val at = editor.document.text.indexOf("start")
		val data = checkNotNull(underlined(editor, at + 2))
		assertEquals(listOf(TextRange(at, at + "start".length)), data.ranges)
		assertTrue(data.isNavigatable)
		val hint = checkNotNull(data.hintText)
		assertTrue(hint, "start :: proc() {}" in hint && "core.odin" in hint)
		assertNull(underlined(editor, editor.document.text.indexOf("\n\n") + 1))
	}

	fun `test go to definition on a definition leaves it out`() {
		openProject("project")
		goTo("run", "libraries/shared/tools/tools.odin", "run :: proc() {")
		moveTo("run")
		val offset = editor().caretModel.offset
		assertNull(underlined(editor(), offset))
		goDown()
		giveTime(1000)
		assertEquals(offset, editor().caretModel.offset)
		assertTrue(current().path.endsWith("libraries/shared/tools/tools.odin"))
	}

	fun `test the old text of a diff and of the history of a file gets no answer`() {
		openProject("project")
		goTo("run", "libraries/shared/tools/tools.odin", "run :: proc() {")
		val library = current()
		val app = file(folder.resolve("project/app/app.odin"))
		val before = "package old\n\nmain :: proc() {\n\tstart()\n\trun()\n}\n\nstart :: proc() {}\n"
		for (file in listOf(library, app)) {
			val path = LocalFilePath(file.path, false)
			val diff = DiffContentFactory.getInstance().createFromBytes(fixture.project, before.toByteArray(), path) as DocumentContent
			val revision = VcsVirtualFile(path, null)
			WriteAction.run<RuntimeException> { revision.setContent(before.toByteArray()) }
			val history = checkNotNull(FileDocumentManager.getInstance().getDocument(revision))
			for (document in listOf(diff.document, history)) {
				val editor = EditorFactory.getInstance().createEditor(document, fixture.project)
				try {
					for (name in listOf("start()", "run()")) {
						val at = document.text.indexOf(name) + 1
						assertNull("$name in the old ${file.name}", underlined(editor, at))
						assertEquals("$name in the old ${file.name}", "", documentation(editor, at))
					}
				} finally {
					EditorFactory.getInstance().releaseEditor(editor)
				}
			}
		}
	}

	fun `test nothing is asked about a library file while no server runs`() {
		openProject("project")
		goTo("run", "libraries/shared/tools/tools.odin", "run :: proc() {")
		moveTo("start")
		LspServerManager.getInstance(fixture.project).stopServers(OdinServerProvider::class.java)
		eventually("no server") { servers().none { it.state == LspServerState.Running } }
		val began = System.nanoTime()
		goDown()
		assertTrue("it took too long", System.nanoTime() - began < 3_000_000_000L)
		assertTrue(current().path.endsWith("libraries/shared/tools/tools.odin"))
		assertEquals("", documentation())
	}

	fun `test a server that does not answer blocks neither typing nor the UI thread`() {
		openProject("project")
		goTo("run", "libraries/shared/tools/tools.odin", "run :: proc() {")
		moveTo("start")
		val editor = editor()
		val offset = editor.caretModel.offset
		val element = checkNotNull(psi(editor).findElementAt(offset))
		whileSuspended {
			val onUiThread = System.nanoTime()
			assertNull(LibraryDeclaration().getImplicitReference(element, offset - element.textRange.startOffset))
			assertTrue("the UI thread waited", System.nanoTime() - onUiThread < 500_000_000L)

			var asked = 0
			val request = ReadAction.nonBlocking(Callable {
				asked++
				LibraryDeclaration().getImplicitReference(element, offset - element.textRange.startOffset)
			}).submit(AppExecutorUtil.getAppExecutorService())
			eventually("the request") { asked > 0 }
			giveTime(300)
			val typing = System.nanoTime()
			writeNothing()
			assertTrue("typing waited", System.nanoTime() - typing < 1_000_000_000L)
			eventually("the request to give up", 30) { request.isDone }
			assertNull(request.blockingGet(1000))
		}
	}

	fun `test a request that is given up is cancelled at the server`() {
		service<OdinSettings>().trace = Trace.VERBOSE
		openProject("project")
		goTo("run", "libraries/shared/tools/tools.odin", "run :: proc() {")
		moveTo("start")
		val editor = editor()
		val offset = editor.caretModel.offset
		val file = psi(editor)
		val output = fixture.project.service<OdinOutput>()
		assertFalse("cancelRequest" in output.text)
		whileSuspended {
			val indicator = EmptyProgressIndicator()
			val request = AppExecutorUtil.getAppExecutorService().submit(Callable {
				runCatching {
					ProgressManager.getInstance().runProcess(Computable {
						runReadActionBlocking { GotoDeclarationOrUsageHandler2.getCtrlMouseData(editor, file, offset) }
					}, indicator)
				}
			})
			giveTime(500)
			indicator.cancel()
			eventually("the request to give up", 30) { request.isDone }
			eventually("the server to be told", 10) { "cancelRequest" in output.text }
		}
	}

	private fun whileSuspended(work: () -> Unit) {
		val processes = ProcessHandle.current().descendants().filter { it.info().command().orElse("") == REAL }.toList()
		assertFalse(processes.isEmpty())
		processes.forEach { signal("STOP", it.pid()) }
		try {
			work()
		} finally {
			processes.forEach { signal("CONT", it.pid()) }
		}
	}

	private fun writeNothing() = WriteAction.run<RuntimeException> {}

	private fun signal(name: String, process: Long) {
		assertEquals(0, ProcessBuilder("/bin/kill", "-$name", process.toString()).start().waitFor())
	}

	private fun openProject(name: String) {
		val file = open(folder.resolve("$name/app/app.odin"))
		var selected = System.nanoTime()
		eventually("a running server for $file") {
			if (System.nanoTime() - selected > 3_000_000_000L) {
				open(write("$name/notes.txt", ""))
				fixture.openFileInEditor(file)
				selected = System.nanoTime()
			}
			servers().any { it.state == LspServerState.Running && it.descriptor.isSupportedFile(file) }
		}
	}

	private fun editor(): Editor = checkNotNull(FileEditorManager.getInstance(fixture.project).selectedTextEditor)

	private fun current() = checkNotNull(FileDocumentManager.getInstance().getFile(editor().document))

	private fun currentLine() = editor().document.text.lines()[editor().caretModel.logicalPosition.line]

	private fun isInContent(file: VirtualFile) = runReadActionBlocking { ProjectFileIndex.getInstance(fixture.project).isInContent(file) }

	private fun moveTo(name: String) {
		val text = editor().document.text
		val lineStart = text.lastIndexOf('\n', (editor().caretModel.offset - 1).coerceAtLeast(0)) + 1
		val at = text.indexOf(name, lineStart).takeIf { it >= 0 } ?: text.indexOf(name)
		editor().caretModel.moveToOffset(at + 1)
	}

	private fun goDown() {
		val editor = editor()
		fixture.openFileInEditor(current())
		assertSame(editor, fixture.editor)
		fixture.performEditorAction(IdeActions.ACTION_GOTO_DECLARATION)
	}

	private fun goTo(name: String, file: String, line: String) {
		moveTo(name)
		val from = current().path
		var asked: Long? = null
		eventually("$name in $file, at ${current().path}: ${currentLine()}", 30) {
			if (current().path == from && asked.let { it == null || System.nanoTime() - it > 3_000_000_000L }) {
				asked = System.nanoTime()
				goDown()
			}
			current().path.endsWith(file) && currentLine().startsWith(line)
		}
	}

	private fun psi(editor: Editor) = runReadActionBlocking { checkNotNull(PsiDocumentManager.getInstance(fixture.project).getPsiFile(editor.document)) }

	private fun underlined(editor: Editor, offset: Int): CtrlMouseData? {
		val file = psi(editor)
		return later { runReadActionBlocking { GotoDeclarationOrUsageHandler2.getCtrlMouseData(editor, file, offset) } }
	}

	private fun documentation(editor: Editor = editor(), offset: Int = editor.caretModel.offset): String {
		val file = psi(editor)
		return later {
			val targets = runReadActionBlocking { DocumentationTargetProvider.EP_NAME.extensionList.flatMap { it.documentationTargets(file, offset) }.map { it.createPointer() } }
			targets.mapNotNull { computeDocumentationBlocking(it)?.html }.joinToString()
		}
	}

	private fun <T> later(work: () -> T): T {
		val found = AppExecutorUtil.getAppExecutorService().submit(Callable { work() })
		eventually("the answer") { found.isDone }
		return found.get()
	}

	private fun odinRoot(): Path {
		val program = System.getenv("PATH").split(':').map { Path.of(it, "odin") }.first(Files::isExecutable)
		return program.toRealPath().parent
	}
}
