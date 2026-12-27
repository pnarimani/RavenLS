import { accessSync, chmodSync, constants, statSync } from 'node:fs';
import { delimiter, isAbsolute, join, resolve } from 'node:path';

export type Surroundings = {
	workspace: string | undefined;
	home: string;
	searchPath: string;
	isWindows: boolean;
	bundled?: string;
};

export function locateServer(setting: string, surroundings: Surroundings): string | undefined {
	const { workspace, home, searchPath, bundled } = surroundings;
	if (setting.trim() === '' && bundled !== undefined && makeRunnable(bundled)) {
		return bundled;
	}
	const wanted = setting.trim() || 'ravenls';
	const expanded = wanted.replace(/^~(?=[\\/])/, () => home).replace('${workspaceFolder}', () => workspace ?? '.');
	const isBareName = !/[\\/]/.test(expanded);
	const candidates = isBareName
		? searchPath.split(delimiter).filter((directory) => directory !== '').map((directory) => join(directory, expanded))
		: [isAbsolute(expanded) ? expanded : resolve(workspace ?? home, expanded)];
	const endings = surroundings.isWindows ? ['', '.exe'] : [''];
	return candidates.flatMap((path) => endings.map((ending) => path + ending)).find(isProgram);
}

function makeRunnable(path: string): boolean {
	if (isProgram(path)) {
		return true;
	}
	try {
		chmodSync(path, 0o755);
	} catch {
		return false;
	}
	return isProgram(path);
}

function isProgram(path: string): boolean {
	try {
		accessSync(path, constants.X_OK);
		return statSync(path).isFile();
	} catch {
		return false;
	}
}
