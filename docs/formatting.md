# Formatting

The formatter lays out a whole file, a selection or what you just typed. It changes spaces, line breaks and indentation, and only a few optional tokens. The defaults follow `base`, `core` and `vendor`; [CONFIG.md](CONFIG.md#formatter) lists the settings.

## What it leaves to you

- line breaks in lists, calls and expressions, unless `line_width` is set
- `a+b` or `a + b`, and `Point{1, 2}` or `Point {1, 2}`
- blank lines between statements, up to the limit, unless `blank_lines_after_control_flow` asks for more
- columns that you aligned, unless `alignment` says otherwise
- everything inside of comments, strings and assembly

## Blank lines after control flow

With `blank_lines_after_control_flow`, blank lines separate `if`, `for`, `switch`, `when` and `defer` from the statement after them.

```odin
defer close(file)
defer delete(buffer)

for line in lines {
	use(line)
}

finish()
```

- `else` belongs to its `if`, and `defer` statements in a row stay together.
- A comment on a line of its own goes below the blank line.
- Nothing is added before `}` or `case`, between statements on one line, or while typing.

## Leaving code alone

Put it between two comments. Without the second one, the rest of the file is left alone.

```odin
// ravenls: format off
IDENTITY :: matrix[2, 2]f32{
	1,0,
	0,1,
}
// ravenls: format on
```

## Safety

- Before the server answers, it compares the code before and after. A declaration whose meaning could change only gets new spaces, or stays as it is.
- Declarations with syntax errors stay as they are. The others in the file are formatted.
- While typing, a line break and `;` format their line, and `}` its block. Only spaces and indentation change then.
- A selection is extended to whole lines and follows the indentation that the file already has.
