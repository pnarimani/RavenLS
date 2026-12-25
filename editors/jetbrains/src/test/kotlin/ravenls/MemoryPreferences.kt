package ravenls

import java.util.concurrent.ConcurrentHashMap
import java.util.prefs.AbstractPreferences
import java.util.prefs.Preferences
import java.util.prefs.PreferencesFactory

class MemoryPreferences : PreferencesFactory {
	private val user = Node(null, "")
	private val system = Node(null, "")

	override fun userRoot(): Preferences = user

	override fun systemRoot(): Preferences = system

	private class Node(parent: Node?, name: String) : AbstractPreferences(parent, name) {
		private val values = ConcurrentHashMap<String, String>()
		private val children = ConcurrentHashMap<String, Node>()

		override fun putSpi(key: String, value: String) {
			values[key] = value
		}

		override fun getSpi(key: String): String? = values[key]

		override fun removeSpi(key: String) {
			values.remove(key)
		}

		override fun removeNodeSpi() {}

		override fun keysSpi(): Array<String> = values.keys.toTypedArray()

		override fun childrenNamesSpi(): Array<String> = children.keys.toTypedArray()

		override fun childSpi(name: String): AbstractPreferences = children.computeIfAbsent(name) { Node(this, it) }

		override fun syncSpi() {}

		override fun flushSpi() {}
	}
}
