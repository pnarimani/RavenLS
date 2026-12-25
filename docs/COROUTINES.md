# Coroutines

RavenLS finds mistakes in code that uses a coroutine library such as [`co`](https://github.com/pnarimani/odin_coroutine), where a procedure can pause in the middle and may never continue. It works out by itself which procedures can pause, also through several calls and packages. Nothing in your own code has to be marked.

Set [`warn_about_coroutines`](CONFIG.md#editor) to `false` to switch this off.

## What it finds

A warning is almost always a mistake. A hint is worth a look, but can be fine.

| Found | Shown as |
| --- | --- |
| A `defer` that is skipped if the coroutine is stopped while it is paused | Warning |
| A guard, such as `sync.guard`, that stays in effect during a pause | Warning |
| Temporary memory that is used after a pause, when it may already hold something else | Warning |
| `delete` or `free` with the wrong allocator for memory of the coroutine | Warning |
| Memory of the coroutine that is allocated in a loop without an end, so it only grows | Warning |
| A cleanup that gets a pointer to a local variable, which is gone when it runs | Warning |
| A cleanup or `main` that calls something that pauses | Warning |
| Memory of the coroutine that is stored where it can outlive the coroutine | Hint |
| Another coroutine that gets a pointer to a local variable or memory of this one, and may outlive it | Hint |
| A loop without an end that never pauses, so nothing else can run | Hint |

Editors that support it also show where the coroutine can pause.

Calls through procedure values are not followed, so a mistake behind one is not found.

## Supporting a coroutine library

The library marks the one procedure that every pause goes through:

```odin
@(tag="pauses")
pause :: proc() {
	...
}
```

Everything that calls it, directly or not, is known to pause. The files of the library itself are not checked.

These procedures of the marked package are recognized by their names:

| Name | Meaning |
| --- | --- |
| `start` | Starts the procedure given first as a coroutine. A coroutine started with `owner` is expected to end with its owner |
| `on_exit` | Runs the procedure given first when the coroutine ends or is stopped |
| `allocator` | Returns an allocator whose memory is freed when the coroutine ends |
| `update`, `destroy`, `stop_everything` | Run or end coroutines, so their caller is taken to manage them |
