import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

const extension = join(import.meta.dirname, '..');
const repository = join(extension, '../..');
const schema = JSON.parse(readFileSync(join(extension, 'schemas/odinls.schema.json'), 'utf8'));

function settingsOfTheServer(): string[] {
	const source = readFileSync(join(repository, 'src/workspace/settings.odin'), 'utf8');
	const fields = /Config_File :: struct \{([^}]*)\}/.exec(source)?.[1] ?? '';
	return fields.split('\n').filter((line) => line.trim() !== '').map((line) => {
		return /json:"([^",]+)/.exec(line)?.[1] ?? line.trim().split(':')[0] ?? '';
	});
}

test('the schema describes exactly the settings that the server reads', () => {
	assert.ok(settingsOfTheServer().length > 0);
	assert.deepEqual(Object.keys(schema.properties).sort(), settingsOfTheServer().sort());
	for (const [name, setting] of Object.entries<{ description?: string }>(schema.properties)) {
		assert.ok(setting.description, `${name} has no description`);
	}
});

test('the README explains every setting', () => {
	const readme = readFileSync(join(repository, 'README.md'), 'utf8');
	const manifest = JSON.parse(readFileSync(join(extension, 'package.json'), 'utf8'));
	for (const name of [...settingsOfTheServer(), ...Object.keys(manifest.contributes.configuration.properties)]) {
		assert.ok(readme.includes(`| \`${name}\` |`), `${name} is missing`);
	}
});
