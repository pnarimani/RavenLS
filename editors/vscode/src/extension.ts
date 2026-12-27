import { homedir } from 'node:os';
import * as vscode from 'vscode';
import type { TextDocumentPositionParams } from 'vscode-languageclient/node';
import { registerBuilds } from './builds';
import { locateServer } from './locate';
import { Server } from './server';

export type Extension = {
	client: () => Server | undefined;
	problems: string[];
};

let server: Server | undefined;
let lastChange = Promise.resolve();
let output: vscode.LogOutputChannel;
let bundled: string;
const problems: string[] = [];

export function activate(context: vscode.ExtensionContext): Extension {
	output = vscode.window.createOutputChannel('RavenLS', { log: true });
	bundled = context.asAbsolutePath('server/ravenls');
	context.subscriptions.push(
		output,
		registerBuilds(() => lastChange.then(() => server), output),
		vscode.commands.registerCommand('ravenls.restart', restart),
		vscode.commands.registerCommand('ravenls.showOutput', () => output.show()),
		vscode.commands.registerCommand('ravenls.rename', startRename),
		vscode.workspace.onDidGrantWorkspaceTrust(restart),
		vscode.workspace.onDidChangeConfiguration((change) => {
			if (change.affectsConfiguration('ravenls.server')) {
				void restart();
			}
		}),
	);
	void restart();
	return { client: () => server, problems };
}

export function deactivate(): Promise<void> {
	return inOrder(stop);
}

function restart(): Promise<void> {
	return inOrder(async () => {
		await stop();
		start();
	});
}

function inOrder(change: () => Promise<void>): Promise<void> {
	lastChange = lastChange.then(change).catch((problem) => output.error(String(problem)));
	return lastChange;
}

async function stop(): Promise<void> {
	const running = server;
	server = undefined;
	await running?.drop();
}

function start(): void {
	if (!vscode.workspace.isTrusted) {
		return;
	}
	const path = vscode.workspace.getConfiguration('ravenls').get('server.path', '');
	const workspace = vscode.workspace.workspaceFolders?.[0]?.uri.fsPath;
	const command = locateServer(path, {
		workspace,
		home: homedir(),
		searchPath: process.env.PATH ?? '',
		isWindows: process.platform === 'win32',
		bundled,
	});
	if (command === undefined) {
		void reportMissingServer(path);
		return;
	}
	server = new Server(command, workspace, output);
	server.start().catch((problem) => output.error(problem));
}

async function reportMissingServer(path: string): Promise<void> {
	const missing = path.trim() === '' ? 'was not found: the extension brings none and there is no "ravenls" on the PATH' : `was not found at "${path}"`;
	const problem = `The Odin language server ${missing}. Build it with "make release" and choose bin/ravenls in the settings.`;
	problems.push(problem);
	output.error(problem);
	const openSettings = 'Open Settings';
	if (await vscode.window.showErrorMessage(problem, openSettings) === openSettings) {
		await vscode.commands.executeCommand('workbench.action.openSettings', 'ravenls.server.path');
	}
}

async function startRename({ textDocument, position }: TextDocumentPositionParams): Promise<void> {
	const uri = vscode.Uri.parse(textDocument.uri);
	const start = new vscode.Position(position.line, position.character);
	await vscode.window.showTextDocument(uri, { selection: new vscode.Range(start, start) });
	await vscode.commands.executeCommand('editor.action.rename', [uri, start]);
}
