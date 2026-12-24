import { readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

export function collectLicences(bundledFiles: string[]): string {
	const names = bundledFiles.map((file) => /^node_modules\/((?:@[^/]+\/)?[^/]+)/.exec(file)?.[1]);
	const packages = [...new Set(names)].filter((name) => name !== undefined).sort();
	return packages.map((name) => {
		const folder = join(import.meta.dirname, 'node_modules', name);
		const licence = readdirSync(folder).find((file) => /^licen[cs]e/i.test(file));
		if (licence === undefined) {
			throw new Error(`${name} has no licence text`);
		}
		const { version } = JSON.parse(readFileSync(join(folder, 'package.json'), 'utf8'));
		return `${name} ${version}\n\n${readFileSync(join(folder, licence), 'utf8').trim()}\n`;
	}).join(`\n${'-'.repeat(80)}\n\n`);
}

if (process.argv[1] === import.meta.filename) {
	const bundle = JSON.parse(readFileSync(join(import.meta.dirname, 'out/bundle.json'), 'utf8'));
	writeFileSync(join(import.meta.dirname, 'dist/THIRD_PARTY_LICENCES.txt'), collectLicences(Object.keys(bundle.inputs)));
}
