package odinls

import java.io.File
import java.nio.file.Files
import java.nio.file.InvalidPathException
import java.nio.file.Path

fun locateServer(setting: String, home: Path, searchPath: String, isWindows: Boolean): Path? {
	val wanted = setting.trim().ifEmpty { "odinls" }
	val candidates = when {
		wanted.startsWith("~/") || wanted.startsWith("~\\") -> listOf("$home/${wanted.drop(2)}")
		wanted.none { it == '/' || it == '\\' } -> searchPath.split(File.pathSeparator).map { "$it/$wanted" }
		else -> listOf(wanted)
	}
	val endings = if (isWindows) listOf("", ".exe") else listOf("")
	return candidates.asSequence()
		.flatMap { path -> endings.map { path + it } }
		.mapNotNull(::program)
		.firstOrNull()
}

private fun program(text: String): Path? = try {
	Path.of(text).takeIf { it.isAbsolute && Files.isRegularFile(it) && Files.isExecutable(it) }
} catch (_: InvalidPathException) {
	null
}
