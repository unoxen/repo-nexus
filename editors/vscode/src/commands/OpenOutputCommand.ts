import type { ICommand } from '../contracts/ICommand';
import type { ILogger } from '../contracts/ILogger';

export class OpenOutputCommand implements ICommand {
  public readonly id = 'rnex.openOutput';

  private readonly logger: ILogger;

  public constructor(logger: ILogger) {
    this.logger = logger;
  }

  public execute(): void {
    this.logger.show(false);
  }
}
