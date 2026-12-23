package odinls

import com.intellij.ide.plugins.PluginManagerCore
import com.intellij.openapi.extensions.PluginId
import org.jetbrains.plugins.textmate.api.TextMateBundleProvider
import org.jetbrains.plugins.textmate.api.TextMateBundleProvider.PluginBundle

class OdinGrammar : TextMateBundleProvider {
	override fun getBundles(): List<PluginBundle> {
		val plugin = checkNotNull(PluginManagerCore.getPlugin(PluginId.getId("odinls")))
		return listOf(PluginBundle("Odin", plugin.pluginPath.resolve("textmate")))
	}
}
