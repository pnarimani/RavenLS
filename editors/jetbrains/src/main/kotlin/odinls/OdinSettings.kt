package odinls

import com.intellij.openapi.components.BaseState
import com.intellij.openapi.components.RoamingType
import com.intellij.openapi.components.SimplePersistentStateComponent
import com.intellij.openapi.components.State
import com.intellij.openapi.components.Storage

@State(name = "odinls", storages = [Storage("odinls.xml", roamingType = RoamingType.DISABLED)])
class OdinSettings : SimplePersistentStateComponent<OdinSettings.Values>(Values()) {
	class Values : BaseState() {
		var serverPath by string("odinls")
	}

	var serverPath: String
		get() = state.serverPath ?: "odinls"
		set(value) {
			state.serverPath = value
		}
}
