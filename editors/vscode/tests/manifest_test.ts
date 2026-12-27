import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

const manifest = JSON.parse(readFileSync(join(import.meta.dirname, '..', 'package.json'), 'utf8'));

test('breakpoints can be set in Odin files', () => {
	assert.deepEqual(manifest.contributes.breakpoints, [{ language: 'odin' }]);
});

test('the marketplace gets an icon, a licence and the source', () => {
	assert.equal(manifest.private, undefined);
	assert.equal(manifest.license, 'Zlib');
	assert.equal(manifest.icon, 'icon.png');
	assert.equal(manifest.repository.url, 'https://github.com/pnarimani/RavenLS.git');
});

test('the server that comes with the extension is used unless another is chosen', () => {
	assert.equal(manifest.contributes.configuration.properties['ravenls.server.path'].default, '');
});

test('only the server completes Odin, not the words of a file', () => {
	assert.equal(manifest.contributes.configurationDefaults['[odin]']['editor.wordBasedSuggestions'], 'off');
});
