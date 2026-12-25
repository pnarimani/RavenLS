package ravenls

import com.google.gson.JsonParseException
import com.google.gson.JsonParser
import com.intellij.execution.configurations.GeneralCommandLine
import com.intellij.execution.process.OSProcessHandler
import com.intellij.execution.process.ProcessEvent
import com.intellij.execution.process.ProcessListener
import com.intellij.execution.process.ProcessOutputType
import com.intellij.openapi.util.Key
import com.intellij.util.io.BaseOutputReader
import java.io.FilterOutputStream
import java.io.OutputStream

class TracedProcess(commandLine: GeneralCommandLine, private val trace: Trace, print: (String) -> Unit) :
	OSProcessHandler(commandLine) {
	private val sent = MessageReader { print("-> ${describe(it)}") }
	private val received = MessageReader { print("<- ${describe(it)}") }

	private val input by lazy {
		object : FilterOutputStream(super.getProcessInput()) {
			override fun write(byte: Int) = write(byteArrayOf(byte.toByte()), 0, 1)

			override fun write(bytes: ByteArray, offset: Int, length: Int) {
				sent.add(bytes, offset, length)
				out.write(bytes, offset, length)
			}
		}
	}

	init {
		addProcessListener(object : ProcessListener {
			override fun onTextAvailable(event: ProcessEvent, outputType: Key<*>) {
				if (ProcessOutputType.isStdout(outputType)) received.add(event.text.toByteArray())
			}
		})
	}

	override fun getProcessInput(): OutputStream = input

	override fun readerOptions() = object : BaseOutputReader.Options() {
		override fun policy() = BaseOutputReader.Options.forMostlySilentProcess().policy()

		override fun splitToLines() = false
	}

	private fun describe(message: String): String {
		if (trace == Trace.VERBOSE) return message
		return try {
			val parts = JsonParser.parseString(message).asJsonObject
			listOfNotNull(parts.get("method")?.asString ?: "response", parts.get("id")?.toString()).joinToString(" ")
		} catch (_: JsonParseException) {
			message
		}
	}
}

class MessageReader(private val receive: (String) -> Unit) {
	private var buffer = ByteArray(4096)
	private var size = 0
	private var length: Int? = null

	@Synchronized
	fun add(bytes: ByteArray, offset: Int = 0, count: Int = bytes.size) {
		if (size + count > buffer.size) buffer = buffer.copyOf(maxOf(size + count, buffer.size * 2))
		bytes.copyInto(buffer, size, offset, offset + count)
		size += count
		var start = 0
		while (true) {
			val expected = length
			if (expected == null) {
				val end = endOfHeader(start) ?: break
				length = contentLength(String(buffer, start, end - start, Charsets.US_ASCII))
				start = end + HEADER_END.length
			} else {
				if (size - start < expected) break
				receive(String(buffer, start, expected, Charsets.UTF_8))
				start += expected
				length = null
			}
		}
		buffer.copyInto(buffer, 0, start, size)
		size -= start
	}

	private fun endOfHeader(from: Int): Int? =
		(from..size - HEADER_END.length).firstOrNull { at -> HEADER_END.indices.all { buffer[at + it] == HEADER_END[it].code.toByte() } }

	private fun contentLength(header: String): Int? =
		header.lines().firstNotNullOfOrNull { it.substringAfter("Content-Length:", "").trim().toIntOrNull() }

	private companion object {
		const val HEADER_END = "\r\n\r\n"
	}
}
