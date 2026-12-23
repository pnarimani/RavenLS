package odinls

import com.intellij.util.io.delete
import junit.framework.TestCase
import java.io.File
import java.nio.file.Files
import java.nio.file.Path

class LocateServerTest : TestCase() {
	private lateinit var home: Path

	override fun setUp() {
		home = Files.createTempDirectory("odinls")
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

	private fun locate(setting: String, vararg searchPath: String) =
		locateServer(setting, home, searchPath.joinToString(File.pathSeparator), isWindows = false)

	fun `test a bare name is searched on the path`() {
		val expected = program("second/odinls")
		assertEquals(expected, locate("odinls", "$home/first", "$home/second"))
		assertEquals(expected, locate("  ", "$home/first", "$home/second"))
		assertNull(locate("odinls", "$home/first"))
	}

	fun `test relative folders on the path are ignored`() {
		assertNull(locate("sh", ".", "", "../../../../../../../../../../bin"))
	}

	fun `test the home folder and full paths are understood`() {
		val expected = program("tools/odinls")
		assertEquals(expected, locate("~/tools/odinls"))
		assertEquals(expected, locate(expected.toString()))
	}

	fun `test a relative path with folders is refused`() {
		program("tools/odinls")
		assertNull(locate("tools/odinls", home.toString()))
	}

	fun `test folders and files that cannot run are refused`() {
		Files.createFile(home.resolve("notes"))
		assertNull(locate(home.toString()))
		assertNull(locate("~/notes"))
	}

	fun `test windows may leave out the ending`() {
		val expected = program("odinls.exe")
		assertEquals(expected, locateServer("~/odinls", home, "", isWindows = true))
	}
}
