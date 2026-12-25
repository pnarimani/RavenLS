package ravenls

import com.intellij.codeInsight.folding.CodeFoldingManager
import com.intellij.codeInsight.hint.ShowParameterInfoHandler
import com.intellij.codeInsight.intention.IntentionAction
import com.intellij.codeInsight.lookup.Lookup
import com.intellij.codeInsight.template.impl.TemplateManagerImpl
import com.intellij.ide.structureView.StructureViewBuilder
import com.intellij.ide.structureView.TreeBasedStructureViewBuilder
import com.intellij.lang.parameterInfo.ParameterInfoHandler
import com.intellij.navigation.ChooseByNameContributor
import com.intellij.navigation.ChooseByNameContributorEx2
import com.intellij.navigation.NavigationItem
import com.intellij.openapi.actionSystem.IdeActions
import com.intellij.openapi.application.ApplicationManager
import com.intellij.openapi.application.runReadActionBlocking
import com.intellij.openapi.command.WriteCommandAction
import com.intellij.openapi.components.service
import com.intellij.openapi.editor.colors.EditorColors
import com.intellij.openapi.fileEditor.FileDocumentManager
import com.intellij.openapi.progress.EmptyProgressIndicator
import com.intellij.openapi.progress.ProgressManager
import com.intellij.openapi.util.Disposer
import com.intellij.psi.PsiElement
import com.intellij.psi.search.GlobalSearchScope
import com.intellij.testFramework.utils.parameterInfo.MockCreateParameterInfoContext
import com.intellij.testFramework.utils.parameterInfo.MockParameterInfoUIContext
import com.intellij.util.indexing.FindSymbolParameters

class RealServerTest : ServerTestCase() {
	override fun setUp() {
		super.setUp()
		service<OdinSettings>().serverPath = REAL
	}

	fun `test the type of a variable has a definition`() {
		open("package main\n\nPlayer :: struct {\n\thealth: int,\n}\n\nmain :: proc() {\n\thero: Player\n\t_ = he<caret>ro\n}\n")
		eventually("the type") {
			fixture.performEditorAction("GotoTypeDeclaration")
			currentLine() == "Player :: struct {"
		}
	}

	fun `test the usages of a name in the file are highlighted`() {
		open("package main\n\nmain :: proc() {\n\tcount := 1\n\tco<caret>unt += 1\n\t_ = count\n}\n")
		val keys = setOf(EditorColors.SEARCH_RESULT_ATTRIBUTES, EditorColors.WRITE_SEARCH_RESULT_ATTRIBUTES)
		var lines = emptyList<Int>()
		eventually("three highlights, found $lines") {
			fixture.performEditorAction(IdeActions.ACTION_HIGHLIGHT_USAGES_IN_FILE)
			lines = fixture.editor.markupModel.allHighlighters
				.filter { it.textAttributesKey in keys }
				.map { fixture.editor.document.getLineNumber(it.startOffset) }
				.distinct()
				.sorted()
			lines == listOf(3, 4, 5)
		}
	}

	fun `test a call shows the parameters`() {
		open("package main\n\nheal :: proc(amount: int, twice := false) {}\n\nmain :: proc() {\n\theal(<caret>)\n}\n")
		var shown = ""
		eventually("the parameters") {
			shown = parameterInfo()
			"amount: int" in shown && "twice := false" in shown
		}
	}

	fun `test blocks can be folded`() {
		open("package main\n\nmain :: proc() {\n\tif true {\n\t\t_ = 1\n\t}\n}\n")
		var folded = emptyList<Int>()
		eventually("two folds, found $folded") {
			fixture.doHighlighting()
			CodeFoldingManager.getInstance(fixture.project).updateFoldRegions(fixture.editor)
			folded = fixture.editor.foldingModel.allFoldRegions.map { fixture.editor.document.getLineNumber(it.startOffset) }.sorted()
			folded.containsAll(listOf(2, 3))
		}
	}

	fun `test the structure lists the declarations`() {
		open("package main\n\nPlayer :: struct {\n\thealth: int,\n}\n\nmain :: proc() {}\n")
		var names = emptyList<String>()
		eventually("the declarations, found $names") {
			names = structure()
			names.containsAll(listOf("Player", "main"))
		}
	}

	fun `test symbols of the project are found by name`() {
		write("project/ledger/ledger.odin", "package ledger\n\nzxqj_ledger :: proc() {}\n")
		open("package main\n\nmain :: proc() {}\n")
		var found = emptyList<String>()
		eventually("the symbol, found $found") {
			changeAndSave()
			found = inBackground { symbols("zxqj") }
			found.any { "zxqj_ledger" in it && "ledger.odin" in it }
		}
	}

	fun `test a completed name brings its import and its parameters`() {
		TemplateManagerImpl.setTemplateTesting(testRootDisposable)
		open("package main\n\nmain :: proc() {\n\tname := to_uppe<caret>\n}\n")
		var offered = emptyList<String>()
		val suggested = runCatching { eventually("the suggestion") {
			fixture.completeBasic() ?: return@eventually true
			offered = fixture.lookupElementStrings.orEmpty()
			val wanted = fixture.lookupElements.orEmpty().find { it.lookupString.startsWith("strings.to_upper(") } ?: return@eventually false
			fixture.lookup.currentItem = wanted
			fixture.finishLookup(Lookup.NORMAL_SELECT_CHAR)
			true
		} }
		suggested.onFailure { fail("offered $offered in ${text()}") }
		var after = ""
		runCatching { eventually("the import") {
			after = text()
			"import \"core:strings\"\n" in after && "name := strings.to_upper(s)\n" in after
		} }.onFailure { fail("the text is $after") }
	}

