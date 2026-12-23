// Adds the spike's Claude Code hooks on the remote machine, and takes them away.
'use strict';
const fs = require('fs');
const os = require('os');
const path = require('path');

const MARKER = '/.codeisland/spike/';
const EVENTS = ['SessionStart', 'UserPromptSubmit', 'PreToolUse', 'PostToolUse',
  'PermissionRequest', 'Notification', 'Stop', 'SessionEnd'];

const hookPath = (home = os.homedir()) => path.join(home, '.codeisland', 'spike', 'codeisland-remote-hook.py');

function settingsPath(home = os.homedir(), configDir = process.env.CLAUDE_CONFIG_DIR) {
  return path.join(configDir || path.join(home, '.claude'), 'settings.json');
}

// Invalid JSON throws here, before anything is written.
function read(file) {
  return fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8')) : {};
}

const commandsOf = (entry) => (entry.hooks || []).map((h) => String(h.command || ''));

function withoutSpike(settings) {
  const hooks = {};
  for (const [event, entries] of Object.entries(settings.hooks || {})) {
    const kept = entries.filter((e) => !commandsOf(e).some((c) => c.includes(MARKER)));
    if (kept.length) hooks[event] = kept;
  }
  const result = { ...settings, hooks };
  if (!Object.keys(hooks).length) delete result.hooks;
  return result;
}

function install(bundledHook, { home = os.homedir(), configDir } = {}) {
  const file = settingsPath(home, configDir);
  const settings = withoutSpike(read(file));
  const other = Object.values(settings.hooks || {}).flat()
    .some((e) => commandsOf(e).some((c) => c.toLowerCase().includes('codeisland')));
  if (other) {
    throw new Error(`${file} already has CodeIsland hooks (an SSH install?). Remove them first.`);
  }

  const target = hookPath(home);
  fs.mkdirSync(path.dirname(target), { recursive: true });
  fs.copyFileSync(bundledHook, target);

  const original = fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : null;
  const command = `CODEISLAND_SOURCE=claude python3 '${target}'`;
  const hooks = { ...(settings.hooks || {}) };
  for (const event of EVENTS) {
    const timeout = event === 'PermissionRequest' ? 86400 : 60;
    hooks[event] = [...(hooks[event] || []), { matcher: '*', hooks: [{ type: 'command', command, timeout }] }];
  }
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const next = `${JSON.stringify({ ...settings, hooks }, null, 2)}\n`;
  if (next === original) return file;
  if (original !== null && !original.includes(MARKER)) {
    fs.writeFileSync(`${file}.codeisland-spike.bak`, original);
  }
  fs.writeFileSync(file, next);
  return file;
}

function uninstall({ home = os.homedir(), configDir } = {}) {
  const file = settingsPath(home, configDir);
  if (fs.existsSync(file)) {
    fs.writeFileSync(file, `${JSON.stringify(withoutSpike(read(file)), null, 2)}\n`);
  }
  fs.rmSync(path.dirname(hookPath(home)), { recursive: true, force: true });
  return file;
}

module.exports = { install, uninstall };
