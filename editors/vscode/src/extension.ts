import { homedir } from 'node:os';
import * as vscode from 'vscode';
import { LanguageClient, type TextDocumentPositionParams } from 'vscode-languageclient/node';
import { locateServer } from './locate';

export type Extension = {
	client: () => LanguageClient | undefined;
	problems: string[];
};

let client: LanguageClient | undefined;
let lastChange = Promise.resolve();
let output: vscode.LogOutputChannel;
const problems: string[] = [];

export function activate(context: vscode.ExtensionContext): Extension {
	output = vscode.window.createOutputChannel('odinls', { log: true });
	context.subscriptions.push(
		output,
		vscode.commands.registerCommand('odinls.restart', restart),
		vscode.commands.registerCommand('odinls.showOutput', () => output.show()),
		vscode.commands.registerCommand('odinls.rename', startRename),
		vscode.workspace.onDidGrantWorkspaceTrust(restart),
		vscode.workspace.onDidChangeWorkspaceFolders(restart),
		vscode.workspace.onDidChangeConfiguration((change) => {
			if (change.affectsConfiguration('odinls.server')) {
				void restart();
			}
		}),
	);
	void restart();
	return { client: () => client, problems };
}

export function deactivate(): Promise<void> {
	return inOrder(stop);
}

function restart(): Promise<void> {
	return inOrder(async () => {
		await stop();
		await start();
	});
}

function inOrder(change: () => Promise<void>): Promise<void> {
	lastChange = lastChange.then(change).catch((problem) => output.error(String(problem)));
	return lastChange;
}

async function stop(): Promise<void> {
	const running = client;
	client = undefined;
	await running?.dispose();
}

async function start(): Promise<void> {
	if (!vscode.workspace.isTrusted) {
		return;
	}
	const settings = vscode.workspace.getConfiguration('odinls');
	const path = settings.get('server.path', 'odinls');
	const command = locateServer(path, {
		workspace: vscode.workspace.workspaceFolders?.[0]?.uri.fsPath,
		home: homedir(),
		searchPath: process.env.PATH ?? '',
		isWindows: process.platform === 'win32',
	});
	if (command === undefined) {
		void reportMissingServer(path);
		return;
	}
	const starting = new LanguageClient(
		'odinls',
		'odinls',
		{ command, args: settings.get<string[]>('server.arguments', []) },
		{ documentSelector: [{ scheme: 'file', language: 'odin' }], outputChannel: output },
	);
	client = starting;
	await starting.start();
}

async function reportMissingServer(path: string): Promise<void> {
	const problem = `The Odin language server was not found at "${path}". Build it with "make release" and choose bin/odinls in the settings.`;
	problems.push(problem);
	output.error(problem);
	const openSettings = 'Open Settings';
	if (await vscode.window.showErrorMessage(problem, openSettings) === openSettings) {
		await vscode.commands.executeCommand('workbench.action.openSettings', 'odinls.server.path');
	}
}

async function startRename({ textDocument, position }: TextDocumentPositionParams): Promise<void> {
	const uri = vscode.Uri.parse(textDocument.uri);
	const start = new vscode.Position(position.line, position.character);
	await vscode.window.showTextDocument(uri, { selection: new vscode.Range(start, start) });
	await vscode.commands.executeCommand('editor.action.rename', [uri, start]);
}
