package ravenls

import com.intellij.util.io.delete
import junit.framework.TestCase
import java.io.File
import java.nio.file.Files
import java.nio.file.Path

class LocateServerTest : TestCase() {
	private lateinit var home: Path

	override fun setUp() {
		home = Files.createTempDirectory("ravenls")
	}

	override fun tearDown() {
		home.delete(true)
	}

	private fun program(name: String): Path {
		val path = home.resolve(name)
		Files.createDirectories(path.parent)
		Files.createFile(path)
		assertTrue(path.toFile().setExecutable(true))
		return path
	}

	private fun locate(setting: String, vararg searchPath: String, project: Path? = null, bundled: Path? = null) =
		locateServer(setting, Surroundings(project, home, searchPath.joinToString(File.pathSeparator), isWindows = false, bundled))

	fun `test an empty setting means the server that the plugin brings`() {
		val bundled = program("plugin/server/ravenls")
		program("tools/ravenls")
		assertEquals(bundled, locate("", "$home/tools", bundled = bundled))
		assertEquals(bundled, locate("  ", bundled = bundled))
	}

	fun `test a setting wins over the server that the plugin brings`() {
		val bundled = program("plugin/server/ravenls")
		val chosen = program("tools/ravenls")
		assertEquals(chosen, locate("ravenls", "$home/tools", bundled = bundled))
		assertNull(locate("missing", bundled = bundled))
	}

	fun `test without a brought server an empty setting means the path`() {
		val expected = program("tools/ravenls")
		assertEquals(expected, locate("", "$home/tools", bundled = home.resolve("absent")))
	}

	fun `test a brought server that lost its right to run gets it back`() {
		val bundled = program("plugin/server/ravenls")
		assertTrue(bundled.toFile().setExecutable(false))
		assertEquals(bundled, locate("", bundled = bundled))
		assertTrue(Files.isExecutable(bundled))
	}

	fun `test a bare name is searched on the path`() {
		val expected = program("second/ravenls")
		assertEquals(expected, locate("ravenls", "$home/first", "$home/second"))
		assertEquals(expected, locate("  ", "$home/first", "$home/second"))
		assertNull(locate("ravenls", "$home/first"))
	}

	fun `test relative folders on the path are ignored`() {
		assertNull(locate("sh", ".", "", "../../../../../../../../../../bin"))
	}

	fun `test the home folder and full paths are understood`() {
		val expected = program("tools/ravenls")
		assertEquals(expected, locate("~/tools/ravenls"))
		assertEquals(expected, locate(expected.toString()))
	}

	fun `test a relative path starts at the project folder`() {
		val expected = program("work/tools/ravenls")
		assertEquals(expected, locate("tools/ravenls", project = home.resolve("work")))
		assertEquals(expected, locate("./tools/../tools/ravenls", project = home.resolve("work")))
		assertEquals(expected, locate("\${workspaceFolder}/tools/ravenls", project = home.resolve("work")))
		assertNull(locate("tools/ravenls", "$home/work", project = home.resolve("elsewhere")))
	}

	fun `test a relative path without a project starts at the home folder`() {
		val expected = program("tools/ravenls")
		assertEquals(expected, locate("tools/ravenls"))
	}

	fun `test a bare name is never taken from the project folder`() {
		program("ravenls")
		assertNull(locate("ravenls", project = home))
		assertNull(locate("ravenls", ".", "", project = home))
	}

	fun `test folders and files that cannot run are refused`() {
		Files.createFile(home.resolve("notes"))
		assertNull(locate(home.toString()))
		assertNull(locate("~/notes"))
	}

	fun `test windows may leave out the ending`() {
		val expected = program("ravenls.exe")
		assertEquals(expected, locateServer("~/ravenls", Surroundings(null, home, "", isWindows = true)))
	}
}
