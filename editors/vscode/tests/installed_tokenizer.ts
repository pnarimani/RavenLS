import { existsSync, readFileSync, realpathSync } from 'node:fs';
import { createRequire } from 'node:module';
import { delimiter, dirname, join } from 'node:path';

export type Token = { startIndex: number; endIndex: number; scopes: string[] };
export type Tokenizer = (text: string) => Token[][];

export function installedApplication(): string | undefined {
	const launcher = (process.env.PATH ?? '').split(delimiter).map((folder) => join(folder, 'code')).find((path) => existsSync(path));
	if (launcher === undefined) {
		return undefined;
	}
	const root = dirname(dirname(realpathSync(launcher)));
	return [root, join(root, 'resources', 'app')].find((folder) => existsSync(join(folder, 'node_modules.asar')));
}

export async function createTokenizer(application: string, grammar: string): Promise<Tokenizer> {
	const archive = readFileSync(join(application, 'node_modules.asar'));
	const oniguruma = load(archive, 'vscode-oniguruma/release/main.js');
	const textmate = load(archive, 'vscode-textmate/release/main.js');
	await oniguruma.loadWASM(readFileSync(join(application, 'node_modules.asar.unpacked', 'vscode-oniguruma', 'release', 'onig.wasm')));
	const registry = new textmate.Registry({
		onigLib: Promise.resolve({
			createOnigScanner: (patterns: string[]) => new oniguruma.OnigScanner(patterns),
			createOnigString: (text: string) => new oniguruma.OnigString(text),
		}),
		loadGrammar: async () => textmate.parseRawGrammar(readFileSync(grammar, 'utf8'), grammar),
	});
	const loaded = await registry.loadGrammar('source.odin');
	return (text) => {
		let state = textmate.INITIAL;
		return text.split('\n').map((line) => {
			const result = loaded.tokenizeLine(line, state);
			state = result.ruleStack;
			return result.tokens;
		});
	};
}

function load(archive: Buffer, path: string): any {
	const header = JSON.parse(archive.toString('utf8', 16, 16 + archive.readUInt32LE(12)));
	const entry = path.split('/').reduce((folder, name) => folder.files[name], header);
	const start = 8 + archive.readUInt32LE(4) + Number(entry.offset);
	const module = { exports: {} };
	new Function('module', 'exports', 'require', archive.toString('utf8', start, start + entry.size))(module, module.exports, createRequire(import.meta.url));
	return module.exports;
}
