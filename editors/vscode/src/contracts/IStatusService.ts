import type { DisposableLike, WorkspaceStatusSnapshot } from './types';

export interface IStatusService extends DisposableLike {
  getSnapshot(): WorkspaceStatusSnapshot;
  refresh(reason?: string): Promise<WorkspaceStatusSnapshot>;
  setRefreshing(label?: string): void;
  onDidChange(listener: (snapshot: WorkspaceStatusSnapshot) => void): DisposableLike;
  start(): void;
}
