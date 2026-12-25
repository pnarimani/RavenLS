package ravenls

import com.google.gson.Gson
import com.google.gson.annotations.SerializedName
import com.intellij.find.actions.FindUsagesAction
import com.intellij.ide.DataManager
import com.intellij.codeInsight.template.impl.TemplateManagerImpl
import com.intellij.find.usages.api.PsiUsage
import com.intellij.find.usages.api.UsageOptions
import com.intellij.find.usages.impl.AllSearchOptions
import com.intellij.find.usages.impl.buildQuery
import com.intellij.lang.documentation.ide.IdeDocumentationTargetProvider
import com.intellij.openapi.actionSystem.AnAction
import com.intellij.openapi.actionSystem.AnActionEvent
import com.intellij.openapi.actionSystem.CommonDataKeys
import com.intellij.openapi.actionSystem.IdeActions
import com.intellij.openapi.actionSystem.ex.AnActionListener
import com.intellij.openapi.application.ApplicationManager
import com.intellij.openapi.command.WriteCommandAction
import com.intellij.openapi.components.service
import com.intellij.openapi.editor.Editor
import com.intellij.openapi.fileEditor.FileDocumentManager
import com.intellij.openapi.fileEditor.FileEditorManager
import com.intellij.openapi.vfs.VfsUtil
import com.intellij.openapi.vfs.VirtualFile
import com.intellij.psi.search.GlobalSearchScope
import com.intellij.platform.backend.documentation.impl.computeDocumentationBlocking
import com.intellij.testFramework.fixtures.impl.CodeInsightTestFixtureImpl
import java.nio.file.Files

class FeaturesTest : ServerTestCase() {
	private data class Row(
		val check: String,
		val landed: Boolean,
		val file: String,
		val at: String,
		val type: String?,
		val select: Int?,
		val to: String?,
		val title: String?,
		@SerializedName("expect") val expected: String,
	)

	fun `test canned answers`() = checkAll(CANNED) { true }

	fun `test the real server`() = checkAll(REAL) { it.landed }

	private fun checkAll(binary: String, isReady: (Row) -> Boolean) {
		service<OdinSettings>().serverPath = binary
		val rows = Gson().fromJson(Files.readString(EDITORS.resolve("tests/features.json")), Array<Row>::class.java)
		val failures = mutableListOf<Throwable>()
		for (row in rows) {
			var reason = ""
			val result = when {
				!isReady(row) -> "pending "
				row.check == "rename" && !canRename -> "too old "
				else -> runCatching { check(row) }.fold({ "ok      " }, {
					failures += AssertionError(row.check, it)
					reason = " ${row.title.orEmpty()}: ${it.message}".replace("\n", " ")
					"FAILED  "
				})
			}
			println("$result ${row.check}$reason")
			forgetEdits()
		}
		failures.firstOrNull()?.let { first ->
			failures.drop(1).forEach(first::addSuppressed)
			throw first
		}
	}

	private fun check(row: Row) {
		val path = folder.resolve("project").resolve(row.file)
		val before = Files.readString(path)
		val place = before.indexOf(row.at.replace("|", ""))
		assertTrue("the file does not contain ${row.at}", place >= 0)
		val offset = place + row.at.indexOf('|')
		if (row.check == "settings problem") {
			return checkSettingsProblem(row, before.replaceRange(offset, offset, row.type!!))
		}
		val file = open(path)
		serverFor(file)
		val editor = fixture.editor
		row.type?.let { WriteCommandAction.runWriteCommandAction(fixture.project) { editor.document.insertString(offset, it) } }
		editor.caretModel.moveToOffset(offset + (row.type?.length ?: 0))
		row.select?.let { editor.selectionModel.setSelection(offset, offset + it) }
		when (row.check) {
			"diagnostics", "inactive code" -> expect(row) { fixture.doHighlighting().mapNotNull { it.description }.joinToString("\n") }
			"semantic tokens" -> expect(row) { coloursAt(offset) }
			"inlay hints" -> expect(row) { inlays(editor) }
			"definition" -> expect(row) {
				FileEditorManager.getInstance(fixture.project).openFile(file, true)
				fixture.openFileInEditor(file)
				fixture.editor.caretModel.moveToOffset(offset)
				fixture.performEditorAction(IdeActions.ACTION_GOTO_DECLARATION)
				currentLine()
			}
			"hover" -> expect(row) {
				IdeDocumentationTargetProvider.getInstance(fixture.project)
					.documentationTargets(editor, fixture.file, offset)
					.mapNotNull { computeDocumentationBlocking(it.createPointer())?.html }
					.joinToString("\n").replace(Regex("<[^>]*>"), "")
			}
			"completion" -> expect(row) {
				val chosen = fixture.completeBasic()
				if (chosen == null) currentLine() else fixture.lookupElementStrings.orEmpty().joinToString("\n")
			}
			"formatting" -> expect(row) {
				fixture.performEditorAction(IdeActions.ACTION_EDITOR_REFORMAT)
				editor.document.text
			}
			"references" -> expect(row) { usagesAt(offset) }
			"rename" -> {
				TemplateManagerImpl.setTemplateTesting(testRootDisposable)
				eventually("a field for the new name") {
					fixture.performEditorAction(IdeActions.ACTION_RENAME)
					TemplateManagerImpl.getTemplateState(editor) != null
				}
				fixture.type("${row.to}\n")
				expect(row) { allTexts() }
			}
			"code action" -> checkCodeAction(row, editor)
			"collection" -> checkCollection(row)
			"refactoring" -> checkRefactoring(row, editor)
			"rewrite" -> {
				eventually("the action ${row.title}") { fixture.filterAvailableIntentions(row.title!!).isNotEmpty() }
				fixture.launchAction(fixture.findSingleIntention(row.title!!))
				expect(row) { editor.document.text }
			}
			else -> error("no check for ${row.check}")
		}
	}

