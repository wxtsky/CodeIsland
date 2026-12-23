// Workspace half: runs on the remote machine (or in its dev container).
'use strict';
const vscode = require('vscode');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawn } = require('child_process');
const { createRelay } = require('./relay');
const hooks = require('./hooks');

let relay = null;

function logger(context) {
  const channel = vscode.window.createOutputChannel('CodeIsland Spike (remote)');
  context.subscriptions.push(channel);
  const file = path.join(os.homedir(), '.codeisland', 'spike-remote.log');
  return (message) => {
    const line = `${new Date().toISOString()} [${process.pid}] ${message}`;
    channel.appendLine(line);
    try {
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.appendFileSync(file, `${line}\n`);
    } catch { /* the channel still has it */ }
  };
}

// A real run of the remote hook with a made-up permission request. Cancel
// kills the hook, which must take the card off the island.
function testApproval(context, log) {
  const hook = path.join(context.extensionPath, 'codeisland-remote-hook.py');
  const sessionId = `codeisland-spike-${Date.now()}`;
  const folder = vscode.workspace.workspaceFolders?.[0];
  const cwd = folder ? folder.uri.fsPath : os.homedir();
  const run = (input, token) => new Promise((resolve) => {
    const child = spawn('python3', [hook], {
      cwd,
      env: { ...process.env, CODEISLAND_SOURCE: 'claude', CODEISLAND_SOCKET_PATH: relay.socketPath },
    });
    let out = '';
    child.stdout.on('data', (data) => { out += data; });
    child.on('error', (error) => resolve(`could not run python3: ${error.message}`));
    child.on('close', (code, signal) => resolve(signal ? `killed (${signal})` : out.trim()));
    token?.onCancellationRequested(() => child.kill('SIGKILL'));
    child.stdin.end(JSON.stringify(input));
  });

  return vscode.window.withProgress({
    location: vscode.ProgressLocation.Notification,
    title: 'Answer the test approval on your Mac (Cancel kills the hook)',
    cancellable: true,
  }, async (_progress, token) => {
    const started = Date.now();
    const result = await run({
      hook_event_name: 'PermissionRequest', session_id: sessionId, cwd,
      tool_name: 'Bash', tool_input: { command: 'echo codeisland tunnel spike' },
    }, token);
    const seconds = ((Date.now() - started) / 1000).toFixed(1);
    log(`test approval ended after ${seconds}s: ${result || '(no answer)'}`);
    vscode.window.showInformationMessage(`After ${seconds}s: ${result || 'no answer'}`);
    await run({ hook_event_name: 'SessionEnd', session_id: sessionId, cwd });
  });
}

async function activate(context) {
  // A window with no remote has its agents on this Mac already.
  if (!vscode.env.remoteName && !process.env.CODEISLAND_SPIKE_FORCE) return;
  const log = logger(context);
  log(`remote half up: ${vscode.env.remoteName || 'local'} on ${os.hostname()} (${process.platform})`);

  relay = createRelay({
    log,
    forward: (id, payload, waits) =>
      vscode.commands.executeCommand('codeislandSpike.local.hook', { id, payload, waits }),
    cancel: (id) => vscode.commands.executeCommand('codeislandSpike.local.cancel', { id }),
  });

  const command = (name, action) => context.subscriptions.push(
    vscode.commands.registerCommand(name, async () => {
      try {
        return await action();
      } catch (error) {
        log(`${name}: ${error.message}`);
        vscode.window.showErrorMessage(error.message);
      }
    }));
  command('codeislandSpike.testApproval', () => testApproval(context, log));
  command('codeislandSpike.remote.ping', () => context.extension.packageJSON.version);
  command('codeislandSpike.installHooks', async () => {
    await context.globalState.update('hooksRemoved', false);
    const file = hooks.install(path.join(context.extensionPath, 'codeisland-remote-hook.py'));
    vscode.window.showInformationMessage(`CodeIsland spike hooks added to ${file}`);
  });
  command('codeislandSpike.uninstallHooks', async () => {
    await context.globalState.update('hooksRemoved', true);
    const file = hooks.uninstall();
    vscode.window.showInformationMessage(`CodeIsland spike hooks removed from ${file}`);
  });
  context.subscriptions.push({ dispose: () => relay.dispose() });
  if (vscode.env.remoteName && !context.globalState.get('hooksRemoved')) {
    try {
      log(`hooks in ${hooks.install(path.join(context.extensionPath, 'codeisland-remote-hook.py'))}`);
    } catch (error) {
      log(`hooks not added: ${error.message}`);
      vscode.window.showWarningMessage(`CodeIsland: ${error.message}`);
    }
  }

  await relay.start();
  try {
    const local = await vscode.commands.executeCommand('codeislandSpike.local.hello');
    log(`local half answered: ${JSON.stringify(local)}`);
  } catch (error) {
    log(`local half not reachable: ${error.message}`);
    vscode.window.showWarningMessage('CodeIsland spike: install the local half on your Mac.');
  }
}

module.exports = { activate, deactivate: () => relay?.dispose() };
