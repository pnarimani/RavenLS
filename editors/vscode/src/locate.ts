import { accessSync, chmodSync, constants, statSync } from 'node:fs';
import { delimiter, extname, join, resolve } from 'node:path';

export type Surroundings = {
	workspace: string | undefined;
	home: string;
	searchPath: string;
	isWindows: boolean;
	bundled?: string;
};

export function locateServer(setting: string, surroundings: Surroundings): string | undefined {
	const { workspace, home, searchPath, bundled, isWindows } = surroundings;
	const endings = isWindows ? ['', '.exe'] : [''];
	const withEndings = (path: string) => endings.map((ending) => path + ending);
	if (setting.trim() === '' && bundled !== undefined) {
		const brought = withEndings(bundled).find((path) => makeRunnable(path, isWindows));
		if (brought !== undefined) {
			return brought;
		}
	}
	const wanted = setting.trim() || 'ravenls';
	const expanded = wanted.replace(/^~(?=[\\/])/, () => home).replace('${workspaceFolder}', () => workspace ?? '.');
	const isBareName = !/[\\/]/.test(expanded);
	const candidates = isBareName
		? searchPath.split(delimiter).filter((directory) => directory !== '').map((directory) => join(directory, expanded))
		: [resolve(workspace ?? home, expanded)];
	return candidates.flatMap(withEndings).find((path) => isProgram(path, isWindows));
}

function makeRunnable(path: string, isWindows: boolean): boolean {
	if (isProgram(path, isWindows)) {
		return true;
	}
	try {
		chmodSync(path, 0o755);
	} catch {
		return false;
	}
	return isProgram(path, isWindows);
}

function isProgram(path: string, isWindows: boolean): boolean {
	if (isWindows && !['.exe', '.com'].includes(extname(path).toLowerCase())) {
		return false;
	}
	try {
		accessSync(path, constants.X_OK);
		return statSync(path).isFile();
	} catch {
		return false;
	}
}
