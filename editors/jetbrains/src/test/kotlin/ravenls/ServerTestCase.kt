package ravenls

import com.intellij.openapi.components.service
import com.intellij.openapi.fileEditor.FileDocumentManager
import com.intellij.openapi.fileEditor.FileEditorManager
import com.intellij.openapi.util.io.FileUtil
import com.intellij.openapi.vfs.LocalFileSystem
import com.intellij.openapi.vfs.VirtualFile
import com.intellij.platform.lsp.api.LspServer
import com.intellij.platform.lsp.api.LspServerManager
import com.intellij.platform.lsp.api.LspServerState
import com.intellij.testFramework.PlatformTestUtil
import com.intellij.testFramework.PsiTestUtil
import com.intellij.testFramework.RunAll
import com.intellij.testFramework.builders.EmptyModuleFixtureBuilder
import com.intellij.testFramework.fixtures.CodeInsightTestFixture
import com.intellij.testFramework.fixtures.IdeaTestFixtureFactory
import com.intellij.testFramework.fixtures.impl.CodeInsightTestFixtureImpl
import com.intellij.testFramework.fixtures.impl.TempDirTestFixtureImpl
import com.intellij.testFramework.UsefulTestCase
import com.intellij.util.ui.UIUtil
import java.nio.file.Files
import java.nio.file.Path

fun chooseNoServer() {
	service<OdinSettings>().loadState(OdinSettings.Values())
	service<OdinSettings>().serverPath = "/no/such/ravenls"
}

abstract class ServerTestCase : UsefulTestCase() {
	protected lateinit var fixture: CodeInsightTestFixture
	protected lateinit var folder: Path

	override fun setUp() {
		super.setUp()
		folder = Files.createTempDirectory("ravenls").toRealPath()
		FileUtil.copyDir(EDITORS.resolve("tests/project").toFile(), folder.resolve("project").toFile())
		val factory = IdeaTestFixtureFactory.getFixtureFactory()
		val builder = factory.createFixtureBuilder("project", folder, true)
		builder.addModule(EmptyModuleFixtureBuilder::class.java)
		fixture = factory.createCodeInsightFixture(builder.fixture, TempDirTestFixtureImpl())
		fixture.setUp()
		(fixture as CodeInsightTestFixtureImpl).canChangeDocumentDuringHighlighting(true)
		for (name in listOf("project", "other")) {
			PsiTestUtil.addContentRoot(fixture.module, file(Files.createDirectories(folder.resolve(name))))
		}
		service<OdinSettings>().serverPath = CANNED
	}

	override fun tearDown() {
		RunAll.runAll(
			{ LspServerManager.getInstance(fixture.project).stopServers(OdinServerProvider::class.java) },
			{ chooseNoServer() },
			{ fixture.tearDown() },
			{ super.tearDown() },
		)
	}

	protected fun write(name: String, text: String = "package health\n\nheal :: proc() {}\n"): Path {
		val path = folder.resolve(name)
		Files.createDirectories(path.parent)
		return Files.writeString(path, text).also(::file)
	}

	protected fun file(path: Path): VirtualFile =
		checkNotNull(LocalFileSystem.getInstance().refreshAndFindFileByNioFile(path)) { "$path does not exist" }

	protected fun open(path: Path): VirtualFile = file(path).also(fixture::openFileInEditor)

	protected fun servers(): List<LspServer> =
		LspServerManager.getInstance(fixture.project).getServersForProvider(OdinServerProvider::class.java).toList()

	protected fun serverFor(file: VirtualFile): LspServer {
		eventually("a running server for $file") {
			servers().any { it.state == LspServerState.Running && it.descriptor.isSupportedFile(file) }
		}
		return servers().single { it.descriptor.isSupportedFile(file) }
	}

	protected fun rootOf(server: LspServer): Path = server.descriptor.roots.single().toNioPath()

	protected fun eventually(what: String, seconds: Int = 60, isDone: () -> Boolean) {
		val end = System.nanoTime() + seconds * 1_000_000_000L
		while (!isDone()) {
			check(System.nanoTime() < end) { "waited $seconds seconds for $what" }
			PlatformTestUtil.dispatchAllInvocationEventsInIdeEventQueue()
			UIUtil.dispatchAllInvocationEvents()
			Thread.sleep(20)
		}
	}

	protected fun giveTime(milliseconds: Long) {
		val end = System.nanoTime() + milliseconds * 1_000_000
		eventually("the time to pass") { System.nanoTime() > end }
	}

	protected fun forgetEdits() {
		FileDocumentManager.getInstance().run { unsavedDocuments.forEach { reloadFromDisk(it) } }
		FileEditorManager.getInstance(fixture.project).run { openFiles.forEach(::closeFile) }
	}

	protected companion object {
		val EDITORS: Path = Path.of(System.getProperty("ravenls.editors"))
		val CANNED: String = System.getProperty("ravenls.canned")
		val REAL: String = System.getProperty("ravenls.real")
	}
}
