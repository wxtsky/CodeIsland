// The real remote hook → relay → forwarder → a stand-in island, without VS Code.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const net = require('net');
const os = require('os');
const path = require('path');
const { spawn, execFileSync } = require('child_process');
const { createRelay } = require('../remote/relay');
const hooks = require('../remote/hooks');
const { createForwarder, asLocal } = require('../local/forward');

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ci-'));
const hook = path.join(root, 'hook.py');
execFileSync('python3', ['-I', path.join(__dirname, '../patch-hook.py'),
  path.join(__dirname, '../../../Sources/CodeIsland/Resources/codeisland-remote-hook.py'), hook]);
test.after(() => fs.rmSync(root, { recursive: true, force: true }));

const ALLOW = '{"hookSpecificOutput":{"decision":{"behavior":"allow"}}}';
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function until(check, what) {
  for (let i = 0; i < 100; i++) {
    if (check()) return;
    await sleep(50);
  }
  assert.fail(`timed out: ${what}`);
}

// answerAfter: ms before the stand-in island answers a waiting hook.
async function island(t, name, answerAfter) {
  const socketPath = path.join(root, `${name}.sock`);
  const seen = { requests: [], gone: 0 };
  const server = net.createServer({ allowHalfOpen: true }, (socket) => {
    let text = '';
    let answered = false;
    socket.on('data', (d) => { text += d; });
    socket.on('error', () => {});
    socket.on('close', () => { if (!answered) seen.gone++; });
    socket.on('end', () => {
      const payload = JSON.parse(text);
      seen.requests.push(payload);
      const answer = () => { answered = true; socket.end(payload._edge.waits ? ALLOW : '{}'); };
      if (!payload._edge.waits) answer();
      else if (answerAfter !== null) setTimeout(answer, answerAfter);
      // Held: notice the peer leaving, as the island's kqueue watch does.
      else {
        const poll = setInterval(() => socket.write(' '), 20);
        socket.on('close', () => clearInterval(poll));
      }
    });
  });
  await new Promise((r) => server.listen(socketPath, r));
  t.after(() => server.close());
  return { socketPath, seen };
}

async function relayTo(t, name, islandPath) {
  const forwarder = createForwarder({ socketPath: islandPath });
  const relay = createRelay({
    socketPath: path.join(root, name, 'island.sock'),
    keepaliveMs: 50,
    forward: (id, text) => forwarder.send(id, text),
    cancel: (id) => forwarder.cancel(id),
  });
  await relay.start();
  t.after(() => { relay.dispose(); forwarder.dispose(); });
  return { relay, forwarder };
}

function runHook(socketPath, input) {
  const child = spawn('python3', ['-I', hook], {
    env: { ...process.env, CODEISLAND_SOURCE: 'claude', CODEISLAND_SOCKET_PATH: socketPath },
  });
  let out = '';
  child.stdout.on('data', (d) => { out += d; });
  const done = new Promise((r) => child.on('close', () => r(out)));
  child.stdin.end(JSON.stringify(input));
  return { child, done };
}

const approval = { hook_event_name: 'PermissionRequest', session_id: 's1', tool_name: 'Bash' };
const toolStep = { hook_event_name: 'PreToolUse', session_id: 's1', tool_name: 'Bash' };

test('an answer reaches the hook exactly, keepalive spaces stripped', async (t) => {
  const { socketPath, seen } = await island(t, 'a', 400);
  const { relay } = await relayTo(t, 'ra', socketPath);
  assert.strictEqual(await runHook(relay.socketPath, approval).done, `${ALLOW}\n`);
  assert.strictEqual(seen.requests[0]._edge.host, undefined);
});

test('an event nobody waits on is delivered and prints nothing', async (t) => {
  const { socketPath, seen } = await island(t, 'b', 0);
  const { relay } = await relayTo(t, 'rb', socketPath);
  assert.strictEqual(await runHook(relay.socketPath, toolStep).done, '');
  await until(() => seen.requests.length === 1, 'delivery');
});

