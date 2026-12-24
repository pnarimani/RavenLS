# Formatting

The formatter lays out a whole file, a selection or what was just typed. It changes the blanks, line breaks and indentation between the words, and only a few optional tokens. It is configured with `format` in [odinls.json](../README.md#odinlsjson):

```json
{
	"format": {
		"line_width": 120,
		"max_blank_lines": 1
	}
}
```

## Settings
The defaults follow `base`, `core` and `vendor`, and change 1.5 % of their lines. The settings for tab size and spaces in the editor are ignored, so that everybody in a project gets the same result.

| Setting in `format` | Values | Default |
| --- | --- | --- |
| `indentation` | `tabs` or `spaces` | `tabs` |
| `tab_width` | 1 to 16: the spaces per level, and the width of a tab when columns are aligned | 4 |
| `max_blank_lines` | 0 to 100 blank lines in a row | 2 |
| `line_width` | 20 to 1000, or 0 for no limit. Longer lines put each element of their widest list on its own line, and names that share a type stay together. Comments at the end do not count, and lines without a list and rows of tables stay whole | 0 |
| `alignment` | `keep` keeps columns that are aligned and moves them together. `always` aligns constants, fields, values and comments in every group. `never` removes alignment | `keep` |
| `braces` | `attached` moves `{` and `else` up to their statement, except below a `where` clause and in columns of one-line branches. `keep` leaves them | `attached` |
| `semicolons` | `remove` removes the ones that a line break replaces, or `keep` | `remove` |
| `trailing_commas` | `add` adds a comma after the last element if the closing bracket has its own line, or `keep` | `add` |
| `sort_imports` | `true` sorts imports by path. Blank lines, comments on their own line and attributes separate groups | `false` |

A line that goes on with an expression after an operator, a comma or an assignment gets one level more if it is indented like the line it continues. Deeper indentation stays.

What the formatter leaves to you:
- line breaks in lists, calls and expressions
- `a+b` or `a + b`, and the same for other arithmetic, ranges, slices and `=` in arguments, literals and enum values
- `Point{1, 2}` or `Point {1, 2}`
- blank lines between statements up to the limit
- numbers that are aligned on the right, assignments whose operators start or end in one column, and blanks behind a bracket that line up with the bracket of the next line
- the space before a comment at the end of a line
- everything inside of comments, strings and assembly
- a comment over several lines that starts at the margin

To leave code alone, put it between two comments. Without the second one, the rest of the file is left alone:

```odin
// odinls: format off
IDENTITY :: matrix[2, 2]f32{
	1,0,
	0,1,
}
// odinls: format on
```

- Declarations with syntax errors stay as they are. The others in the file are formatted.
- A selection is extended to whole lines. Selections and typed lines follow the indentation that the file already has, even if the project wants another one.
- While typing, a line break and `;` format their line, and `}` its block. Only spaces and indentation change then. As long as nothing follows in the block, a line break also keeps blanks that line something up with lines still to come, as before `=`, a comment or a type.
- Before the server answers, it compares the words and comments of both versions, and the trees wherever a semicolon, comma or line break changed. If something differs, only spaces are changed in the declaration concerned. If that is not enough, the declaration stays as it is, and the others are formatted as usual.
