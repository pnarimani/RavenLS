# Pointer parameters that are only read

A parameter that is passed by value cannot be written, so it says that the procedure only reads it, like `const` in C++. RavenLS warns about a parameter such as `player: ^Player` that could be passed like that:

```
game/hud.odin:12:12: warning: 'player' is only read, so it can be passed as 'Player'
```

The rule is that a warning appears only if its [quick fix](#quick-fix) works and cannot change what the program does. If RavenLS is not sure, it says nothing.

Set [`warn_readonly_pointers`](CONFIG.md#editor) to `false` to switch this off.

Editors show the warning in open files. [`ravenls check`](CHECK.md) finds it in the whole project.

## The rules

The examples use `Player :: struct {health: int}`.

### 1. The procedure only reads the value

```odin
health_of :: proc(p: ^Player) -> int { return p.health }           // warning
heal      :: proc(p: ^Player) { p.health += 1 }                    // nothing: writes it
keep      :: proc(p: ^Player) { current = p }                      // nothing: uses the pointer
address   :: proc(p: ^Player) -> int { h := &p.health; return h^ } // nothing: takes an address
```

Passing, returning, storing or comparing the pointer all count as using it. So do `&p.health`, `for &item in p.inventory`, `switch &v in p.shape` and slicing a fixed array.

A part of the value that becomes an `any` keeps the pointer too, as in `return p.health` from a procedure that returns `any`, because an `any` refers to the original. Printing with `core:fmt` or `core:log` is fine.

### 2. Nothing can change the value while it is still read

A value parameter keeps what it held at the call. A pointer shows every later write. RavenLS follows each procedure that is called before a read, and each one that those call.

```odin
a :: proc(p: ^Player) -> int {
	bonus := bonus_of(3)    // only computes a number
	return p.health + bonus // warning
}

b :: proc(p: ^Player) -> int {
	fire()                  // writes a global
	return p.health         // nothing
}

c :: proc(p: ^Player, callback: proc()) -> int {
	callback()              // could do anything
	return p.health         // nothing
}

d :: proc(p: ^Player, other: ^Player) -> int {
	other.health = 0
	return p.health         // warning only if every call shows two separate variables
}

e :: proc(p: ^Player) -> int {
	health := p.health      // read before anything changes
	fire()
	return health           // warning
}
```

These count as changes: writing a global, writing through a pointer, slice or map that the procedure did not make itself, calling a procedure value or a foreign procedure, waiting for a thread, pausing a coroutine, and intrinsics such as atomics. The body of a range loop or a type switch over `p` must not change anything that could be `p`.

These do not: writing locals and memory that the procedure makes with `make` or `new`, filling a local array, map or `strings.Builder`, setting `context`, and what `core:fmt` and `core:log` print.

Separate variables are written as `&hero` and `&villain`. `&team[0]` and `&team[1]`, or a pointer in a variable, do not count.

### 3. Every call can be rewritten

`&hero` becomes `hero`, and a pointer `enemy` becomes `enemy^`, which crashes if `enemy` is `nil`. So a pointer is only accepted if the procedure always reads the parameter before it does anything else.

```odin
health_of(&hero)             // becomes health_of(hero)
health_of(enemy)             // becomes health_of(enemy^)
log_if_verbose(enemy)        // nothing: it may never read enemy
health_of(&players[name])    // nothing: a map entry may be nil
health_of(nil)               // nothing
show(&hero, level_up(&hero)) // nothing: another argument changes hero
```

The argument can be a pointer to a struct that holds the type with `using`. A call that another overload of a group would take afterwards is also left alone.

### 4. The signature can change

Nothing is reported if

- the procedure is used as a value, such as a callback,
- it is foreign, uses `"c"` or another convention, or has an attribute such as `@(export)` or `@(test)`,
- another variant of it, in a `when` branch or a file for another platform, needs the pointer,
- the parameter has a default value or `using`, or the code is in a library,
- the type cannot be passed by value usefully: `rawptr`, `[^]T`, `^$T`, structs without fields and `#no_copy` structs,
- something is unknown, such as a name or a type in half-typed code, or a file that names the procedure has a syntax error.

### 5. A large value is only reported if nothing is written

Odin passes a parameter over 16 bytes without a copy when the called procedure writes nothing. Otherwise the caller may copy it onto its stack, so types over 16 KB are only reported for procedures that write and call nothing.

## What it assumes

- Every call is in this workspace.
- No thread writes the data without synchronisation.
- Allocators, loggers and custom formatters leave your data alone.
- Procedures that are called do the same on every target. A procedure in a `when` branch or a file for one platform counts as a change.

## Quick fix

**Pass 'player' by value** changes `player: ^Player` to `player: Player` and `player^` to `player`, and changes every call as in rule 3. It is offered wherever the warning is.
