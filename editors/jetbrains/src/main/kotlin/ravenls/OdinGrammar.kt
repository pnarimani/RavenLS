package ravenls

import com.intellij.openapi.extensions.PluginAware
import com.intellij.openapi.extensions.PluginDescriptor
import org.jetbrains.plugins.textmate.api.TextMateBundleProvider
import org.jetbrains.plugins.textmate.api.TextMateBundleProvider.PluginBundle

class OdinGrammar : TextMateBundleProvider, PluginAware {
	private lateinit var plugin: PluginDescriptor

	override fun setPluginDescriptor(pluginDescriptor: PluginDescriptor) {
		plugin = pluginDescriptor
	}

	override fun getBundles() = listOf(PluginBundle("Odin", plugin.pluginPath.resolve("textmate")))
}
