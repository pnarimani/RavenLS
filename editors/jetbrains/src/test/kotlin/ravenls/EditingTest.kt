package ravenls

import com.intellij.lang.annotation.HighlightSeverity
import com.intellij.openapi.editor.DefaultLanguageHighlighterColors
import com.intellij.openapi.application.PathManager
import com.intellij.openapi.fileTypes.FileTypeManager
import com.intellij.openapi.vfs.newvfs.impl.VfsRootAccess
import com.intellij.testFramework.fixtures.BasePlatformTestCase
import com.intellij.util.IconUtil

class EditingTest : BasePlatformTestCase() {
	override fun setUp() {
		super.setUp()
		VfsRootAccess.allowRootAccess(testRootDisposable, PathManager.getPluginsPath())
		chooseNoServer()
	}

	fun `test odin files have their own type and icon`() {
		val file = myFixture.configureByText("main.odin", "package main\n")
		assertEquals("Odin", FileTypeManager.getInstance().getFileTypeByFileName("main.odin").name)
		assertSame(OdinFileType.ICON, IconUtil.computeFileIcon(file.virtualFile, 0, project))
	}

	fun `test the grammar of the vs code extension gives the colours`() {
		myFixture.configureByText("main.odin", "package main\n\nmain :: proc() {}\n// note\n\"text\"")
		val highlighter = myFixture.editor.highlighter
		val text = myFixture.editor.document.text
		fun scopes(word: String) = highlighter.createIterator(text.indexOf(word)).tokenType.toString()
		assertTrue(scopes("proc"), "storage.type.odin" in scopes("proc"))
		assertTrue(scopes("note"), "comment.line.double-slash.odin" in scopes("note"))
		assertTrue(scopes("text"), "string.quoted.double.odin" in scopes("text"))
	}

	fun `test types and packages from the server get the colour of the grammar`() {
		val colours = OdinColours()
		for (type in listOf("namespace", "type", "struct", "typeParameter")) {
			assertEquals(type, DefaultLanguageHighlighterColors.CLASS_NAME, colours.getTextAttributesKey(type, emptyList()))
		}
		assertEquals(DefaultLanguageHighlighterColors.FUNCTION_DECLARATION, colours.getTextAttributesKey("function", emptyList()))
	}

	fun `test a type is coloured where it is used`() {
		myFixture.configureByText("main.odin", "package main\n\nstep :: proc(s: ^Spatial) -> []map[Key]os.Handle {}\n")
		val highlighter = myFixture.editor.highlighter
		val text = myFixture.editor.document.text
		fun scopes(word: String) = highlighter.createIterator(text.indexOf(word)).tokenType.toString()
		for (word in listOf("Spatial", "Key", "Handle")) {
			assertTrue(word + " " + scopes(word), "entity.name.type.odin" in scopes(word))
		}
		assertTrue(scopes("os."), "entity.name.namespace.odin" in scopes("os."))
	}

	fun `test a line becomes a comment`() {
		myFixture.configureByText("main.odin", "main :: proc() {\n\t<caret>run()\n}\n")
		myFixture.performEditorAction("CommentByLineComment")
		assertTrue(myFixture.editor.document.text, "// " in myFixture.editor.document.text)
	}

	fun `test a selection becomes a block comment`() {
		myFixture.configureByText("main.odin", "main :: proc() {\n\t<selection>run()</selection>\n}\n")
		myFixture.performEditorAction("CommentByBlockComment")
		assertEquals("main :: proc() {\n\t/* run() */\n}\n", myFixture.editor.document.text)
	}

	fun `test an opening bracket brings its closing one`() {
		myFixture.configureByText("main.odin", "main :: proc<caret>\n")
		myFixture.type("(")
		myFixture.checkResult("main :: proc(<caret>)\n")
	}

	fun `test enter between braces indents with a tab`() {
		myFixture.configureByText("main.odin", "main :: proc() {<caret>}\n")
		myFixture.type("\n")
		myFixture.type("x")
		assertEquals("main :: proc() {\n\tx\n}\n", myFixture.editor.document.text)
	}

	fun `test enter keeps the spaces of a file that uses them`() {
		myFixture.configureByText("main.odin", "a :: proc() {\n    run()\n    run()\n}\n\nb :: proc() {<caret>\n}\n")
		myFixture.type("\nx")
		assertTrue(myFixture.editor.document.text, "b :: proc() {\n    x\n}" in myFixture.editor.document.text)
	}

	fun `test a comment does not decide between tabs and spaces`() {
		myFixture.configureByText("main.odin", "/*\n  A header\n*/\npackage main\n\nmain :: proc() {\n\trun()\n}\n\nb :: proc() {<caret>\n}\n")
		myFixture.type("\nx")
		assertTrue(myFixture.editor.document.text, "b :: proc() {\n\tx\n}" in myFixture.editor.document.text)
	}

	fun `test the mark of a comment in a text does not hide the indentation`() {
		myFixture.configureByText("main.odin", "a :: \"/*\"\nb :: '`'\n\nmain :: proc() {\n    run()\n}\n\n/* note */\nc :: proc() {<caret>\n}\n")
		myFixture.type("\nx")
		assertTrue(myFixture.editor.document.text, "c :: proc() {\n    x\n}" in myFixture.editor.document.text)
	}

	fun `test the settings file takes comments and completes its settings`() {
		myFixture.configureByText("ravenls.json", "{\n\t// note\n\t<caret>\n}\n")
		assertEquals("JSON5", myFixture.file.fileType.name)
		assertEmpty(myFixture.doHighlighting(HighlightSeverity.ERROR))
		myFixture.completeBasic()
		val offered = myFixture.lookupElementStrings.orEmpty().map { it.trim('"') }
		assertContainsElements(offered, "check_flags", "collections", "defines", "odin_root", "target")
	}

	fun `test other json files are left alone`() {
		myFixture.configureByText("other.json", "{<caret>}")
		assertEquals("JSON", myFixture.file.fileType.name)
		myFixture.completeBasic()
		assertDoesntContain(myFixture.lookupElementStrings.orEmpty().map { it.trim('"') }, "odin_root")
	}
}
