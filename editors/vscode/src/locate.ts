import { accessSync, constants, statSync } from 'node:fs';
import { delimiter, isAbsolute, join, resolve } from 'node:path';

export type Surroundings = {
	workspace: string | undefined;
	home: string;
	searchPath: string;
	isWindows: boolean;
};

export function locateServer(setting: string, surroundings: Surroundings): string | undefined {
	const { workspace, home, searchPath } = surroundings;
	const wanted = setting.trim() || 'ravenls';
	const expanded = wanted.replace(/^~(?=[\\/])/, () => home).replace('${workspaceFolder}', () => workspace ?? '.');
	const isBareName = !/[\\/]/.test(expanded);
	const candidates = isBareName
		? searchPath.split(delimiter).filter((directory) => directory !== '').map((directory) => join(directory, expanded))
		: [isAbsolute(expanded) ? expanded : resolve(workspace ?? home, expanded)];
	const endings = surroundings.isWindows ? ['', '.exe'] : [''];
	return candidates.flatMap((path) => endings.map((ending) => path + ending)).find(isProgram);
}

function isProgram(path: string): boolean {
	try {
		accessSync(path, constants.X_OK);
		return statSync(path).isFile();
	} catch {
		return false;
	}
}
