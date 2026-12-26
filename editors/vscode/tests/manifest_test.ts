import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

const manifest = JSON.parse(readFileSync(join(import.meta.dirname, '..', 'package.json'), 'utf8'));

test('breakpoints can be set in Odin files', () => {
	assert.deepEqual(manifest.contributes.breakpoints, [{ language: 'odin' }]);
});

test('only the server completes Odin, not the words of a file', () => {
	assert.equal(manifest.contributes.configurationDefaults['[odin]']['editor.wordBasedSuggestions'], 'off');
});
