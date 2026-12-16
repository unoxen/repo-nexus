import type { LogLevel } from './types';

export interface ILogger {
  debug(message: string): void;
  info(message: string): void;
  warn(message: string): void;
  error(message: string): void;
  appendRaw(chunk: string): void;
  show(preserveFocus?: boolean): void;
  setLevel(level: LogLevel): void;
}
