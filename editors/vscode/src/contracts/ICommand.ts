export interface ICommand {
  readonly id: string;
  execute(...args: unknown[]): Promise<void> | void;
}
