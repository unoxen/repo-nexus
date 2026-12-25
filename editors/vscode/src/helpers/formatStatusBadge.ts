import type {
  ExtensionConfig,
  MemberRepoStatus,
  WorkspaceStatusSnapshot,
} from '../contracts/types';

export type StatusBarSeverity = 'normal' | 'warning' | 'error';

export interface StatusBarPresentation {
  readonly visible: boolean;
  readonly text: string;
  readonly tooltip: string;
  readonly command: string;
  readonly severity: StatusBarSeverity;
}

export function getAttentionReasons(snapshot: WorkspaceStatusSnapshot): string[] {
  const { uncloned, dirty } = snapshot.counts;
  const reasons: string[] = [];
  if (uncloned > 0) reasons.push(`${String(uncloned)} uncloned`);
  if (dirty > 0) reasons.push(`${String(dirty)} dirty`);
  if (snapshot.syncOutOfDate) reasons.push('sync needed');
  if (snapshot.plugins.some((p) => p.missing)) reasons.push('missing plugin');
  if (snapshot.missingAiContext) reasons.push('missing AI context');
  return reasons;
}

export function formatStatusBarPresentation(
  snapshot: WorkspaceStatusSnapshot,
  config: Readonly<ExtensionConfig>,
): StatusBarPresentation {
  if (!config.statusEnabled || snapshot.state === 'no-workspace') {
    return { visible: false, text: '', tooltip: '', command: 'rnex.statusMenu', severity: 'normal' };
  }

  switch (snapshot.state) {
    case 'cli-missing':
      return {
        visible: true,
        text: '$(warning) rnex: CLI missing',
        tooltip: 'Repo Nexus CLI ("rnex") was not found. Click to install or configure rnex.cliPath.',
        command: 'rnex.statusMenu',
        severity: 'warning',
      };

    case 'refreshing':
      return {
        visible: true,
        text: `$(sync~spin) rnex: ${snapshot.refreshingLabel ?? 'syncing...'}`,
        tooltip: 'Repo Nexus operation in progress. Click to view Output logs.',
        command: 'rnex.statusMenu',
        severity: 'normal',
      };

    case 'error':
      return {
        visible: true,
        text: '$(error) rnex: error',
        tooltip: snapshot.errorMessage
          ? `Repo Nexus error: ${snapshot.errorMessage}\nClick to open logs or retry.`
          : 'Repo Nexus encountered an error. Click to open logs or retry.',
        command: 'rnex.statusMenu',
        severity: 'error',
      };

    case 'healthy': {
      const { active, cloned } = snapshot.counts;
      const text = config.showCounts
        ? `$(repo) rnex: ${String(cloned)}/${String(active)} synced`
        : '$(repo) rnex: synced';
      const versionLine = snapshot.cliVersion ? `CLI v${snapshot.cliVersion}` : 'CLI ready';
      return {
        visible: true,
        text,
        tooltip: `Repo Nexus (${versionLine}) — ${String(cloned)}/${String(active)} active repos cloned and clean. Click for actions.`,
        command: 'rnex.statusMenu',
        severity: 'normal',
      };
    }

    case 'attention': {
      const { cloned, active } = snapshot.counts;
      const reasons = getAttentionReasons(snapshot);
      const suffix = reasons.length > 0 ? ` (${reasons.join(', ')})` : '';
      return {
        visible: true,
        text: config.showCounts
          ? `$(repo-force-push) rnex: ${String(cloned)}/${String(active)}${suffix}`
          : '$(repo-force-push) rnex: attention needed',
        tooltip: `Repo Nexus workspace needs attention${suffix}. Click for quick actions.`,
        command: 'rnex.statusMenu',
        severity: 'warning',
      };
    }
  }
}

export function formatRepoDescription(repo: MemberRepoStatus): string {
  const parts: string[] = [];
  if (!repo.enabled) {
    parts.push(repo.disabledLocally ? 'disabled (local)' : 'disabled');
  } else if (!repo.cloned) {
    parts.push('uncloned');
  } else {
    parts.push(repo.dirty ? 'dirty' : 'cloned');
    if (repo.branch) parts.push(repo.branch);
  }
  if (repo.readonly) parts.push('readonly');
  return parts.join(' · ');
}

export function getRepoContextValue(repo: MemberRepoStatus): string {
  if (!repo.enabled) return 'rnexRepo.disabled';
  if (!repo.cloned) return 'rnexRepo.uncloned';
  return repo.dirty ? 'rnexRepo.dirty' : 'rnexRepo.cloned';
}
