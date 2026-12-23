// UI half: runs on the Mac, beside CodeIsland.
'use strict';
const vscode = require('vscode');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { createForwarder } = require('./forward');

let forwarder = null;

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// The remote half's version, or false when there is none.
async function remoteHalfVersion() {
  for (let attempt = 0; attempt < 3; attempt++) {
    try {
      return await vscode.commands.executeCommand('codeislandSpike.remote.ping');
    } catch {
      await sleep(5000); // it may still be starting
    }
  }
  return false;
}

// 0.0.3 and before answered ping with `true`: older than any version.
function isOlder(found, bundled) {
  if (typeof found !== 'string') return true;
  return found.localeCompare(bundled, undefined, { numeric: true }) < 0;
}

// One prompt per remote window with no remote half, or an old one. Nothing is put on a
// machine without a yes. VS Code installs a workspace extension on the remote.
async function offerSetup(context, machine, log) {
  // SSH hosts have their own route: Settings → Remote in CodeIsland.
  if (['ssh-remote', 'wsl', undefined].includes(vscode.env.remoteName)) return;
  if (context.globalState.get(`never:${machine}`)) return;
  const bundled = fs.readFileSync(path.join(context.extensionPath, 'remote-version'), 'utf8').trim();
  const found = await remoteHalfVersion();
  if (found && !isOlder(found, bundled)) return;
  const action = found ? 'Update' : 'Set Up';
  const choice = await vscode.window.showInformationMessage(found
    ? 'The CodeIsland helper on this machine is out of date.'
    : 'Show this machine on CodeIsland? This installs a helper there and adds hooks to its Claude Code settings.',
    action, 'Never Here');
  if (choice === 'Never Here') await context.globalState.update(`never:${machine}`, true);
  if (choice !== action) return;
  log('installing the remote half');
  try {
    await vscode.commands.executeCommand('workbench.extensions.installExtension',
      vscode.Uri.file(path.join(context.extensionPath, 'remote.vsix')));
    log('installed the remote half');
  } catch (error) {
    log(`remote half install failed: ${error.message}`);
    vscode.window.showErrorMessage(`CodeIsland setup failed: ${error.message}`);
    return;
  }
  // An update only takes effect after a reload; a first install may not need one.
  if (!found && await remoteHalfVersion()) return;
  if (await vscode.window.showInformationMessage('Reload to finish CodeIsland setup.', 'Reload Window')) {
    await vscode.commands.executeCommand('workbench.action.reloadWindow');
  }
}

function activate(context) {
  const channel = vscode.window.createOutputChannel('CodeIsland Spike (local)');
  const file = path.join(os.homedir(), '.codeisland', 'spike-local.log');
  const log = (message) => {
    const line = `${new Date().toISOString()} [${process.pid}] ${message}`;
    channel.appendLine(line);
    try {
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.appendFileSync(file, `${line}\n`);
    } catch { /* the channel still has it */ }
  };

  forwarder = createForwarder();
  // What this side can see of the window's remote (open question 3).
  const window = () => {
    const folder = vscode.workspace.workspaceFolders?.[0];
    return {
      platform: process.platform,
      remoteName: vscode.env.remoteName || null,
      scheme: folder?.uri.scheme || null,
      authority: folder?.uri.authority || null,
    };
  };
  log(`local half up: ${JSON.stringify(window())}, island at ${forwarder.socketPath}`);
  const seen = window();
  offerSetup(context, seen.authority || seen.remoteName, log).catch((error) => log(error.message));

  context.subscriptions.push(
    channel,
    vscode.commands.registerCommand('codeislandSpike.local.hello', window),
    vscode.commands.registerCommand('codeislandSpike.local.hook', async ({ id, payload, waits }) => {
      const started = Date.now();
      try {
        const reply = await forwarder.send(id, payload);
        if (waits) log(`request ${id} closed after ${(Date.now() - started) / 1000}s, ${reply.trim().length} bytes`);
        return reply;
      } catch (error) {
        log(`island unreachable: ${error.message}`);
        throw error;
      }
    }),
    vscode.commands.registerCommand('codeislandSpike.local.cancel', ({ id }) => {
      log(`cancel ${id}: ${forwarder.cancel(id) ? 'closed' : 'not pending'}`);
    }),
    { dispose: () => { log(`local half closing, ${forwarder.pendingCount()} pending`); forwarder.dispose(); } },
  );
}

module.exports = { activate, deactivate: () => forwarder?.dispose() };
