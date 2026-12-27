package ravenls

import com.intellij.openapi.components.service
import com.intellij.openapi.fileChooser.FileChooserDescriptorFactory
import com.intellij.openapi.options.Configurable
import com.intellij.openapi.project.ProjectManager
import com.intellij.openapi.ui.ComboBox
import com.intellij.openapi.ui.TextFieldWithBrowseButton
import com.intellij.ui.RawCommandLineEditor
import com.intellij.ui.dsl.builder.AlignX
import com.intellij.ui.dsl.builder.panel
import javax.swing.JComponent

class OdinConfigurable : Configurable {
	val path = TextFieldWithBrowseButton()
	val arguments = RawCommandLineEditor()
	val trace = ComboBox(Trace.entries.toTypedArray())

	override fun getDisplayName() = "Odin"

	override fun createComponent(): JComponent {
		path.addBrowseFolderListener(null, FileChooserDescriptorFactory.singleFile())
		return panel {
			row("Language server:") {
				cell(path)
					.align(AlignX.FILL)
					.comment("The RavenLS program. Leave it empty to use the one that comes with the plugin, or else the one on the PATH. A bare name is searched on the PATH, a relative path starts at the project folder, and ~ is your home folder.")
			}
			row("Arguments:") {
				cell(arguments)
					.align(AlignX.FILL)
					.comment("Passed to the program. RavenLS needs none.")
			}
			row("Trace:") {
				cell(trace)
					.comment("messages or verbose writes what the IDE and the server tell each other to the RavenLS output.")
			}
		}
	}

	override fun isModified(): Boolean {
		val settings = service<OdinSettings>()
		return path.text != settings.serverPath || arguments.text != settings.serverArguments || trace.item != settings.trace
	}

	override fun reset() {
		val settings = service<OdinSettings>()
		path.text = settings.serverPath
		arguments.text = settings.serverArguments
		trace.item = settings.trace
	}

	override fun apply() {
		val settings = service<OdinSettings>()
		settings.serverPath = path.text
		settings.serverArguments = arguments.text
		settings.trace = trace.item
		ProjectManager.getInstance().openProjects.forEach(::restartServers)
	}
}
