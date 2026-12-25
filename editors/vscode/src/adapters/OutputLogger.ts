import type * as vscode from 'vscode';
import type { ILogger } from '../contracts/interfaces';
import type { DisposableLike, LogLevel } from '../contracts/types';
import { sanitizeForLog } from '../utils/sanitizeCliArg';

const LEVEL_PRIORITY: Record<LogLevel, number> = {
  error: 0,
  warn: 1,
  info: 2,
  debug: 3,
};

export class OutputLogger implements ILogger, DisposableLike {
  private readonly channel: vscode.OutputChannel;
  private level: LogLevel;

  public constructor(channel: vscode.OutputChannel, initialLevel: LogLevel = 'info') {
    this.channel = channel;
    this.level = initialLevel;
  }

  public setLevel(level: LogLevel): void {
    this.level = level;
  }

  public debug(message: string): void {
    this.log('debug', message);
  }

  public info(message: string): void {
    this.log('info', message);
  }

  public warn(message: string): void {
    this.log('warn', message);
  }

  public error(message: string): void {
    this.log('error', message);
  }

  public appendRaw(chunk: string): void {
    this.channel.append(sanitizeForLog(chunk));
  }

  public show(preserveFocus = true): void {
    this.channel.show(preserveFocus);
  }

  public dispose(): void {
    this.channel.dispose();
  }

  private log(level: LogLevel, message: string): void {
    if (LEVEL_PRIORITY[level] > LEVEL_PRIORITY[this.level]) {
      return;
    }
    const timestamp = new Date().toISOString();
    const safe = sanitizeForLog(message);
    this.channel.appendLine(`[${timestamp}] [${level.toUpperCase()}] ${safe}`);
  }
}