test('a killed hook closes its request at the island', async (t) => {
  const { socketPath, seen } = await island(t, 'c', null);
  const { relay, forwarder } = await relayTo(t, 'rc', socketPath);
  const { child } = runHook(relay.socketPath, approval);
  await until(() => seen.requests.length === 1, 'request');
  assert.strictEqual(seen.gone, 0);
  child.kill('SIGKILL');
  await until(() => seen.gone === 1, 'island noticing');
  assert.strictEqual(forwarder.pendingCount(), 0);
});

test('with no island the hook gets no answer of any kind', async (t) => {
  const { relay } = await relayTo(t, 'rd', path.join(root, 'absent.sock'));
  assert.strictEqual(await runHook(relay.socketPath, approval).done, '');
});

test('a newer window takes over from one that still answers', async (t) => {
  const { socketPath } = await island(t, 'e', 0);
  // The stale one: listening, but its way to the Mac is gone.
  const stale = createRelay({
    socketPath: path.join(root, 're', 'island.sock'), standbyMs: 50,
    forward: async () => { throw new Error('Channel has been closed'); }, cancel: () => {},
  });
  t.after(() => stale.dispose());
  await stale.start();
  const newer = await relayTo(t, 're', socketPath);
  await sleep(150); // the stale one must not take it back
  assert.strictEqual(await runHook(newer.relay.socketPath, approval).done, `${ALLOW}\n`);
});

test('a window still running takes the socket back when the newer one closes', async (t) => {
  const older = createRelay({
    socketPath: path.join(root, 'rf', 'island.sock'), standbyMs: 50,
    forward: async () => ALLOW, cancel: () => {},
  });
  t.after(() => older.dispose());
  await older.start();
  const newer = createRelay({
    socketPath: older.socketPath, forward: async () => '', cancel: () => {},
  });
  await newer.start();
  newer.dispose();
  await until(() => fs.existsSync(older.socketPath), 'takeover');
  assert.strictEqual(await runHook(older.socketPath, approval).done, `${ALLOW}\n`);
});

test('claims of a remote host are removed', () => {
  const out = JSON.parse(asLocal(JSON.stringify(
    { _remote_host_id: 'x', _remote_host_name: 'y', _edge: { host: {}, waits: false } })));
  assert.deepStrictEqual(out,
    { _edge: { waits: false }, _term_app: 'vscode', _term_bundle: 'com.microsoft.VSCode' });
});

test('installing hooks keeps what was there, and removing restores it', () => {
  const home = path.join(root, 'home');
  const settings = path.join(home, '.claude', 'settings.json');
  const before = { model: 'x', hooks: { Stop: [{ hooks: [{ type: 'command', command: 'say done' }] }] } };
  fs.mkdirSync(path.dirname(settings), { recursive: true });
  fs.writeFileSync(settings, JSON.stringify(before));

  hooks.install(hook, { home });
  hooks.install(hook, { home }); // twice changes nothing more
  const installed = JSON.parse(fs.readFileSync(settings));
  assert.strictEqual(installed.hooks.Stop.length, 2);
  assert.strictEqual(installed.hooks.PermissionRequest.length, 1);

  assert.deepStrictEqual(JSON.parse(fs.readFileSync(`${settings}.codeisland-spike.bak`)), before);

  hooks.uninstall({ home });
  assert.deepStrictEqual(JSON.parse(fs.readFileSync(settings)), before);
});

test('hooks are not added beside CodeIsland hooks already there', () => {
  const home = path.join(root, 'home2');
  const settings = path.join(home, '.claude', 'settings.json');
  const before = JSON.stringify({ hooks: { Stop: [{ hooks: [{ command: '~/.codeisland/codeisland-remote-hook.py' }] }] } });
  fs.mkdirSync(path.dirname(settings), { recursive: true });
  fs.writeFileSync(settings, before);
  assert.throws(() => hooks.install(hook, { home }), /already has CodeIsland hooks/);
  assert.strictEqual(fs.readFileSync(settings, 'utf8'), before);
});
