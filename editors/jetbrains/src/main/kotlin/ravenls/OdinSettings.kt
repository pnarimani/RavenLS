package ravenls

import com.intellij.openapi.components.BaseState
import com.intellij.openapi.components.RoamingType
import com.intellij.openapi.components.SimplePersistentStateComponent
import com.intellij.openapi.components.State
import com.intellij.openapi.components.Storage

enum class Trace {
	OFF,
	MESSAGES,
	VERBOSE;

	override fun toString() = name.lowercase()
}

@State(name = "ravenls", storages = [Storage("ravenls.xml", roamingType = RoamingType.DISABLED)])
class OdinSettings : SimplePersistentStateComponent<OdinSettings.Values>(Values()) {
	class Values : BaseState() {
		var serverPath by string("ravenls")
		var serverArguments by string("")
		var trace by enum(Trace.OFF)
	}

	var serverPath: String
		get() = state.serverPath ?: "ravenls"
		set(value) {
			state.serverPath = value
		}

	var serverArguments: String
		get() = state.serverArguments.orEmpty()
		set(value) {
			state.serverArguments = value
		}

	var trace: Trace
		get() = state.trace
		set(value) {
			state.trace = value
		}
}
