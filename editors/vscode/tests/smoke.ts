import { execFileSync } from 'node:child_process';
import { appendFileSync, existsSync, readdirSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { join, relative } from 'node:path';
import * as vscode from 'vscode';
import type { Extension } from '../src/extension';
import type { Server } from '../src/server';

type Feature = {
	check: string;
	landed: boolean;
	file: string;
	at: string;
	type?: string;
	select?: number;
	to?: string;
	title?: string;
	expect: string;
};

type Place = {
	document: vscode.TextDocument;
	position: vscode.Position;
	client: Server;
};

const project = realpathSync(process.env.RAVENLS_PROJECT!);
const areAnswersCanned = process.env.RAVENLS_ANSWERS === 'canned';
const patienceMs = 15_000;

export async function run(): Promise<void> {
	let failures = 0;
	const attempt = async (name: string, check: () => Promise<void>) => {
		try {
			await check();
			report(`ok       ${name}`);
		} catch (problem) {
			failures += 1;
			report(`FAILED   ${name}\n${problem instanceof Error ? problem.stack : problem}`);
		}
	};

	if (process.env.RAVENLS_ANSWERS === 'untrusted') {
		await attempt('no server in a folder that is not trusted', checkUntrustedFolder);
		report(failures === 0 ? 'passed' : 'failed');
		return;
	}

	const features: Feature[] = JSON.parse(readFileSync(process.env.RAVENLS_FEATURES!, 'utf8'));
	for (const feature of features) {
		if (feature.landed || areAnswersCanned) {
			await attempt(feature.check, () => checkFeature(feature));
			await forgetEdits();
		} else {
			report(`pending  ${feature.check}`);
		}
	}
	if (areAnswersCanned) {
		for (const [name, check] of Object.entries(extensionChecks)) {
			await attempt(name, check);
			await forgetEdits();
		}
		await attempt('a silent program at the end', async () => {
			writeFileSync(join(process.env.RAVENLS_LIBRARIES!, 'left-running'), String(await startSilentProgram()));
		});
	}
	if (!areAnswersCanned) {
		for (const [name, check] of Object.entries(serverChecks)) {
			await attempt(name, check);
			await forgetEdits();
		}
	}
	report(failures === 0 ? 'passed' : 'failed');
}

function report(line: string): void {
	appendFileSync(process.env.RAVENLS_REPORT!, line + '\n');
}

async function checkFeature(feature: Feature): Promise<void> {
	if (feature.check === 'settings problem') {
		return checkSettingsProblem(feature);
	}
	const document = await open(feature.file);
	const client = await runningClient();
	const start = document.getText().indexOf(feature.at.replace('|', ''));
	ensure(start >= 0, `${feature.file} does not contain ${feature.at}`);
	const offset = start + feature.at.indexOf('|');
	const typed = feature.type ?? '';
	if (typed !== '') {
		await type(document, offset, typed);
	}
	const place = { document, client, position: document.positionAt(offset + typed.length) };
	const check = featureChecks[feature.check];
	ensure(check !== undefined, `there is no check called ${feature.check}`);
	await check(feature, place);
}

const featureChecks: Record<string, (feature: Feature, place: Place) => Promise<void>> = {
	'diagnostics': async (feature, { document }) => {
		const messages = () => vscode.languages.getDiagnostics(document.uri).map(({ message }) => message).join('\n');
		await eventually(messages, feature.expect);
		await forgetEdits();
		await until(() => messages() === '', 'the diagnostic stays after the text is correct again');
	},

	'inactive code': async (feature, place) => {
		await featureChecks['diagnostics']!(feature, place);
	},

	'semantic tokens': async (feature, { document, position }) => {
		await eventually(async () => {
			const legend = await ask<vscode.SemanticTokensLegend>('vscode.provideDocumentSemanticTokensLegend', document.uri);
			const tokens = await ask<vscode.SemanticTokens>('vscode.provideDocumentSemanticTokens', document.uri);
			let line = 0;
			let character = 0;
			for (let at = 0; at < tokens.data.length; at += 5) {
				line += tokens.data[at]!;
				character = tokens.data[at] === 0 ? character + tokens.data[at + 1]! : tokens.data[at + 1]!;
				if (line === position.line && character <= position.character && position.character < character + tokens.data[at + 2]!) {
					return legend.tokenTypes[tokens.data[at + 3]!] ?? '';
				}
			}
			return '';
		}, feature.expect);
	},

	'inlay hints': async (feature, { document }) => {
		await eventually(async () => {
			const everything = new vscode.Range(new vscode.Position(0, 0), document.lineAt(document.lineCount - 1).range.end);
			const hints = await ask<vscode.InlayHint[]>('vscode.executeInlayHintProvider', document.uri, everything);
			return hints.map(({ label }) => typeof label === 'string' ? label : label.map((part) => part.value).join('')).join('\n');
		}, feature.expect);
	},

	'definition': async (feature, { document, position }) => {
		await eventually(async () => {
			const found = await ask<(vscode.Location | vscode.LocationLink)[]>('vscode.executeDefinitionProvider', document.uri, position);
			return describeLines(found);
		}, feature.expect);
	},

	'references': async (feature, { document, position }) => {
		await eventually(async () => {
			return describeLines(await ask<vscode.Location[]>('vscode.executeReferenceProvider', document.uri, position));
		}, feature.expect);
	},

	'hover': async (feature, { document, position }) => {
		await eventually(async () => {
			const hovers = await ask<vscode.Hover[]>('vscode.executeHoverProvider', document.uri, position);
			return hovers.flatMap(({ contents }) => contents).map((content) => typeof content === 'string' ? content : content.value).join('\n');
		}, feature.expect);
	},

	'completion': async (feature, { document, position, client }) => {
		await eventually(async () => {
			const parameters = client.code2ProtocolConverter.asTextDocumentPositionParams(document, position);
			const fromServer = await client.sendRequest<{ items: { label: string }[] }>('textDocument/completion', parameters);
			const shown = await ask<vscode.CompletionList>('vscode.executeCompletionItemProvider', document.uri, position);
			const labels = shown.items.map(({ label }) => typeof label === 'string' ? label : label.label);
			return fromServer.items.map(({ label }) => label).filter((label) => labels.includes(label)).join('\n');
		}, feature.expect);
	},

	'rename': async (feature, { document, position }) => {
		await eventually(async () => {
			const edit = await vscode.commands.executeCommand<vscode.WorkspaceEdit>('vscode.executeDocumentRenameProvider', document.uri, position, feature.to);
			await vscode.workspace.applyEdit(edit);
			return projectDocuments().map((changed) => changed.getText()).join('\n');
		}, feature.expect);
	},

	'formatting': async (feature, { document }) => {
		await eventually(async () => {
			await vscode.commands.executeCommand('editor.action.formatDocument');
			return document.getText();
		}, feature.expect);
	},

	'collection': async (feature, { document, position }) => {
		const path = join(project, 'ravenls.json');
		const before = readFileSync(path, 'utf8');
		const messages = () => vscode.languages.getDiagnostics(document.uri).map(({ message }) => message).join('\n');
		await eventually(messages, 'Unknown library collection');
		await eventually(async () => {
			const actions = await ask<vscode.CodeAction[]>('vscode.executeCodeActionProvider', document.uri, new vscode.Range(position, position));
			const command = actions.find(({ title }) => title === feature.title)?.command;
			if (command !== undefined) {
				await vscode.commands.executeCommand(command.command, ...command.arguments ?? []);
			}
			return readFileSync(path, 'utf8');
		}, feature.expect);
		await until(() => messages() === '', 'the error stays after the collection is added');
		writeFileSync(path, before);
	},

	'refactoring': async (feature, { document, position }) => {
		const before = document.getText();
		await eventually(async () => {
			if (document.getText() === before) {
				const refactor = vscode.CodeActionKind.Refactor.value;
				const actions = await ask<vscode.CodeAction[]>('vscode.executeCodeActionProvider', document.uri, new vscode.Range(position, position), refactor, 10);
				const edit = actions.find(({ title }) => title === feature.title)?.edit;
				if (edit !== undefined) {
					await vscode.workspace.applyEdit(edit);
				}
			}
			return document.getText();
		}, feature.expect);
	},

	'rewrite': async (feature, { document, position }) => {
		await eventually(async () => {
			const actions = await ask<vscode.CodeAction[]>('vscode.executeCodeActionProvider', document.uri, new vscode.Range(position, position));
			const action = actions.find(({ title }) => title === feature.title);
			if (action?.edit !== undefined) {
				await vscode.workspace.applyEdit(action.edit);
			}
			return document.getText();
		}, feature.expect);
	},

	'code action': async (feature, { document, position, client }) => {
		const selection = new vscode.Selection(position, document.positionAt(document.offsetAt(position) + (feature.select ?? 0)));
		const editor = await vscode.window.showTextDocument(document);
		const extract = vscode.CodeActionKind.RefactorExtract.value;
		let renamed = '';
		client.middleware.prepareRename = (asked, start, token, next) => {
			renamed = asked.getText(asked.getWordRangeAtPosition(start));
			return next(asked, start, token);
		};
		await eventually(async () => {
			const offered = await ask<vscode.CodeAction[]>('vscode.executeCodeActionProvider', document.uri, selection, extract);
			const at = offered.findIndex(({ title }) => title === feature.title);
			if (at < 0) {
				return offered.map(({ title }) => title).join('\n');
			}
			const resolved = await ask<vscode.CodeAction[]>('vscode.executeCodeActionProvider', document.uri, selection, extract, at + 1);
			const action = resolved[at];
			if (action?.edit === undefined || action.command === undefined) {
				return `${feature.title} comes without an edit and a command`;
			}
			editor.selection = selection;
			renamed = '';
			if (at === 0) {
				await vscode.commands.executeCommand('editor.action.codeAction', { kind: extract, apply: 'first' });
			} else {
				await vscode.workspace.applyEdit(action.edit);
				await vscode.commands.executeCommand(action.command.command, ...action.command.arguments ?? []);
			}
			await until(() => renamed !== '', 'the editor does not start to rename');
			return `renaming ${renamed}`;
		}, feature.expect);
		client.middleware.prepareRename = undefined;
		await vscode.commands.executeCommand('cancelRenameInput');
	},
};

async function describeLines(places: (vscode.Location | vscode.LocationLink)[]): Promise<string> {
	const lines = places.map(async (place) => {
		const uri = 'uri' in place ? place.uri : place.targetUri;
		const range = 'uri' in place ? place.range : place.targetSelectionRange ?? place.targetRange;
		const line = (await vscode.workspace.openTextDocument(uri)).lineAt(range.start.line).text;
		return `${relative(project, realpathSync(uri.fsPath)).replaceAll('\\', '/')}: ${line}`;
	});
	return (await Promise.all(lines)).join('\n');
}

async function checkSettingsProblem(feature: Feature): Promise<void> {
	await open('main.odin');
	const client = await runningClient();
	const messages: string[] = [];
	const listener = client.onNotification('window/showMessage', ({ message }: { message: string }) => void messages.push(message));
	const path = join(project, feature.file);
	const before = readFileSync(path, 'utf8');
	const after = before.replace(feature.at.replace('|', ''), feature.at.replace('|', feature.type ?? ''));
	try {
		await eventually(async () => {
			writeFileSync(path, after);
			await pause(500);
			return messages.join('\n');
		}, feature.expect);
	} finally {
		writeFileSync(path, before);
		listener.dispose();
	}
}

const serverChecks: Record<string, () => Promise<void>> = {
	'an accepted method is written as a call': async () => {
		for (const method of acceptedMethods) {
			await accept(method);
			await forgetEdits();
		}
	},
	'ravenls.json is created, changed, deleted and created again': async () => {
		const path = join(project, 'ravenls.json');
		const before = readFileSync(path, 'utf8');
		const definition = await healthDefinitions();
		const use = (collection: string) => writeFileSync(path, `{"collections": {"engine": "../libraries/${collection}"}}`);
		rmSync(path);
		await eventually(definition, 'none');
		await eventually(async () => {
			use('first');
			await pause(500);
			return definition();
		}, 'first/health/health.odin');
		use('second');
		await eventually(definition, 'second/health/health.odin');
		rmSync(path);
		await eventually(definition, 'none');
		use('first');
		await eventually(definition, 'first/health/health.odin');
		writeFileSync(path, before);
		await eventually(definition, 'none');
	},

	'a workspace folder is added and removed': async () => {
		const path = join(project, 'ravenls.json');
		const before = readFileSync(path, 'utf8');
		const definition = await healthDefinitions();
		const client = await runningClient();
		rmSync(path);
		await eventually(definition, 'none');
		const uri = vscode.Uri.file(join(process.env.RAVENLS_LIBRARIES!, 'configured'));
		ensure(vscode.workspace.updateWorkspaceFolders(1, 0, { uri }), 'the editor refuses the folder');
		await eventually(definition, 'first/health/health.odin');
		ensure(await runningClient() === client, 'the new folder restarts the server');
		ensure(vscode.workspace.updateWorkspaceFolders(1, 1), 'the editor keeps the folder');
		await eventually(definition, 'none');
		ensure(await runningClient() === client, 'the removed folder restarts the server');
		writeFileSync(path, before);
	},
};

async function healthDefinitions(): Promise<() => Promise<string>> {
	const document = await open('main.odin');
	const everything = new vscode.Range(new vscode.Position(0, 0), document.lineAt(document.lineCount - 1).range.end);
	const text = 'package main\n\nimport "engine:health"\n\nmain :: proc() {\n\thealth.heal()\n}\n';
	const editor = await vscode.window.showTextDocument(document);
	ensure(await editor.edit((builder) => builder.replace(everything, text)), 'the editor refuses the edit');
	await runningClient();
	return async () => {
		const found = await ask<(vscode.Location | vscode.LocationLink)[]>('vscode.executeDefinitionProvider', document.uri, new vscode.Position(5, 9));
		return found.map((target) => ('uri' in target ? target.uri : target.targetUri).fsPath).join('\n') || 'none';
	};
}

async function checkUntrustedFolder(): Promise<void> {
	const document = await open('main.odin');
	const { client, problems } = await extension();
	ensure(!vscode.workspace.isTrusted, 'the folder is trusted, so this test proves nothing');
	ensure(document.languageId === 'odin', 'the language is unknown');
	const path = vscode.workspace.getConfiguration('ravenls').get<string>('server.path');
	ensure(path === undefined || !path.includes('planted'), 'the folder chooses the program');
	await vscode.commands.executeCommand('ravenls.restart');
	await pause(3000);
	ensure(client() === undefined, 'a server is running');
	ensure(problems.length === 0, 'the extension searched for a server');
	ensure(!existsSync(join(process.env.RAVENLS_LIBRARIES!, 'planted-ran')), 'the program of the folder was started');
}

const extensionChecks: Record<string, () => Promise<void>> = {
	'restart': async () => {
		await open('main.odin');
		const before = await runningClient();
		await vscode.commands.executeCommand('ravenls.restart');
		const after = await runningClient();
		ensure(before !== after, 'the same client is still running');
		ensure(!before.isRunning(), 'the old server is still running');
	},

	'show output': async () => {
		await vscode.commands.executeCommand('ravenls.showOutput');
	},

	'a server that ends at once': async () => {
		await useServer(program('ends', 'exit 1'));
		await pause(1000);
		await useServer(process.env.RAVENLS_BINARY!);
		await runningClient();
	},

	'a program that only repeats what it hears': async () => {
		await useServer('/bin/cat');
		await pause(1000);
		await useServer(process.env.RAVENLS_BINARY!);
		await runningClient();
	},

	'a program that never answers': async () => {
		const silent = await startSilentProgram();
		await useServer(process.env.RAVENLS_BINARY!);
		await runningClient();
		await until(() => !isAlive(silent), 'the program is still running');
	},

	'a frozen server': async () => {
		await open('main.odin');
		const before = await runningClient();
		const frozen = before.processId!;
		process.kill(frozen, 'SIGSTOP');
		await vscode.commands.executeCommand('ravenls.restart');
		ensure(await runningClient() !== before, 'the same client is still running');
		await until(() => !isAlive(frozen), 'the frozen server is still there');
	},

	'library files': async () => {
		await open('main.odin');
		const client = await runningClient();
		for (const name of ['odin/core/health/health.odin', 'loose/health.odin']) {
			const document = await vscode.workspace.openTextDocument(join(process.env.RAVENLS_LIBRARIES!, name));
			await vscode.window.showTextDocument(document);
			await featureChecks['hover']!({ expect: 'heal :: proc' } as Feature, { document, client, position: new vscode.Position(2, 0) });
		}
		ensure(await runningClient() === client, 'another server is running');
	},

	'the server that comes with the extension': async () => {
		await open('main.odin');
		const before = await runningClient();
		await useServer('');
		await until(() => !before.isRunning(), 'the chosen server is still running');
		const bundled = await runningClient();
		const command = execFileSync('ps', ['-o', 'command=', '-p', String(bundled.processId)], { encoding: 'utf8' });
		ensure(command.includes(join('vscode', 'server', 'ravenls')), `another program is running: ${command}`);
		await useServer(process.env.RAVENLS_BINARY!);
		await runningClient();
	},

	'missing server': async () => {
		const { problems, client } = await extension();
		const count = problems.length;
		await useServer('/nowhere/ravenls');
		await until(() => problems.length > count, 'nobody tells the user that the server is missing');
		ensure(problems.at(-1)!.includes('/nowhere/ravenls'), `the message does not name the path: ${problems.at(-1)}`);
		ensure(client() === undefined, 'the old server is still in use');
		await useServer(process.env.RAVENLS_BINARY!);
		await runningClient();
	},

	'schema of ravenls.json': async () => {
		const document = await open('ravenls.json');
		ensure(document.languageId === 'jsonc', `the language is ${document.languageId}`);
		await type(document, 1, '"colour": 1, "target": 2');
		const messages = () => vscode.languages.getDiagnostics(document.uri).map(({ message }) => message).join('\n');
		await eventually(() => document.getText() + messages(), 'Property colour');
		await eventually(messages, 'Incorrect type');
	},

	'comments': async () => {
		const document = await open('main.odin');
		await vscode.window.showTextDocument(document, { selection: new vscode.Range(5, 1, 5, 1) });
		await vscode.commands.executeCommand('editor.action.commentLine');
		await eventually(() => document.getText(), '\t// game.heal(5)');
	},

	'indentation': async () => {
		const document = await open('main.odin');
		const before = document.getText();
		const end = document.lineAt(4).range.end;
		await vscode.window.showTextDocument(document, { selection: new vscode.Range(end, end) });
		for (const text of '\nswitch x {\ncase 1: // one\nheal()\ncase 2: heal()\ncase 3:\ncase:') {
			await vscode.commands.executeCommand('editor.action.forceRetokenize');
			await vscode.commands.executeCommand('type', { text });
		}
		const lines = ['', 'switch x {', 'case 1: // one', '\theal()', 'case 2: heal()', 'case 3:', 'case:', '}'];
		await eventually(() => document.getText(), before.replace('() {', `() {${lines.join('\n\t')}`));
	},

	'trace': async () => {
		const client = await runningClient();
		const settings = vscode.workspace.getConfiguration('ravenls');
		const traffic = () => readLog().split('\n').filter((line) => line.includes('workspace/symbol')).length;
		const ask = async () => {
			await client.sendRequest('workspace/symbol', { query: 'heal' });
			await pause(1000);
		};
		await ask();
		ensure(traffic() === 0, 'traffic is written although the trace is off');
		await settings.update('trace.server', 'messages', vscode.ConfigurationTarget.Global);
		await ask();
		ensure(traffic() > 0, 'no traffic is written');
		await settings.update('trace.server', undefined, vscode.ConfigurationTarget.Global);
		const count = traffic();
		await ask();
		ensure(traffic() === count, 'traffic is still written');
	},

	'colours': async () => {
		const document = await open('colours/colours.odin');
		type Token = { c: string; t: string };
		const tokens = await vscode.commands.executeCommand<Token[]>('_workbench.captureSyntaxTokens', document.uri);
		const wrong = expectedColours.filter(([text, scope]) => {
			return !tokens.some(({ c, t }) => c.includes(text) && t.split(' ').includes(scope));
		});
		const actual = wrong.map(([text, scope]) => {
			const found = tokens.filter(({ c }) => c.includes(text)).map(({ c, t }) => `${JSON.stringify(c)}: ${t}`);
			return `${text} should be ${scope}, but is\n    ${found.join('\n    ')}`;
		});
		ensure(wrong.length === 0, actual.join('\n'));
	},
};

const expectedColours: [text: string, scope: string][] = [
	['+build !js', 'meta.preprocessor.tag.odin'],
	['a block', 'comment.block.odin'],
	['a nested one', 'comment.block.odin'],
	['still a comment', 'comment.block.odin'],
	['package', 'keyword.other.package.odin'],
	['colours', 'entity.name.namespace.odin'],
	['import', 'keyword.other.import.odin'],
	['strings', 'entity.name.namespace.odin'],
	['core:fmt', 'string.quoted.double.odin'],
	['\\n', 'constant.character.escape.odin'],
	['raw \\n', 'string.quoted.other.raw.odin'],
	['\\t', 'constant.character.escape.odin'],
	['inner', 'string.quoted.triple.odin'],
	['\\x41', 'constant.character.escape.odin'],
	['last quoted line', 'string.quoted.triple.odin'],
	['a ` tick', 'string.quoted.triple.raw.odin'],
	['last raw line', 'string.quoted.triple.raw.odin'],
	['numbers', 'source.odin'],
	['any', 'support.type.odin'],
	['transmute', 'keyword.operator.word.odin'],
	['@(private', 'storage.modifier.attribute.odin'],
	['Direction', 'entity.name.type.odin'],
	['enum', 'storage.type.odin'],
	['u8', 'support.type.odin'],
	['turn', 'entity.name.function.odin'],
	['proc', 'storage.type.odin'],
	['#force_inline', 'keyword.other.directive.odin'],
	['$', 'keyword.operator.odin'],
	['for', 'keyword.control.odin'],
	['or_return', 'keyword.control.odin'],
	['0xFF_00', 'constant.numeric.odin'],
	['1.5e-3', 'constant.numeric.odin'],
	['true', 'constant.language.odin'],
	['---', 'constant.language.odin'],
	['println', 'entity.name.function.call.odin'],
	['context', 'variable.language.odin'],
	['..<', 'keyword.operator.odin'],
];

function readLog(): string {
	const names = readdirSync(process.env.RAVENLS_LOGS!, { recursive: true, encoding: 'utf8' });
	const files = names.filter((name) => name.endsWith('RavenLS.log'));
	return files.map((name) => readFileSync(join(process.env.RAVENLS_LOGS!, name), 'utf8')).join('');
}

async function useServer(path: string): Promise<void> {
	await vscode.workspace.getConfiguration('ravenls').update('server.path', path, vscode.ConfigurationTarget.Global);
}

function program(name: string, script: string): string {
	const path = join(process.env.RAVENLS_LIBRARIES!, name);
	writeFileSync(path, `#!/bin/sh\n${script}\n`, { mode: 0o755 });
	return path;
}

async function startSilentProgram(): Promise<number> {
	const processes = join(process.env.RAVENLS_LIBRARIES!, 'silent-processes');
	await useServer(program('silent', `echo $$ >"${processes}"\nexec sleep 600`));
	await until(() => existsSync(processes) && readFileSync(processes, 'utf8') !== '', 'the program does not start');
	const started = Number(readFileSync(processes, 'utf8'));
	rmSync(processes);
	return started;
}

function isAlive(id: number): boolean {
	try {
		process.kill(id, 0);
		return true;
	} catch {
		return false;
	}
}

async function extension(): Promise<Extension> {
	return vscode.extensions.getExtension<Extension>('ravenls.ravenls')!.activate();
}

const acceptedMethods = [
	{ line: '\tname.to_u|', typed: 'pper', expect: '\tstrings.to_upper(name)', imported: 'import "core:strings"' },
	{ line: '\tn.h|', typed: 'eal', expect: '\tgame.heal(n)' },
	{ line: '\tname.repea|', typed: 't', expect: '\tstrings.repeat(name, count)', imported: 'import "core:strings"', hasPlaceholders: true },
	{ line: '\tn.hea|()', typed: 'l', expect: '\tgame.heal(n)' },
	{ line: '\t_ = name.conta|("x")', typed: 'ins', expect: '\t_ = strings.contains(name, "x")', imported: 'import "core:strings"', cursorBefore: '"x"' },
];

async function accept(method: (typeof acceptedMethods)[number]): Promise<void> {
	const document = await open('main.odin');
	await runningClient();
	const editor = await vscode.window.showTextDocument(document);
	const column = method.line.indexOf('|');
	const lines = ['package main', '', 'import "game"', '', 'main :: proc() {', '\tname := "odin"', '\tn := 5', method.line.replace('|', ''), '\tgame.heal(n)', '\t_ = name', '}', ''];
	const isReplaced = await editor.edit((builder) => builder.replace(new vscode.Range(0, 0, document.lineCount, 0), lines.join('\n')));
	ensure(isReplaced, 'the editor refuses the edit');
	const position = new vscode.Position(7, column);
	editor.selection = new vscode.Selection(position, position);
	const name = method.line.slice(method.line.indexOf('.') + 1, column) + method.typed;
	const offered = async () => {
		const list = await ask<vscode.CompletionList>('vscode.executeCompletionItemProvider', document.uri, position);
		return list.items.map((item) => typeof item.label === 'string' ? item.label : item.label.label).join(' ');
	};
	await eventually(offered, name);
	await ask('editor.action.triggerSuggest');
	await pause(1000);
	for (const text of method.typed) {
		await vscode.commands.executeCommand('type', { text });
		await pause(200);
	}
	await pause(500);
	await vscode.commands.executeCommand('acceptSelectedSuggestion');
	await eventually(() => document.getText(), `\n${method.expect}\n`);
	if (method.imported !== undefined) {
		await eventually(() => document.getText(), `\n${method.imported}\n`);
	}
	const cursor = editor.selection.active;
	if (!method.hasPlaceholders) {
		const column = method.cursorBefore === undefined ? method.expect.length : method.expect.indexOf(method.cursorBefore);
		ensure(cursor.line === document.getText().split('\n').indexOf(method.expect) && cursor.character === column, `the cursor is left at ${cursor.line}:${cursor.character}`);
	}
	await vscode.commands.executeCommand('leaveSnippet');
}

async function runningClient(): Promise<Server> {
	const { client } = await extension();
	await until(() => client()?.isRunning() === true, 'the server is not running');
	return client()!;
}

async function open(name: string): Promise<vscode.TextDocument> {
	const document = await vscode.workspace.openTextDocument(join(process.env.RAVENLS_PROJECT!, name));
	await vscode.window.showTextDocument(document);
	return document;
}

async function type(document: vscode.TextDocument, offset: number, text: string): Promise<void> {
	const editor = await vscode.window.showTextDocument(document);
	const isTyped = await editor.edit((builder) => builder.insert(document.positionAt(offset), text));
	ensure(isTyped && document.getText().includes(text), 'the editor refuses the edit');
}

async function ask<Answer extends unknown[] | vscode.CompletionList | vscode.SemanticTokens | vscode.SemanticTokensLegend>(command: string, ...parameters: unknown[]): Promise<Answer> {
	return vscode.commands.executeCommand<Answer>(command, ...parameters);
}

function projectDocuments(): vscode.TextDocument[] {
	return vscode.workspace.textDocuments.filter((document) => document.languageId === 'odin');
}

async function forgetEdits(): Promise<void> {
	for (const document of vscode.workspace.textDocuments) {
		if (document.isDirty) {
			await vscode.window.showTextDocument(document);
			await vscode.commands.executeCommand('workbench.action.files.revert');
		}
	}
}

async function eventually(answer: () => string | Promise<string>, expected: string): Promise<void> {
	let actual = '';
	let problem: unknown;
	const isFound = async () => {
		try {
			actual = await answer();
		} catch (error) {
			problem = error;
		}
		return actual.includes(expected);
	};
	await until(isFound, () => `expected ${JSON.stringify(expected)}\nactual   ${JSON.stringify(actual)}\n${problem ?? ''}`);
}

async function until(isDone: () => boolean | Promise<boolean>, complaint: string | (() => string)): Promise<void> {
	const end = Date.now() + patienceMs;
	while (!await isDone()) {
		ensure(Date.now() < end, typeof complaint === 'string' ? complaint : complaint());
		await pause(50);
	}
}

function ensure(condition: boolean, complaint: string): asserts condition {
	if (!condition) {
		throw new Error(complaint);
	}
}

function pause(milliseconds: number): Promise<void> {
	return new Promise((resolve) => setTimeout(resolve, milliseconds));
}