	private fun checkSettingsProblem(row: Row, after: String) {
		serverFor(open(folder.resolve("project/main.odin")))
		val project = file(folder.resolve("project"))
		val before = VfsUtil.loadText(project.findChild(row.file)!!)
		fun replace(text: String) = ApplicationManager.getApplication().runWriteAction {
			project.findChild(row.file)!!.delete(this)
			project.createChildData(this, row.file).setBinaryContent(text.toByteArray())
		}
		expect(row) {
			replace(after)
			giveTime(500)
			fixture.project.service<OdinOutput>().text
		}
		replace(before)
	}

	private fun checkCollection(row: Row) {
		val config = folder.resolve("project/ravenls.json")
		val before = Files.readString(config)
		fun isReported() = fixture.doHighlighting().any { "library collection" in it.description.orEmpty() }
		eventually("the error about the collection") { isReported() }
		eventually("the action ${row.title}") { fixture.filterAvailableIntentions(row.title!!).isNotEmpty() }
		fixture.launchAction(fixture.findSingleIntention(row.title!!))
		expect(row) { Files.readString(config) }
		eventually("no error about the collection") { !isReported() }
		ApplicationManager.getApplication().runWriteAction { file(config).setBinaryContent(before.toByteArray()) }
	}

	private fun intention(title: String) = fixture.filterAvailableIntentions(title).single { it.text == title }

	private fun checkRefactoring(row: Row, editor: Editor) {
		eventually("the action ${row.title}") { fixture.filterAvailableIntentions(row.title!!).isNotEmpty() }
		fixture.launchAction(intention(row.title!!))
		expect(row) { editor.document.text }
	}

	private fun checkCodeAction(row: Row, editor: Editor) {
		var renamed: String? = null
		var renaming: Editor? = null
		TemplateManagerImpl.setTemplateTesting(testRootDisposable)
		ApplicationManager.getApplication().messageBus.connect(testRootDisposable).subscribe(AnActionListener.TOPIC, object : AnActionListener {
			override fun beforeActionPerformed(action: AnAction, event: AnActionEvent) {
				if (event.actionManager.getId(action) == IdeActions.ACTION_RENAME) {
					renaming = event.getData(CommonDataKeys.EDITOR)
					renamed = renaming?.let(::wordAtCaret)
				}
			}
		})
		eventually("the action ${row.title}") { fixture.filterAvailableIntentions(row.title!!).isNotEmpty() }
		fixture.launchAction(intention(row.title!!))
		if (canRename) {
			expect(row) { "renaming $renamed" }
			cancelRename(checkNotNull(renaming))
		} else {
			expect(row) { "renaming ${wordAtCaret(editor)}" }
		}
	}

	private fun cancelRename(editor: Editor) {
		eventually("a field for the new name") { TemplateManagerImpl.getTemplateState(editor) != null }
		WriteCommandAction.runWriteCommandAction(fixture.project) { TemplateManagerImpl.getTemplateState(editor)?.gotoEnd(true) }
	}

	private fun coloursAt(offset: Int): String = fixture.doHighlighting()
		.filter { offset >= it.startOffset && offset < it.endOffset }
		.joinToString("\n") { (it.forcedTextAttributesKey ?: it.type.attributesKey).externalName.lowercase() }

	private fun inlays(editor: Editor): String {
		CodeInsightTestFixtureImpl.instantiateAndRun(fixture.file, editor, IntArray(0), true)
		giveTime(500)
		return editor.inlayModel.getInlineElementsInRange(0, editor.document.textLength)
			.joinToString("\n") { it.renderer.toString().replace(Regex(" +"), " ") }
	}

	private fun usagesAt(offset: Int): String {
		fixture.editor.caretModel.moveToOffset(offset)
		val scope = UsageOptions.createOptions(GlobalSearchScope.projectScope(fixture.project))
		return DataManager.getInstance().getDataContext(fixture.editor.component).getData(FindUsagesAction.SEARCH_TARGETS).orEmpty()
			.flatMap { buildQuery(fixture.project, it, AllSearchOptions(scope, false)).findAll() }
			.filterIsInstance<PsiUsage>()
			.joinToString("\n") { lineAt(it.file.virtualFile, it.range.startOffset) }
	}

	private fun lineAt(file: VirtualFile, offset: Int): String {
		val document = checkNotNull(FileDocumentManager.getInstance().getDocument(file))
		return "${folder.resolve("project").relativize(file.toNioPath())}: ${document.text.lines()[document.getLineNumber(offset)]}"
	}

	private fun wordAtCaret(editor: Editor): String =
		editor.document.text.substring(editor.caretModel.offset).takeWhile { it.isLetterOrDigit() || it == '_' }

	private fun currentLine(): String {
		val editor = checkNotNull(FileEditorManager.getInstance(fixture.project).selectedTextEditor)
		return lineAt(checkNotNull(FileDocumentManager.getInstance().getFile(editor.document)), editor.caretModel.offset)
	}

	private fun allTexts() = listOf("main.odin", "game/player.odin").joinToString("\n") {
		FileDocumentManager.getInstance().getDocument(file(folder.resolve("project").resolve(it)))!!.text
	}

	private fun expect(row: Row, answer: () -> String) {
		var actual = ""
		try {
			eventually(row.expected) {
				actual = answer()
				row.expected in actual
			}
		} catch (_: IllegalStateException) {
			fail("expected <${row.expected}>\nactual   <${actual.replace("\n", "\\n")}>")
		}
	}

	private companion object {
		val canRename = runCatching { Class.forName("com.intellij.platform.lsp.api.customization.LspRenameSupport") }.isSuccess
	}
}
