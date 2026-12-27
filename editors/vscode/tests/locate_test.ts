import assert from 'node:assert/strict';
import { chmodSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { delimiter, join } from 'node:path';
import { after, test } from 'node:test';
import { locateServer } from '../src/locate.ts';

const folder = mkdtempSync(join(tmpdir(), 'ravenls-locate-'));
const project = join(folder, 'project');
const home = join(folder, 'home');
const tools = join(folder, 'tools');
const bundle = join(folder, 'bundle');
for (const directory of [project, home, tools, bundle]) {
	mkdirSync(directory);
	writeFileSync(join(directory, 'ravenls'), '');
	chmodSync(join(directory, 'ravenls'), 0o755);
}
writeFileSync(join(folder, 'notes.txt'), '');
after(() => rmSync(folder, { recursive: true }));

const surroundings = { workspace: project, home, searchPath: ['/nowhere', tools].join(delimiter), isWindows: false };

test('a bare name is searched on the PATH', () => {
	assert.equal(locateServer('ravenls', surroundings), join(tools, 'ravenls'));
});

test('an empty setting means ravenls on the PATH if the extension brings none', () => {
	assert.equal(locateServer(' ', surroundings), join(tools, 'ravenls'));
	assert.equal(locateServer('', { ...surroundings, bundled: join(folder, 'absent', 'ravenls') }), join(tools, 'ravenls'));
});

test('an empty setting means the server that the extension brings', () => {
	assert.equal(locateServer('', { ...surroundings, bundled: join(bundle, 'ravenls') }), join(bundle, 'ravenls'));
});

test('a setting wins over the server that the extension brings', () => {
	const bundled = join(bundle, 'ravenls');
	assert.equal(locateServer('ravenls', { ...surroundings, bundled }), join(tools, 'ravenls'));
	assert.equal(locateServer('~/ravenls', { ...surroundings, bundled }), join(home, 'ravenls'));
	assert.equal(locateServer('missing', { ...surroundings, bundled }), undefined);
});

test('an absolute path is used as it is', () => {
	assert.equal(locateServer(join(home, 'ravenls'), surroundings), join(home, 'ravenls'));
});

test('a tilde stands for the home folder', () => {
	assert.equal(locateServer('~/ravenls', surroundings), join(home, 'ravenls'));
});

test('a relative path starts at the workspace', () => {
	assert.equal(locateServer('./ravenls', surroundings), join(project, 'ravenls'));
	assert.equal(locateServer('${workspaceFolder}/ravenls', surroundings), join(project, 'ravenls'));
});

test('a missing server, a folder and a file that cannot run are not found', () => {
	assert.equal(locateServer('missing', surroundings), undefined);
	assert.equal(locateServer(folder, surroundings), undefined);
	assert.equal(locateServer(join(folder, 'notes.txt'), surroundings), undefined);
});

test('Windows finds the server without its extension', () => {
	writeFileSync(join(tools, 'server.exe'), '', { mode: 0o755 });
	assert.equal(locateServer('server', { ...surroundings, isWindows: true }), join(tools, 'server.exe'));
	assert.equal(locateServer('server.exe', { ...surroundings, isWindows: true }), join(tools, 'server.exe'));
});
