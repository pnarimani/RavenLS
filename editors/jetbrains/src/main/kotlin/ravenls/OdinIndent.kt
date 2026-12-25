package ravenls

import com.intellij.openapi.fileEditor.FileDocumentManager
import com.intellij.openapi.project.Project
import com.intellij.openapi.vfs.VirtualFile
import com.intellij.psi.codeStyle.CodeStyleSettings
import com.intellij.psi.codeStyle.CommonCodeStyleSettings.IndentOptions
import com.intellij.psi.codeStyle.FileIndentOptionsProvider

class OdinIndent : FileIndentOptionsProvider() {
	override fun getIndentOptions(project: Project, settings: CodeStyleSettings, file: VirtualFile): IndentOptions? {
		if (!file.isOdin || usesSpaces(file)) return null
		return IndentOptions().apply { USE_TAB_CHARACTER = true }
	}

	private fun usesSpaces(file: VirtualFile): Boolean {
		val text = FileDocumentManager.getInstance().getCachedDocument(file)?.charsSequence ?: return false
		return FIRST_INDENT.findAll(text).firstNotNullOfOrNull { it.groups[1] }?.value == " "
	}

	private companion object {
		val FIRST_INDENT = Regex("""(?s)/\*.*?\*/|//[^\n]*+|"[^"\\\n]*+(?:\\.[^"\\\n]*+)*+"|'[^'\\\n]*+(?:\\.[^'\\\n]*+)*+'|`[^`]*+`|\n([ \t])""")
	}
}
