package odinls

import com.intellij.codeInsight.navigation.actions.GotoDeclarationHandler
import com.intellij.openapi.actionSystem.IdeActions
import com.intellij.openapi.application.ReadAction
import com.intellij.openapi.application.WriteAction
import com.intellij.openapi.application.runReadActionBlocking
import com.intellij.openapi.components.service
import com.intellij.openapi.editor.Editor
import com.intellij.openapi.fileEditor.FileDocumentManager
import com.intellij.openapi.fileEditor.FileEditorManager
import com.intellij.openapi.roots.ProjectFileIndex
import com.intellij.openapi.vfs.VirtualFile
import com.intellij.openapi.vfs.newvfs.impl.VfsRootAccess
import com.intellij.platform.backend.documentation.impl.computeDocumentationBlocking
import com.intellij.platform.lsp.api.LspServerManager
import com.intellij.platform.backend.documentation.DocumentationTargetProvider
import com.intellij.psi.PsiDocumentManager
import com.intellij.util.concurrency.AppExecutorUtil
import java.nio.file.Files
import java.nio.file.Path
import java.util.concurrent.Callable

class LibraryTest : ServerTestCase() {
	override fun setUp() {
		super.setUp()
		service<OdinSettings>().serverPath = REAL
		write("project/odinls.json", """{"collections": {"shared": "../libraries/shared", "engine": "../libraries/one"}}""")
		write("other/odinls.json", """{"collections": {"shared": "../libraries/shared", "engine": "../libraries/two"}}""")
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

	fun `test nothing is asked about a library file while no server runs`() {
		openProject("project")
		goTo("run", "libraries/shared/tools/tools.odin", "run :: proc() {")
		moveTo("start")
		LspServerManager.getInstance(fixture.project).stopServers(OdinServerProvider::class.java)
		eventually("no server") { servers().none { it.state.name == "Running" } }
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
		val handler = GotoDeclarationHandler.EP_NAME.extensionList.single { it.javaClass.name.startsWith("odinls.") }
		val editor = editor()
		val offset = editor.caretModel.offset
		val element = checkNotNull(PsiDocumentManager.getInstance(fixture.project).getPsiFile(editor.document)).findElementAt(offset)
		val processes = ProcessHandle.current().descendants().filter { it.info().command().orElse("") == REAL }.toList()
		assertFalse(processes.isEmpty())
		processes.forEach { signal("STOP", it.pid()) }
		try {
			val onUiThread = System.nanoTime()
			assertNull(handler.getGotoDeclarationTargets(element, offset, editor))
			assertTrue("the UI thread waited", System.nanoTime() - onUiThread < 500_000_000L)

			var asked = 0
			val request = ReadAction.nonBlocking(Callable {
				asked++
				handler.getGotoDeclarationTargets(element, offset, editor)
			}).submit(AppExecutorUtil.getAppExecutorService())
			eventually("the request") { asked > 0 }
			giveTime(300)
			val typing = System.nanoTime()
			writeNothing()
			assertTrue("typing waited", System.nanoTime() - typing < 1_000_000_000L)
			eventually("the request to give up", 30) { request.isDone }
			assertNull(request.blockingGet(1000))
		} finally {
			processes.forEach { signal("CONT", it.pid()) }
		}
	}

	private fun writeNothing() = WriteAction.run<RuntimeException> {}

	private fun signal(name: String, process: Long) {
		assertEquals(0, ProcessBuilder("/bin/kill", "-$name", process.toString()).start().waitFor())
	}

	private fun openProject(name: String) {
		serverFor(open(folder.resolve("$name/app/app.odin")))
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
		eventually("$name in $file, at ${current().path}: ${currentLine()}", 30) {
			if (current().path == from) goDown()
			current().path.endsWith(file) && currentLine().startsWith(line)
		}
	}

	private fun documentation(): String {
		val editor = editor()
		val offset = editor.caretModel.offset
		val file = checkNotNull(PsiDocumentManager.getInstance(fixture.project).getPsiFile(editor.document))
		val found = AppExecutorUtil.getAppExecutorService().submit(Callable {
			val targets = runReadActionBlocking { DocumentationTargetProvider.EP_NAME.extensionList.flatMap { it.documentationTargets(file, offset) }.map { it.createPointer() } }
			targets.mapNotNull { computeDocumentationBlocking(it)?.html }.joinToString()
		})
		eventually("the documentation to be computed") { found.isDone }
		return found.get()
	}

	private fun odinRoot(): Path {
		val program = System.getenv("PATH").split(':').map { Path.of(it, "odin") }.first(Files::isExecutable)
		return program.toRealPath().parent
	}
}
