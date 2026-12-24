import assert from 'node:assert/strict';
import { join } from 'node:path';
import { test } from 'node:test';
import { createTokenizer, installedApplication, type Token } from './installed_tokenizer.ts';

const application = installedApplication();
const skip = application === undefined && 'VS Code is not installed, and its tokenizer is what colours the code';
const tokenize = application === undefined ? undefined : await createTokenizer(application, join(import.meta.dirname, '..', 'syntaxes', 'odin.tmLanguage.json'));

const isType = (token: Token) => token.scopes.some((scope) => scope.startsWith('entity.name.type') || scope.startsWith('support.type'));

function expectTypes(marked: string): void {
	const code = marked.replace(/[«»]/g, '');
	const lines = code.split('\n');
	const actual = tokenize!(code).map((tokens, line) => {
		const text = lines[line]!;
		const runs: [number, number][] = [];
		for (const token of tokens.filter(isType)) {
			const last = runs.at(-1);
			if (last !== undefined && last[1] === token.startIndex) {
				last[1] = token.endIndex;
			} else {
				runs.push([token.startIndex, token.endIndex]);
			}
		}
		return runs.reduceRight((marked, [start, end]) => `${marked.slice(0, start)}«${marked.slice(start, end)}»${marked.slice(end)}`, text);
	});
	assert.equal(actual.join('\n'), marked);
}

test('types are coloured where a program uses them', { skip }, () => {
	expectTypes(`
package spatial

import "core:dynlib"

«Status» :: enum «i32» {Success, Failure}
«Context» :: distinct «rawptr»
«Hrtf» :: distinct «rawptr»
«Binaural_Effect» :: distinct «rawptr»
«Context_Settings» :: struct {version: «u32»}
«Audio_Buffer» :: struct {channels: «i32»}

«Api» :: struct {
	ContextCreate:       proc "c" (settings: ^«Context_Settings», ctx: ^«Context») -> «Status»,
	BinauralEffectApply: proc "c" (effect: «Binaural_Effect», input, output: ^«Audio_Buffer») -> «Status»,
	__handle:            dynlib.«Library»,
}

«Spatial» :: struct {
	api:         «Api»,
	ctx:         «Context»,
	effects:     []«Binaural_Effect», // one per slot
	left, right: []«f32»,
}

init :: proc(s: ^«Spatial», rate, frame, slots: «int», library := "") -> «bool» {
	s^ = {}
	path := library
	count, loaded := dynlib.initialize_symbols(&s.api, path, "ipl")
	return loaded && count > 0
}
`);
});

test('every way to write a type is coloured', { skip }, () => {
	expectTypes(`
«Alias» :: distinct «Handle»
«Set» :: bit_set[«Flag»; «u16»]
«Maybe» :: union($«T»: «typeid») #no_nil {^«Node», []«Leaf», os.«Handle», «Missing»}
«Callback» :: #type proc(«Event», ^«Window») -> («Result», «bool»)
«Visitor» :: #type proc "c" (user: «rawptr») -> «Error»

«Node» :: struct($«T»: «typeid», $«N»: «int») {
	next:      ^«Node»(T, N),
	items:     [dynamic]«Item»,
	fixed:     [N]$«E»,
	many:      [^]«u8»,
	rows:      [ROWS * 2][]«Row»,
	table:     map[«Key»]«Value»,
	nested:    map[«string»]map[rt.«Kind»]^«Entry»,
	soa:       #soa[]«Particle»,
	simd:      #simd[4]«f32»,
	grid:      matrix[2, 2]«Real»,
	using base: «Base»,
	flags:     bit_set[rt.«Flag»],
	call:      proc(«Alpha», «Beta»),
}

sum :: proc(values: ..«Number», out: ^«Number», sorter: proc(a, b: «Number») -> «bool») -> (total: «Number», ok: «bool») {
	count: «Counter»
	x : «Vec» = {}
	for i: «Index» = 0; i < 3; i += 1 {
	}
	raw := cast(^«Header»)out
	bytes := transmute([]«u8»)text
	all := make([]«Entry», 8)
	table := make(map[«Key»]«Value»)
	list := [dynamic]«Item»{}
	buffer := [4]«Color»{}
	pointer := (^«Header»)(raw)
	switch v in event {
	case ^«Key_Event»:
	case []«Byte»:
	}
}
`);
});

test('nothing that is not a type is coloured as one', { skip }, () => {
	expectTypes(`
LIMIT :: 8
Vector :: other.thing
step :: proc() {
	part := data[low:high]
	tail := data[low:]
	head := data[:high]
	middle := items[offset + 1 : len(items) - 1]
	last := items[max(0, i):]
	outer: for value in part {
		inner: if value > 0 {
			break inner
		}
		again: switch value {
		case LIMIT: run(value)
		case first, second: run(value)
		case .Red: run(value)
		case 1 ..< limit: run(value)
		}
		block: {
			break outer
		}
		unrolled: #partial switch value {}
	}
	chosen := ready ? first : second
	other := f(x, ready ? first : second)
	p^ = q^
	p^.field = items[i]^
	mixed := a ~ b
	draw(position = start, size = end)
	settings := Settings{width = wide, height = high}
	table := [Direction]«int»{.Up = up, .Down = down}
	name := value
	NAME :: value
	x = y if a[i] else z
	y = items[i] or_else fallback
	s := "a: Type, ^Name, []Name -> Name" // x: Name
	/* ^Name */
	bits: type_of(value)
	element: intrinsics.type_elem_type(T)
	self->Release()
	vtable->QueryInterface(self)
}
`);
});
