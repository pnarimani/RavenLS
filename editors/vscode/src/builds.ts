import { spawn, type ChildProcess } from 'node:child_process';
import { mkdir } from 'node:fs/promises';
import { dirname } from 'node:path';
import * as vscode from 'vscode';
import type { Server } from './server';

type Profile = {
	name: string;
	isDefault: boolean;
	compiler: string;
	arguments: string[];
	output: string;
	debugArguments: string[];
	debugOutput: string;
	programArguments: string[];
	cwd: string;
	directory: string;
	runnable: boolean;
};

type Ask = () => Promise<Profile[]>;

const TYPE = 'ravenls';

export function registerBuilds(server: () => Promise<Server | undefined>, log: vscode.LogOutputChannel): vscode.Disposable {
	const ask: Ask = async () => {
		try {
			const running = await server();
			return await running?.sendRequest<Profile[]>('ravenls/buildProfiles', {}) ?? [];
		} catch (problem) {
			log.warn(`The build profiles could not be read: ${problem}`);
			return [];
		}
	};
	const debugging = debugProvider(ask);
	return vscode.Disposable.from(
		vscode.tasks.registerTaskProvider(TYPE, taskProvider(ask)),
		vscode.debug.registerDebugConfigurationProvider(TYPE, debugging),
		vscode.debug.registerDebugConfigurationProvider(TYPE, debugging, vscode.DebugConfigurationProviderTriggerKind.Dynamic),
	);
}

function taskProvider(ask: Ask): vscode.TaskProvider {
	return {
		provideTasks: async () => (await ask()).flatMap((profile) => {
			const build = taskFor(profile, false);
			return profile.runnable ? [build, taskFor(profile, true)] : [build];
		}),
		resolveTask: async (task) => {
			const profile = (await ask()).find(({ name }) => name === task.definition['profile']);
			return profile && taskFor(profile, task.definition['debug'] === true, task.definition, task.scope);
		},
	};
}

function taskFor(
	profile: Profile,
	isDebug: boolean,
	definition: vscode.TaskDefinition = { type: TYPE, profile: profile.name, debug: isDebug },
	scope: vscode.Task['scope'] = vscode.workspace.workspaceFolders?.[0],
): vscode.Task {
	const task = new vscode.Task(
		definition,
		scope ?? vscode.TaskScope.Workspace,
		taskName(profile, isDebug),
		TYPE,
		new vscode.CustomExecution(async () => buildTerminal(profile, isDebug)),
		'$ravenls',
	);
	task.group = vscode.TaskGroup.Build;
	return task;
}

function taskName(profile: Profile, isDebug: boolean): string {
	return isDebug ? `${profile.name} (debug)` : profile.name;
}

function buildTerminal(profile: Profile, isDebug: boolean): vscode.Pseudoterminal {
	const written = new vscode.EventEmitter<string>();
	const closed = new vscode.EventEmitter<number>();
	const print = (text: unknown) => written.fire(String(text).replace(/\r?\n/g, '\r\n'));
	const fail = (problem: unknown) => {
		print(`${problem}\n`);
		closed.fire(1);
	};
	let compiler: ChildProcess | undefined;
	let isStopped = false;
	return {
		onDidWrite: written.event,
		onDidClose: closed.event,
		open: async () => {
			const parameters = isDebug ? profile.debugArguments : profile.arguments;
			print(`${[profile.compiler, ...parameters].join(' ')}\n`);
			try {
				await mkdir(dirname(isDebug ? profile.debugOutput : profile.output), { recursive: true });
			} catch (problem) {
				fail(problem);
				return;
			}
			if (isStopped) {
				return;
			}
			compiler = spawn(profile.compiler, parameters, { cwd: profile.directory });
			compiler.stdout?.setEncoding('utf8').on('data', print);
			compiler.stderr?.setEncoding('utf8').on('data', print);
			compiler.on('error', fail);
			compiler.on('close', (code) => closed.fire(code ?? 1));
		},
		close: () => {
			isStopped = true;
			compiler?.kill();
		},
	};
}

function debugProvider(ask: Ask): vscode.DebugConfigurationProvider {
	return {
		provideDebugConfigurations: async () => (await ask())
			.filter(({ runnable }) => runnable)
			.map(({ name }) => ({ type: TYPE, request: 'launch', name, profile: name })),
		resolveDebugConfiguration: async (_folder, configuration) => {
			const profile = await chosenProfile(await ask(), configuration['profile']);
			if (profile === undefined) {
				return undefined;
			}
			const type = nativeDebugger();
			if (type === undefined) {
				const wanted = process.platform === 'win32' ? '"C/C++" or "CodeLLDB"' : '"CodeLLDB"';
				void vscode.window.showErrorMessage(`Debugging Odin needs a debugger: install the ${wanted} extension.`);
				return undefined;
			}
			const { profile: _, ...own } = configuration;
			return {
				...(type === 'cppvsdbg' ? { console: 'integratedTerminal' } : {}),
				args: profile.programArguments,
				cwd: profile.cwd,
				preLaunchTask: `${TYPE}: ${taskName(profile, true)}`,
				...own,
				name: own.name || profile.name,
				request: 'launch',
				program: profile.debugOutput,
				type,
			};
		},
	};
}

async function chosenProfile(profiles: Profile[], wanted: unknown): Promise<Profile | undefined> {
	if (typeof wanted === 'string') {
		const named = profiles.find(({ name }) => name === wanted);
		if (named?.runnable) {
			return named;
		}
		const problem = named ? 'cannot run on this computer: build it as a task instead' : 'is not in ravenls.json5';
		void vscode.window.showErrorMessage(`The build profile "${wanted}" ${problem}.`);
		return undefined;
	}
	const runnable = profiles.filter((profile) => profile.runnable);
	const obvious = runnable.find(({ isDefault }) => isDefault) ?? (runnable.length === 1 ? runnable[0] : undefined);
	if (obvious !== undefined) {
		return obvious;
	}
	if (runnable.length === 0) {
		void vscode.window.showErrorMessage('No build profile in ravenls.json5 can run on this computer.');
		return undefined;
	}
	const picked = await vscode.window.showQuickPick(runnable.map(({ name }) => name), { placeHolder: 'Build profile to debug' });
	return runnable.find(({ name }) => name === picked);
}

function nativeDebugger(): string | undefined {
	const debuggers = [
		...(process.platform === 'win32' ? [['ms-vscode.cpptools', 'cppvsdbg']] : []),
		['vadimcn.vscode-lldb', 'lldb'],
		['llvm-vs-code-extensions.lldb-dap', 'lldb-dap'],
	];
	return debuggers.find(([extension]) => vscode.extensions.getExtension(extension!) !== undefined)?.[1];
}
