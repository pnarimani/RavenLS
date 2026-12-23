package odinls

import com.intellij.openapi.application.runReadActionBlocking
import com.intellij.openapi.components.Service
import com.intellij.openapi.components.service
import com.intellij.openapi.fileEditor.FileEditorManagerEvent
import com.intellij.openapi.fileEditor.FileEditorManagerListener
import com.intellij.openapi.project.Project
import com.intellij.openapi.project.guessProjectDir
import com.intellij.openapi.roots.ProjectFileIndex
import com.intellij.openapi.vfs.VirtualFile
import java.util.concurrent.ConcurrentHashMap

@Service(Service.Level.PROJECT)
class OdinRoots(private val project: Project) {
	private val guests = ConcurrentHashMap<VirtualFile, VirtualFile>()

	@Volatile
	private var recent: VirtualFile? = null

	fun rootOf(file: VirtualFile): VirtualFile? =
		ownRoot(file) ?: guests[file] ?: recent ?: markedRoot(file) ?: project.guessProjectDir()

	fun enter(file: VirtualFile) {
		val own = ownRoot(file)
		if (own != null) {
			recent = own
		} else {
			rootOf(file)?.let { guests.putIfAbsent(file, it) }
		}
	}

	private fun ownRoot(file: VirtualFile) = if (isInContent(file) && !isBelowOdinRoot(file)) markedRoot(file) else null

	private fun isInContent(file: VirtualFile) =
		runReadActionBlocking { ProjectFileIndex.getInstance(project).isInContent(file) }

	class Follower(private val project: Project) : FileEditorManagerListener {
		override fun selectionChanged(event: FileEditorManagerEvent) {
			event.newFile?.takeIf { it.isOdin }?.let(project.service<OdinRoots>()::enter)
		}
	}
}

private fun markedRoot(file: VirtualFile): VirtualFile? =
	foldersAbove(file).find { it.findChild("odinls.json") != null } ?: foldersAbove(file).find { it.findChild(".git") != null }

private fun isBelowOdinRoot(file: VirtualFile): Boolean =
	foldersAbove(file).any { it.findFileByRelativePath("base/runtime")?.isDirectory == true && it.findChild("core")?.isDirectory == true }

private fun foldersAbove(file: VirtualFile) = generateSequence(file.parent) { it.parent }
