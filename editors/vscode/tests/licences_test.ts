import assert from 'node:assert/strict';
import { test } from 'node:test';
import { collectLicences } from '../licences.ts';

test('every bundled package comes with its licence, once', () => {
	const text = collectLicences(['src/extension.ts', 'node_modules/semver/index.js', 'node_modules/semver/ranges/valid.js', 'node_modules/@types/node/fs.js']);
	assert.equal(text.split('semver 7').length, 2);
	assert.match(text, /The ISC License/);
	assert.match(text, /@types\/node \d/);
	assert.doesNotMatch(text, /typescript/);
});

test('a package without a licence stops the build', () => {
	assert.throws(() => collectLicences(['node_modules/nothing/index.js']), /nothing/);
});
