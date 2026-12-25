package ravenls

import com.intellij.codeInsight.editorActions.enter.EnterHandlerDelegate
import com.intellij.codeInsight.editorActions.enter.EnterHandlerDelegate.Result
import com.intellij.openapi.actionSystem.DataContext
import com.intellij.openapi.editor.Editor
import com.intellij.openapi.editor.actionSystem.EditorActionHandler
import com.intellij.openapi.util.Ref
import com.intellij.psi.PsiFile

class EnterBetweenBrackets : EnterHandlerDelegate {
	override fun preprocessEnter(
		file: PsiFile,
		editor: Editor,
		caretOffset: Ref<Int>,
		caretAdvance: Ref<Int>,
		dataContext: DataContext,
		originalHandler: EditorActionHandler?,
	): Result {
		if (file.virtualFile?.isOdin != true) return Result.Continue
		val document = editor.document
		val text = document.charsSequence
		val offset = caretOffset.get()
		if (offset == 0 || offset == text.length || "${text[offset - 1]}${text[offset]}" !in PAIRS) return Result.Continue
		val start = document.getLineStartOffset(document.getLineNumber(offset))
		val indent = text.subSequence(start, offset).takeWhile { it == ' ' || it == '\t' }
		document.insertString(offset, "\n$indent")
		return Result.Continue
	}

	private companion object {
		val PAIRS = setOf("{}", "[]", "()")
	}
}
