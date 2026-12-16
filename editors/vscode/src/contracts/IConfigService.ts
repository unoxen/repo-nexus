import type { DisposableLike, ExtensionConfig } from './types';

export interface IConfigService {
  getConfig(): Readonly<ExtensionConfig>;
  reload(): Readonly<ExtensionConfig>;
  onDidChange(listener: (config: Readonly<ExtensionConfig>) => void): DisposableLike;
}
