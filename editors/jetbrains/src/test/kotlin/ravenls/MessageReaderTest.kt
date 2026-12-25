package ravenls

import junit.framework.TestCase

class MessageReaderTest : TestCase() {
	private val received = mutableListOf<String>()
	private val reader = MessageReader(received::add)

	private fun framed(message: String) = "Content-Length: ${message.toByteArray().size}\r\n\r\n$message".toByteArray()

	fun `test messages arrive whole however the bytes are cut`() {
		val bytes = framed("""{"a":"héllo 𝔘"}""") + framed("{}")
		for (byte in bytes) reader.add(byteArrayOf(byte))
		reader.add(bytes + bytes)
		val expected = listOf("""{"a":"héllo 𝔘"}""", "{}")
		assertEquals(expected + expected + expected, received)
	}

	fun `test a message larger than the buffer arrives whole`() {
		val message = "x".repeat(100_000)
		val bytes = framed(message)
		reader.add(bytes, 0, 10)
		reader.add(bytes, 10, bytes.size - 10)
		assertEquals(listOf(message), received)
	}

	fun `test text that is no message is passed over`() {
		reader.add("hello\r\n\r\n".toByteArray() + framed("{}"))
		assertEquals(listOf("{}"), received)
	}

	fun `test versions are compared by their numbers`() {
		assertTrue(isOlder("0.0.9", "0.1.0"))
		assertTrue(isOlder("0.9", "0.10.0"))
		assertTrue(isOlder("garbage", "0.1.0"))
		assertFalse(isOlder("0.1.0", "0.1.0"))
		assertFalse(isOlder("0.1", "0.1.0"))
		assertFalse(isOlder("1.0.0-dev", "0.1.0"))
	}
}
