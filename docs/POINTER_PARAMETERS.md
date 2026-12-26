# Pointer parameters that are only read

Odin passes large values by reference on its own, so a parameter does not need to be a pointer just to avoid a copy. RavenLS warns about a parameter such as `player: ^Player` if the procedure only reads what it points to:

```
game/hud.odin:12:12: warning: 'player' is only read, so it can be passed as 'Player'
```

Set [`warn_readonly_pointers`](CONFIG.md#editor) to `false` to switch this off.

Editors show the warning in open files. [`ravenls check`](CHECK.md) finds it in the whole project.

## When the pointer is needed

A parameter is not reported if the procedure

- writes to the value: `player^ = {}`, `player.health += 1`, `player.inventory[0] = item`,
- takes an address inside of it: `&player.health`, `for &item in player.inventory`, `switch &v in player.shape`, or slicing a fixed array,
- uses the pointer itself: passes, returns, stores or copies `player`, compares it with `nil`, or calls through it with `->`.

Writing to something that the value only points to, such as `node.next.value = 1` or an element of a slice, needs no pointer.

## When nothing is reported

- The procedure is used as a value, such as a callback, so its signature is given.
- The signature is fixed from outside: foreign procedures, `"c"` and other conventions, and attributes such as `@(export)` or `@(test)`.
- Another variant of the procedure, in a `when` branch or a file for another platform, needs the pointer or is not written out as a procedure.
- The type cannot be passed by value usefully: `rawptr`, `[^]T`, `^$T`, structs without fields and `#no_copy` structs.
- The parameter has a default value or `using`, or the code is in a library.
- Something is unknown, such as a name or a type in half-typed code.

## What the warning does not see

A value that is passed by value is not guaranteed to show changes that happen during the call. The warning does not look for them. A procedure like this one is reported, but needs its pointer:

```odin
wait_for_signal :: proc(signal: ^Signal) -> bool {
	times_fired := signal.times_fired
	pause()
	return signal.times_fired != times_fired
}
```

Taking the address of what has to stay up to date, such as `times_fired := &signal.times_fired`, says that the pointer is needed.

## Quick fix

**Pass 'player' by value** changes `player: ^Player` to `player: Player` and `player^` to `player`, and changes every call: `&hero` becomes `hero`, and a pointer `enemy` becomes `enemy^`.

It is refused, with a reason, if

- a call passes `nil`, the address of a map entry, or an argument that is not a pointer to exactly this type,
- a call cannot be resolved, or another overload of a group would be picked,
- the procedure writes through any pointer or to a global, because that could be the argument.

Check two things yourself before you apply it:

- What procedures that are called from here change is not detected.
- A call that passes `enemy^` crashes if `enemy` is `nil`, even where the procedure did not read the parameter before.
