import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createMockLogger, createMockVscode, loadSrcModule } from './helpers/testHarness.mjs';

describe('services/CommandRegistry, commands, and views', () => {
  it('wraps command errors deterministically without unhandled rejections', async () => {
    const mockVscode = createMockVscode();
    const { CommandRegistry } = loadSrcModule('services/CommandRegistry.ts', mockVscode);
    const { CliNotFoundError, WorkspaceNotFoundError, CliExecutionError } = loadSrcModule(
      'contracts/types.ts',
      mockVscode,
    );
    const { DEFAULT_CONFIG } = loadSrcModule('config/ConfigService.ts', mockVscode);

    const logger = createMockLogger();
    const cfgSvc = { getConfig: () => DEFAULT_CONFIG };
    const registry = new CommandRegistry(logger, cfgSvc);

    registry.register({
      id: 'test.cliMissing',
      execute: () => {
        throw new CliNotFoundError('rnex');
      },
    });
    registry.register({
      id: 'test.noWs',
      execute: () => {
        throw new WorkspaceNotFoundError();
      },
    });
    registry.register({
      id: 'test.execFail',
      execute: () => {
        throw new CliExecutionError('rnex sync', 2, 'bad yaml');
      },
    });

    await mockVscode.commands.executeCommand('test.cliMissing');
    await mockVscode.commands.executeCommand('test.noWs');
    await mockVscode.commands.executeCommand('test.execFail');

    assert.equal(mockVscode.__state.errorMessages.length, 2);
    assert.equal(mockVscode.__state.warningMessages.length, 1);
    assert.equal(logger.shown, 1);
    registry.dispose();
  });

  it('ExecCommand requires explicit modal confirmation before invoking rnex exec', async () => {
    const mockVscode = createMockVscode({
      inputBoxResponses: ['git status -s'],
      warningResponse: undefined, // User cancels modal
    });
    const { ExecCommand } = loadSrcModule('commands/ExecCommand.ts', mockVscode);
    const { DEFAULT_CONFIG } = loadSrcModule('config/ConfigService.ts', mockVscode);

    const cliCalls = [];
    const cliGateway = {
      runStreaming: async (args) => {
        cliCalls.push(args);
        return { exitCode: 0, stdout: '', stderr: '', cancelled: false };
      },
    };
    const statusService = {
      getSnapshot: () => ({
        state: 'healthy',
        workspaceRoot: '/ws',
        counts: { total: 2, active: 2, cloned: 2, uncloned: 0, disabled: 0, dirty: 0 },
      }),
      refresh: async () => statusService.getSnapshot(),
    };
    const fs = { getWorkspaceFolderPaths: () => ['/ws'], exists: async () => true };
    const cmd = new ExecCommand(
      cliGateway,
      { getConfig: () => DEFAULT_CONFIG },
      statusService,
      fs,
      createMockLogger(),
    );

    await cmd.execute();
    assert.equal(cliCalls.length, 0, 'Must not run when modal confirmation is cancelled');

    mockVscode.__state.setInputBoxQueue(['git status -s']);
    mockVscode.__state.setWarningResponse('Run');
    await cmd.execute();
    assert.deepEqual(cliCalls, [['exec', '--', 'git status -s']]);
  });

  it('ToggleLocalRepoCommand invokes rnex repo set <name> --disable|--enable --local', async () => {
    const mockVscode = createMockVscode();
    const { ToggleLocalRepoCommand } = loadSrcModule(
      'commands/ToggleLocalRepoCommand.ts',
      mockVscode,
    );

    const cliCalls = [];
    const cliGateway = {
      run: async (args) => {
        cliCalls.push(args);
        return { exitCode: 0, stdout: '', stderr: '', cancelled: false };
      },
    };
    const statusService = {
      getSnapshot: () => ({
        state: 'healthy',
        workspaceRoot: '/ws',
        repos: [
          {
            name: 'backend',
            state: 'cloned',
            enabled: true,
            disabledLocally: false,
            cloned: true,
            dirty: false,
            readonly: false,
          },
        ],
      }),
      refresh: async () => statusService.getSnapshot(),
    };
    const fs = { getWorkspaceFolderPaths: () => ['/ws'], exists: async () => true };

    const cmd = new ToggleLocalRepoCommand(cliGateway, statusService, fs, createMockLogger());
    await cmd.execute({
      kind: 'repo',
      repo: statusService.getSnapshot().repos[0],
    });

    assert.deepEqual(cliCalls, [['repo', 'set', 'backend', '--disable', '--local']]);
  });

  it('StatusBarController and NexusTreeProvider render states and tree items', () => {
    const mockVscode = createMockVscode();
    const { StatusBarController } = loadSrcModule('views/StatusBarController.ts', mockVscode);
    const { MemberReposTreeProvider, PluginsContextTreeProvider } = loadSrcModule(
      'views/NexusTreeProvider.ts',
      mockVscode,
    );
    const { DEFAULT_CONFIG } = loadSrcModule('config/ConfigService.ts', mockVscode);

    let snapshot = {
      state: 'attention',
      workspaceRoot: '/ws',
      localManifestExists: false,
      syncOutOfDate: false,
      repos: [
        {
          name: 'backend',
          state: 'dirty',
          enabled: true,
          disabledLocally: false,
          cloned: true,
          dirty: true,
          readonly: false,
          branch: 'main',
          localPath: '/ws/repos/backend',
        },
        {
          name: 'frontend',
          state: 'uncloned',
          enabled: true,
          disabledLocally: false,
          cloned: false,
          dirty: false,
          readonly: false,
        },
      ],
      plugins: [{ name: 'vscode', enabled: true, disabledLocally: false, missing: false, version: '0.10.20' }],
      contextFiles: [{ relativePath: '.rnex/ai-instructions.md', label: 'Compiled AI Instructions', exists: true }],
      counts: { total: 2, active: 2, cloned: 1, uncloned: 1, disabled: 0, dirty: 1 },
      updatedAt: Date.now(),
    };

    const listeners = new Set();
    const statusService = {
      getSnapshot: () => snapshot,
      onDidChange: (l) => {
        listeners.add(l);
        return { dispose: () => listeners.delete(l) };
      },
    };
    const configService = {
      getConfig: () => DEFAULT_CONFIG,
      onDidChange: () => ({ dispose() {} }),
    };

    const bar = new StatusBarController(statusService, configService);
    const item = mockVscode.__state.statusBarItems[0];
    assert.equal(item.visible, true);
    assert.equal(item.text, '$(repo-force-push) rnex: 1/2 (1 uncloned, 1 dirty)');

    const repoTree = new MemberReposTreeProvider(statusService);
    const repoNodes = repoTree.getChildren();
    assert.equal(repoNodes.length, 2);
    const firstTreeItem = repoTree.getTreeItem(repoNodes[0]);
    assert.equal(firstTreeItem.label, 'backend');
    assert.equal(firstTreeItem.contextValue, 'rnexRepo.dirty');

    const ctxTree = new PluginsContextTreeProvider(statusService);
    const rootGroups = ctxTree.getChildren();
    assert.equal(rootGroups.length, 2);
    const ctxItems = ctxTree.getChildren(rootGroups[0]);
    assert.equal(ctxItems.length, 1);
    assert.equal(ctxTree.getTreeItem(ctxItems[0]).command.command, 'vscode.open');

    bar.dispose();
    repoTree.dispose();
    ctxTree.dispose();
  });
});
