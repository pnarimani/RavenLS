package ravenls

import java.io.File
import java.nio.file.Files
import java.nio.file.InvalidPathException
import java.nio.file.Path

class Surroundings(val project: Path?, val home: Path, val searchPath: String, val isWindows: Boolean, val bundled: Path? = null)

fun locateServer(setting: String, surroundings: Surroundings): Path? {
	val project = surroundings.project
	if (setting.isBlank()) surroundings.bundled?.let(::runnable)?.let { return it }
	val wanted = setting.trim().ifEmpty { "ravenls" }
		.replace("\${workspaceFolder}", project?.toString() ?: ".")
	val isBareName = wanted.none { it == '/' || it == '\\' }
	val candidates = when {
		wanted.startsWith("~/") || wanted.startsWith("~\\") -> listOf("${surroundings.home}/${wanted.drop(2)}")
		isBareName -> surroundings.searchPath.split(File.pathSeparator).filter { isAbsolute(it) }.map { "$it/$wanted" }
		else -> listOf(wanted)
	}
	val endings = if (surroundings.isWindows) listOf("", ".exe") else listOf("")
	val folder = project ?: surroundings.home
	return candidates.asSequence()
		.flatMap { path -> endings.map { path + it } }
		.mapNotNull { program(folder, it) }
		.firstOrNull()
}

private fun runnable(path: Path): Path? {
	if (!Files.isRegularFile(path)) return null
	return path.takeIf { Files.isExecutable(it) || it.toFile().setExecutable(true) }
}

private fun isAbsolute(text: String) = try {
	Path.of(text).isAbsolute
} catch (_: InvalidPathException) {
	false
}

private fun program(folder: Path, text: String): Path? = try {
	folder.resolve(text).normalize().takeIf { Files.isRegularFile(it) && Files.isExecutable(it) }
} catch (_: InvalidPathException) {
	null
}
