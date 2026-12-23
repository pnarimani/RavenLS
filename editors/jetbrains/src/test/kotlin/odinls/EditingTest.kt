package odinls

import com.intellij.openapi.fileTypes.FileTypeManager
import com.intellij.testFramework.fixtures.BasePlatformTestCase
import com.intellij.util.IconUtil

class EditingTest : BasePlatformTestCase() {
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
}
