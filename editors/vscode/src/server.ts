import { spawn, type ChildProcess } from 'node:child_process';
import { once } from 'node:events';
import * as vscode from 'vscode';
import { CloseAction, LanguageClient, type ErrorHandler } from 'vscode-languageclient/node';

export class Server extends LanguageClient {
	private readonly log: vscode.LogOutputChannel;
	private readonly traceSwitch: vscode.Disposable;
	private program: ChildProcess | undefined;
	private isDropped = false;

	constructor(command: string, directory: string | undefined, log: vscode.LogOutputChannel) {
		let defaults: ErrorHandler | undefined;
		const launch = () => this.launch(command, directory);
		const handler = () => defaults ??= this.createDefaultErrorHandler();
		const trace = createTraceChannel(log);
		super('ravenls', 'RavenLS', launch, {
			documentSelector: [{ scheme: 'file', language: 'odin' }],
			outputChannel: log,
			traceOutputChannel: trace.channel,
			errorHandler: {
				error: (problem, message, count) => handler().error(problem, message, count),
				closed: () => this.isDropped ? { action: CloseAction.DoNotRestart, handled: true } : handler().closed(),
			},
		});
		this.log = log;
		this.traceSwitch = trace;
	}

	get processId(): number | undefined {
		return this.program?.pid;
	}

	async drop(): Promise<void> {
		this.isDropped = true;
		this.traceSwitch.dispose();
		try {
			await this.dispose();
			await Promise.race([this.ended(), pause(1000)]);
			this.program?.kill('SIGKILL');
		} catch (problem) {
			this.program?.kill('SIGKILL');
			this.log.warn(`The server did not stop by itself: ${problem}`);
		}
	}

	override error(message: string, data?: unknown, showNotification?: boolean | 'force'): void {
		super.error(message, data, this.isDropped ? false : showNotification);
	}

	private async launch(command: string, directory: string | undefined): Promise<ChildProcess> {
		const program = spawn(command, { cwd: directory });
		this.program = program;
		await once(program, 'spawn');
		program.on('error', (problem) => this.log.error(problem));
		if (this.isDropped) {
			program.kill('SIGKILL');
			throw new Error('the server is not needed any more');
		}
		return program;
	}

	private async ended(): Promise<void> {
		const { program } = this;
		if (program?.exitCode === null && program.signalCode === null) {
			await once(program, 'exit');
		}
	}
}

function createTraceChannel(log: vscode.LogOutputChannel): { channel: vscode.LogOutputChannel; dispose: () => void } {
	const level = () => {
		const isOff = vscode.workspace.getConfiguration('ravenls').get('trace.server') === 'off';
		return isOff ? vscode.LogLevel.Off : log.logLevel;
	};
	const changed = new vscode.EventEmitter<vscode.LogLevel>();
	const parts = vscode.Disposable.from(
		changed,
		log.onDidChangeLogLevel(() => changed.fire(level())),
		vscode.workspace.onDidChangeConfiguration(() => changed.fire(level())),
	);
	const channel = new Proxy({} as vscode.LogOutputChannel, {
		get(_, name: keyof vscode.LogOutputChannel) {
			switch (name) {
				case 'logLevel':
					return level();
				case 'onDidChangeLogLevel':
					return changed.event;
				default:
					return log[name];
			}
		},
	});
	return { channel, dispose: () => parts.dispose() };
}

function pause(milliseconds: number): Promise<void> {
	return new Promise((resolve) => setTimeout(resolve, milliseconds));
}
