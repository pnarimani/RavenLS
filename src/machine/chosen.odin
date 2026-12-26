package machine

PRESSURE_VARIABLE :: "RAVENLS_PRESSURE"

reader_with :: proc(pressure: string) -> Reader {
	reader := THIS
	switch pressure {
	case "plenty":
		reader.read = proc(data: rawptr) -> Reading {return read_with(.Plenty)}
	case "low":
		reader.read = proc(data: rawptr) -> Reading {return read_with(.Low)}
	case "critical":
		reader.read = proc(data: rawptr) -> Reading {return read_with(.Critical)}
	}
	return reader
}

@(private = "file")
read_with :: proc(pressure: Pressure) -> Reading {
	reading := read_this(nil)
	reading.pressure = pressure
	return reading
}
