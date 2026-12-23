package odinls

import com.intellij.openapi.components.service
import com.intellij.openapi.fileChooser.FileChooserDescriptorFactory
import com.intellij.openapi.options.Configurable
import com.intellij.openapi.project.ProjectManager
import com.intellij.openapi.ui.TextFieldWithBrowseButton
import com.intellij.ui.dsl.builder.AlignX
import com.intellij.ui.dsl.builder.panel
import javax.swing.JComponent

class OdinConfigurable : Configurable {
	val path = TextFieldWithBrowseButton()

	override fun getDisplayName() = "Odin"

	override fun createComponent(): JComponent {
		path.addBrowseFolderListener(null, FileChooserDescriptorFactory.singleFile())
		return panel {
			row("Language server:") {
				cell(path)
					.align(AlignX.FILL)
					.comment("The odinls program. A bare name is searched on the PATH, and ~ is your home folder.")
			}
		}
	}

	override fun isModified() = path.text != service<OdinSettings>().serverPath

	override fun reset() {
		path.text = service<OdinSettings>().serverPath
	}

	override fun apply() {
		service<OdinSettings>().serverPath = path.text
		ProjectManager.getInstance().openProjects.forEach(::restartServers)
	}
}
