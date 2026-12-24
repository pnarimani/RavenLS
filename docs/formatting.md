# Formatting

The formatter lays out a whole file, a selection or what you just typed. It changes spaces, line breaks and indentation, and only a few optional tokens. The defaults follow `base`, `core` and `vendor`; [CONFIG.md](CONFIG.md#formatter) lists the settings.

## What it leaves to you

- line breaks in lists, calls and expressions, unless `line_width` is set
- `a+b` or `a + b`, and `Point{1, 2}` or `Point {1, 2}`
- blank lines between statements, up to the limit
- columns that you aligned, unless `alignment` says otherwise
- everything inside of comments, strings and assembly

## Leaving code alone

Put it between two comments. Without the second one, the rest of the file is left alone.

```odin
// odinls: format off
IDENTITY :: matrix[2, 2]f32{
	1,0,
	0,1,
}
// odinls: format on
```

## Safety

- Before the server answers, it compares the code before and after. A declaration whose meaning could change only gets new spaces, or stays as it is.
- Declarations with syntax errors stay as they are. The others in the file are formatted.
- While typing, a line break and `;` format their line, and `}` its block. Only spaces and indentation change then.
- A selection is extended to whole lines and follows the indentation that the file already has.
