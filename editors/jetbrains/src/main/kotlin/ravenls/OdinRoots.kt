package ravenls

import com.intellij.openapi.project.Project
import com.intellij.openapi.vfs.LocalFileSystem
import com.intellij.openapi.vfs.VirtualFile

fun rootOf(project: Project, file: VirtualFile): VirtualFile? =
	file.takeUnless(::isBelowOdinRoot)?.let(::markedRoot) ?: project.basePath?.let(LocalFileSystem.getInstance()::findFileByPath)

private fun markedRoot(file: VirtualFile): VirtualFile? =
	foldersAbove(file).find { it.findChild("ravenls.json5") != null } ?: foldersAbove(file).find { it.findChild(".git") != null }

private fun isBelowOdinRoot(file: VirtualFile): Boolean =
	foldersAbove(file).any { it.findFileByRelativePath("base/runtime")?.isDirectory == true && it.findChild("core")?.isDirectory == true }

private fun foldersAbove(file: VirtualFile) = generateSequence(file.parent) { it.parent }