	fun `test a quick fix imports the package of a name`() {
		open("package main\n\nmain :: proc() {\n\t_ = str<caret>ings.to_upper(\"a\")\n}\n")
		val title = "Import \"core:strings\""
		apply(title)
		eventually("the import") { "import \"core:strings\"\n" in text() }
	}

	fun `test unused imports are removed by an action`() {
		open("package main\n\nimport \"core:fmt\"\n\nmain :: proc() {<caret>}\n")
		apply("Remove unused imports")
		eventually("no import") { "core:fmt" !in text() }
	}

	fun `test optimizing imports sorts them`() {
		open("package main\n\nimport \"core:strings\"\nimport \"core:fmt\"\n\nmain :: proc() {\n\tfmt.println(strings.to_upper(\"a\"))<caret>\n}\n")
		var after = ""
		runCatching { eventually("sorted imports") {
			fixture.performEditorAction("OptimizeImports")
			after = text()
			"import \"core:fmt\"\nimport \"core:strings\"\n" in after
		} }.onFailure { fail("the text is $after") }
	}

	private fun apply(title: String) {
		var offered = emptyList<String>()
		eventually("the action $title") {
			changeAndSave()
			fixture.doHighlighting()
			offered = loadedQuickFixes().map { it.text } + fixture.availableIntentions.map { it.text }
			title in offered
		}
		fixture.launchAction(checkNotNull((loadedQuickFixes() + fixture.availableIntentions).find { it.text == title }))
	}

	private fun changeAndSave() {
		val document = fixture.editor.document
		WriteCommandAction.runWriteCommandAction(fixture.project) { document.insertString(document.textLength, "\n") }
		FileDocumentManager.getInstance().saveDocument(document)
		giveTime(1000)
	}

	private fun loadedQuickFixes(): List<IntentionAction> {
		val fixes = fixture.getAllQuickFixes()
		val load = { runReadActionBlocking { fixes.forEach { it.text } } }
		inBackground { ProgressManager.getInstance().runProcess(load, EmptyProgressIndicator()) }
		return fixes
	}

	private fun open(text: String) {
		val path = write("project/real/real.odin", text.replace("<caret>", ""))
		val file = open(path)
		serverFor(file)
		text.indexOf("<caret>").takeIf { it >= 0 }?.let(fixture.editor.caretModel::moveToOffset)
	}

	private fun text() = fixture.editor.document.text

	private fun currentLine(): String {
		val editor = com.intellij.openapi.fileEditor.FileEditorManager.getInstance(fixture.project).selectedTextEditor ?: return ""
		return editor.document.text.lines()[editor.caretModel.logicalPosition.line]
	}

	@Suppress("UNCHECKED_CAST")
	private fun parameterInfo(): String {
		val context = MockCreateParameterInfoContext(fixture.editor, fixture.file)
		return ShowParameterInfoHandler.getHandlers(fixture.project, fixture.file.language)
			.map { it as ParameterInfoHandler<PsiElement, Any> }
			.flatMap { handler ->
				val element = handler.findElementForParameterInfo(context) ?: return@flatMap emptyList()
				context.itemsToShow.orEmpty().map { item ->
					val shown = MockParameterInfoUIContext(element)
					handler.updateUI(item, shown)
					shown.text.orEmpty()
				}
			}
			.joinToString("\n")
	}

	private fun structure(): List<String> {
		val file = fixture.file.virtualFile
		val builder = StructureViewBuilder.getProvider().getStructureViewBuilder(file.fileType, file, fixture.project)
		if (builder !is TreeBasedStructureViewBuilder) return emptyList()
		val model = builder.createStructureViewModel(fixture.editor)
		return try {
			model.root.children.mapNotNull { it.presentation.presentableText }
		} finally {
			Disposer.dispose(model)
		}
	}

	private fun symbols(name: String): List<String> {
		val found = mutableListOf<String>()
		val parameters = FindSymbolParameters.wrap(name, GlobalSearchScope.projectScope(fixture.project))
		val collect = {
			ChooseByNameContributor.SYMBOL_EP_NAME.extensionList.filterIsInstance<ChooseByNameContributorEx2>().forEach { contributor ->
				runReadActionBlocking {
					contributor.processNames({ true }, parameters)
					contributor.processElementsWithName(name, { item: NavigationItem ->
						found += "${item.presentation?.presentableText} ${item.presentation?.locationString}"
						true
					}, parameters)
				}
			}
		}
		ProgressManager.getInstance().runProcess(collect, EmptyProgressIndicator())
		return found
	}

	private fun <Result> inBackground(action: () -> Result): Result {
		val result = ApplicationManager.getApplication().executeOnPooledThread(action)
		eventually("the background work") { result.isDone }
		return result.get()
	}
}
