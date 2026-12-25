package ravenls

import com.intellij.openapi.project.DumbAware
import com.intellij.openapi.project.Project
import com.intellij.openapi.vfs.VirtualFile
import com.jetbrains.jsonSchema.extension.JsonSchemaFileProvider
import com.jetbrains.jsonSchema.extension.JsonSchemaProviderFactory
import com.jetbrains.jsonSchema.extension.SchemaType

class OdinSettingsSchema : JsonSchemaProviderFactory, DumbAware {
	override fun getProviders(project: Project) = listOf(object : JsonSchemaFileProvider {
		override fun isAvailable(file: VirtualFile) = file.isOdinSettings

		override fun getName() = "RavenLS"

		override fun getSchemaFile() =
			JsonSchemaProviderFactory.getResourceFile(OdinSettingsSchema::class.java, "/schemas/ravenls.schema.json")

		override fun getSchemaType() = SchemaType.embeddedSchema
	})
}
