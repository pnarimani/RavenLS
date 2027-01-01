package ravenls

import com.intellij.openapi.fileTypes.FileType
import com.intellij.openapi.util.IconLoader
import com.intellij.openapi.vfs.VirtualFile
import org.jetbrains.plugins.textmate.TextMateBackedFileType
import javax.swing.Icon

object OdinFileType : FileType, TextMateBackedFileType {
	val ICON: Icon = IconLoader.getIcon("/icons/odin.svg", OdinFileType::class.java)

	override fun getName() = "Odin"

	override fun getDescription() = "Odin"

	override fun getDefaultExtension() = "odin"

	override fun getIcon() = ICON

	override fun isBinary() = false
}

val VirtualFile.isOdin get() = extension == "odin"

val VirtualFile.isOdinSettings get() = name == "ravenls.json5"
