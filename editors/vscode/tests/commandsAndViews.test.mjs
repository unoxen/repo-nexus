import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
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

  it('serializes concurrent ToggleLocalRepoCommand mutations via OperationQueue and rejects unknown string targets', async () => {
    const mockVscode = createMockVscode();
    const { ToggleLocalRepoCommand } = loadSrcModule(
      'commands/ToggleLocalRepoCommand.ts',
      mockVscode,
    );
    const { OperationQueue } = loadSrcModule('commands/commandHelpers.ts', mockVscode);
    const { InputValidationError } = loadSrcModule('contracts/types.ts', mockVscode);

    let enabledState = true;
    const events = [];
    const cliGateway = {
      run: async (args) => {
        events.push(`start:${args[3]}`);
        await new Promise((r) => setTimeout(r, 15));
        enabledState = args[3] === '--enable';
        events.push(`end:${args[3]}`);
        return { exitCode: 0, stdout: '', stderr: '', cancelled: false };
      },
    };
    const makeSnap = () => ({
      state: 'healthy',
      workspaceRoot: '/ws',
      repos: [
        {
          name: 'backend',
          state: enabledState ? 'cloned' : 'disabled',
          enabled: enabledState,
          disabledLocally: !enabledState,
          cloned: enabledState,
          dirty: false,
          readonly: false,
        },
      ],
    });
    const statusService = {
      getSnapshot: () => makeSnap(),
      refresh: async () => makeSnap(),
    };
    const fsStub = { getWorkspaceFolderPaths: () => ['/ws'], exists: async () => true };

    const queue = new OperationQueue();
    const cmd = new ToggleLocalRepoCommand(cliGateway, statusService, fsStub, createMockLogger(), queue);
    const staleNode = { kind: 'repo', repo: makeSnap().repos[0] };

    await Promise.all([cmd.execute(staleNode), cmd.execute(staleNode)]);
    assert.deepEqual(events, [
      'start:--disable',
      'end:--disable',
      'start:--enable',
      'end:--enable',
    ]);

    await assert.rejects(() => cmd.execute('nonexistent-repo'), InputValidationError);
  });

  it('rejects symlinks escaping workspace root in RepoItemActionsCommand', async () => {
    const mockVscode = createMockVscode();
    const { OpenRepoInTerminalCommand, RevealRepoInExplorerCommand } = loadSrcModule(
      'commands/RepoItemActionsCommand.ts',
      mockVscode,
    );
    const { InputValidationError } = loadSrcModule('contracts/types.ts', mockVscode);

    const base = mkdtempSync(join(tmpdir(), 'rnex-sym-act-'));
    try {
      const ws = join(base, 'ws');
      const outside = join(base, 'outside');
      mkdirSync(join(ws, 'repos'), { recursive: true });
      mkdirSync(outside, { recursive: true });
      writeFileSync(join(ws, 'rnex.yaml'), 'repos: {}\n', 'utf8');
      symlinkSync(outside, join(ws, 'repos', 'escaped'));

      const statusSvc = { getSnapshot: () => ({ state: 'healthy', workspaceRoot: ws, repos: [] }) };
      const fsStub = {
        getWorkspaceFolderPaths: () => [ws],
        exists: async () => true,
        openInTerminal: () => {
          throw new Error('Should not open escaped terminal');
        },
        revealInExplorer: async () => {
          throw new Error('Should not reveal escaped directory');
        },
      };

      const target = {
        kind: 'repo',
        repo: {
          name: 'escaped',
          state: 'cloned',
          enabled: true,
          disabledLocally: false,
          cloned: true,
          dirty: false,
          readonly: false,
          localPath: join(ws, 'repos', 'escaped'),
        },
      };

      const termCmd = new OpenRepoInTerminalCommand(statusSvc, fsStub);
      const revCmd = new RevealRepoInExplorerCommand(statusSvc, fsStub);
      await assert.rejects(() => termCmd.execute(target), InputValidationError);
      await assert.rejects(() => revCmd.execute(target), InputValidationError);
    } finally {
      rmSync(base, { recursive: true, force: true });
    }
  });

  it('creates .local.rnex.yaml exclusively via wx flag and redacts credentials across commands and tooltips', async () => {
    const base = mkdtempSync(join(tmpdir(), 'rnex-cmd-cov-'));
    try {
      const ws = join(base, 'ws');
      mkdirSync(ws, { recursive: true });
      writeFileSync(join(ws, 'rnex.yaml'), 'repos: {}\n', 'utf8');

      const mockVscode = createMockVscode({
        workspaceFolders: [ws],
        inputBoxResponses: ['https://alice:topsecret@example.invalid/org/svc.git', 'svc', 'main'],
      });
      const { WorkspaceFsAdapter } = loadSrcModule('adapters/WorkspaceFsAdapter.ts', mockVscode);
      const { OpenLocalManifestCommand, OpenManifestCommand } = loadSrcModule(
        'commands/OpenManifestCommand.ts',
        mockVscode,
      );
      const { AddRepoCommand } = loadSrcModule('commands/AddRepoCommand.ts', mockVscode);
      const { CloneCommand } = loadSrcModule('commands/CloneCommand.ts', mockVscode);
      const { SyncCommand } = loadSrcModule('commands/SyncCommand.ts', mockVscode);
      const { InitCommand } = loadSrcModule('commands/InitCommand.ts', mockVscode);
      const { StatusCommand } = loadSrcModule('commands/StatusCommand.ts', mockVscode);
      const { StatusMenuCommand } = loadSrcModule('commands/StatusMenuCommand.ts', mockVscode);
      const { OpenOutputCommand } = loadSrcModule('commands/OpenOutputCommand.ts', mockVscode);
      const { CommandRegistry } = loadSrcModule('services/CommandRegistry.ts', mockVscode);
      const { MemberReposTreeProvider } = loadSrcModule('views/NexusTreeProvider.ts', mockVscode);
      const { DEFAULT_CONFIG } = loadSrcModule('config/ConfigService.ts', mockVscode);
      const { WorkspaceNotFoundError, CliExecutionError } = loadSrcModule(
        'contracts/types.ts',
        mockVscode,
      );

      const fsAdapter = new WorkspaceFsAdapter();
      const localManifest = join(ws, '.local.rnex.yaml');
      writeFileSync(localManifest, '# preexisting\nrepos:\n  keep: { enabled: false }\n', 'utf8');

      const openedDocs = [];
      fsAdapter.openTextDocument = async (p) => {
        openedDocs.push(p);
      };

      const snap = {
        state: 'healthy',
        workspaceRoot: ws,
        manifestPath: join(ws, 'rnex.yaml'),
        localManifestExists: true,
        syncOutOfDate: false,
        repos: [
          {
            name: 'svc',
            state: 'cloned',
            enabled: true,
            disabledLocally: false,
            cloned: true,
            dirty: false,
            readonly: false,
            url: 'https://bob:s3cr3t_pw@example.invalid/org/svc.git',
          },
        ],
        plugins: [],
        contextFiles: [],
        counts: { total: 2, active: 1, cloned: 1, uncloned: 0, disabled: 1, dirty: 0 },
        updatedAt: Date.now(),
      };
      const statusSvc = {
        getSnapshot: () => snap,
        setRefreshing: () => {},
        refresh: async () => snap,
        onDidChange: () => ({ dispose() {} }),
      };

      await new OpenLocalManifestCommand(statusSvc, fsAdapter).execute();
      await new OpenManifestCommand(statusSvc, fsAdapter).execute();
      assert.match(readFileSync(localManifest, 'utf8'), /keep: \{ enabled: false \}/);
      assert.deepEqual(openedDocs, [localManifest, join(ws, 'rnex.yaml')]);

      // Tooltip redacts credentials
      const tree = new MemberReposTreeProvider(statusSvc);
      const item = tree.getTreeItem({ kind: 'repo', repo: snap.repos[0] });
      assert.doesNotMatch(item.tooltip, /s3cr3t_pw/);
      assert.match(item.tooltip, /https:\/\/\*\*\*@example\.invalid/);
      tree.dispose();

      // AddRepo, Clone, Sync, Init, Status, StatusMenu, OpenOutput run cleanly
      const logger = createMockLogger();
      const ranArgs = [];
      const gw = {
        runStreaming: async (args) => {
          ranArgs.push(args);
          return { exitCode: 0, stdout: '', stderr: '', cancelled: false };
        },
      };
      const cfgSvc = { getConfig: () => DEFAULT_CONFIG };
      await new AddRepoCommand(gw, cfgSvc, statusSvc, fsAdapter, logger).execute();
      await new CloneCommand(gw, cfgSvc, statusSvc, fsAdapter, logger).execute();
      await new SyncCommand(gw, cfgSvc, statusSvc, fsAdapter, logger).execute();
      await new InitCommand(gw, cfgSvc, statusSvc, fsAdapter, logger).execute();
      assert.deepEqual(
        ranArgs.map((a) => a[0]),
        ['repo', 'clone', 'sync', 'init'],
      );
      for (const msg of mockVscode.__state.infoMessages) {
        assert.doesNotMatch(msg.msg, /topsecret/);
      }

      await new StatusCommand(statusSvc, logger).execute();
      assert.match(
        mockVscode.__state.infoMessages[mockVscode.__state.infoMessages.length - 1].msg,
        /1\/1 active repositories synced/,
      );
      new OpenOutputCommand(logger).execute();
      assert.equal(logger.shown, 1);

      // StatusMenuCommand handles no-workspace explicitly without falling through
      const noWsStatusSvc = {
        getSnapshot: () => ({ ...snap, state: 'no-workspace', workspaceRoot: undefined }),
        refresh: async () => snap,
      };
      mockVscode.__state.setQuickPickQueue([undefined]);
      await new StatusMenuCommand(noWsStatusSvc, logger).execute();

      // CommandRegistry skips Initialize Workspace button when rnex.init itself throws WorkspaceNotFoundError
      const reg = new CommandRegistry(logger, cfgSvc);
      reg.register({
        id: 'rnex.init',
        execute: () => {
          throw new WorkspaceNotFoundError('Open a folder first.');
        },
      });
      reg.register({
        id: 'rnex.sync',
        execute: () => {
          throw new CliExecutionError('rnex repo add https://alice:pw99@host/r.git', 1, 'bad');
        },
      });
      await mockVscode.commands.executeCommand('rnex.init');
      const initWarn = mockVscode.__state.warningMessages[mockVscode.__state.warningMessages.length - 1];
      assert.deepEqual(initWarn.items, ['Open Folder']);
      await mockVscode.commands.executeCommand('rnex.sync');
      const syncErr = mockVscode.__state.errorMessages[mockVscode.__state.errorMessages.length - 1];
      assert.doesNotMatch(syncErr.msg, /pw99/);
      reg.dispose();
    } finally {
      rmSync(base, { recursive: true, force: true });
    }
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
