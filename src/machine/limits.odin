package machine

LEAST_FOR_CACHES :: 512 << 20
MOST_FOR_CACHES :: 4 << 30

@(private = "file")
SHARE_OF_MEMORY :: 8

@(private = "file")
PACKAGES, FILES, TABLES :: 8, 4, 1

Limits :: struct {
	pressure:        Pressure,
	packages:        int,
	files:           int,
	files_in_search: int,
	tables:          int,
	reading:         int,
	spare:           int,
	programs:        int,
	compilers:       int,
}

limits_for :: proc(total_memory: int, pressure: Pressure) -> (limits: Limits) {
	switch pressure {
	case .Unknown:
		limits = divide(832 << 20)
		limits.files_in_search = 2 * limits.files
		limits.reading, limits.spare = 96 << 20, 64 << 20
		limits.programs, limits.compilers = 2, 4
	case .Plenty:
		caches := clamp(total_memory / SHARE_OF_MEMORY, LEAST_FOR_CACHES, MOST_FOR_CACHES)
		limits = divide(caches)
		limits.files_in_search = 2 * limits.files
		limits.reading, limits.spare = max(96 << 20, caches / 8), 64 << 20
		limits.programs, limits.compilers = 4, 4
	case .Low:
		limits = divide(208 << 20)
		limits.files_in_search = limits.files
		limits.reading, limits.spare = 48 << 20, 8 << 20
		limits.programs, limits.compilers = 2, 1
	case .Critical:
		limits.reading, limits.spare = 24 << 20, 1 << 20
		limits.programs, limits.compilers = 1, 1
	}
	limits.pressure = pressure
	return
}

@(private = "file")
divide :: proc(caches: int) -> Limits {
	part := caches / (PACKAGES + FILES + TABLES)
	return {packages = PACKAGES * part, files = FILES * part, tables = TABLES * part}
}
