package ravenls

import com.intellij.openapi.editor.DefaultLanguageHighlighterColors
import com.intellij.openapi.editor.colors.TextAttributesKey
import com.intellij.platform.lsp.api.customization.LspSemanticTokensSupport

class OdinColours : LspSemanticTokensSupport() {
	override fun getTextAttributesKey(tokenType: String, modifiers: List<String>): TextAttributesKey? = when (tokenType) {
		"namespace", "type", "struct", "typeParameter" -> DefaultLanguageHighlighterColors.CLASS_NAME
		"macro" -> DefaultLanguageHighlighterColors.KEYWORD
		"decorator" -> DefaultLanguageHighlighterColors.METADATA
		else -> super.getTextAttributesKey(tokenType, modifiers)
	}
}
