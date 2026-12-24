import assert from 'node:assert/strict';
import { chmodSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { delimiter, join } from 'node:path';
import { after, test } from 'node:test';
import { locateServer } from '../src/locate.ts';

const folder = mkdtempSync(join(tmpdir(), 'odinls-locate-'));
const project = join(folder, 'project');
const home = join(folder, 'home');
const tools = join(folder, 'tools');
for (const directory of [project, home, tools]) {
	mkdirSync(directory);
	writeFileSync(join(directory, 'odinls'), '');
	chmodSync(join(directory, 'odinls'), 0o755);
}
writeFileSync(join(folder, 'notes.txt'), '');
after(() => rmSync(folder, { recursive: true }));

const surroundings = { workspace: project, home, searchPath: ['/nowhere', tools].join(delimiter), isWindows: false };

test('a bare name is searched on the PATH', () => {
	assert.equal(locateServer('odinls', surroundings), join(tools, 'odinls'));
});

test('an empty setting means odinls on the PATH', () => {
	assert.equal(locateServer(' ', surroundings), join(tools, 'odinls'));
});

test('an absolute path is used as it is', () => {
	assert.equal(locateServer(join(home, 'odinls'), surroundings), join(home, 'odinls'));
});

test('a tilde stands for the home folder', () => {
	assert.equal(locateServer('~/odinls', surroundings), join(home, 'odinls'));
});

test('a relative path starts at the workspace', () => {
	assert.equal(locateServer('./odinls', surroundings), join(project, 'odinls'));
	assert.equal(locateServer('${workspaceFolder}/odinls', surroundings), join(project, 'odinls'));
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
