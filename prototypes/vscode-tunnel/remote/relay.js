// The remote end: listens where the remote hook already writes, and hands each
// request to `forward`. No VS Code here, so the tests can drive it.
'use strict';
const net = require('net');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const MAX_REQUEST_BYTES = 1024 * 1024; // the island's limit for a remote host

function defaultSocketPath() {
  return process.env.CODEISLAND_SPIKE_REMOTE_SOCKET || `/tmp/codeisland-${process.getuid()}/island.sock`;
}

// The folder must be this user's alone: the hook trusts what listens in it.
function prepareFolder(folder) {
  try {
    fs.mkdirSync(folder, { mode: 0o700 });
  } catch (error) {
    if (error.code !== 'EEXIST') throw error;
  }
  const info = fs.lstatSync(folder);
  if (!info.isDirectory() || info.uid !== process.getuid()) {
    throw new Error(`${folder} is not a folder of this user's`);
  }
  if (info.mode & 0o077) fs.chmodSync(folder, 0o700);
}

/**
 * forward(id, text, waits) resolves with the island's reply ('' for none).
 * cancel(id) says the hook behind a waiting request is gone.
 */
function createRelay({ socketPath = defaultSocketPath(), forward, cancel, log = () => {},
  keepaliveMs = 2000, standbyMs = 5000 }) {
  let server = null;
  let standbyTimer = null;
  let disposed = false;
  const open = new Set();

  function onConnection(socket) {
    open.add(socket);
    socket.once('close', () => open.delete(socket));
    socket.on('error', () => {}); // followed by 'close'
    const chunks = [];
    let size = 0;
    socket.on('data', (chunk) => {
      size += chunk.length;
      if (size > MAX_REQUEST_BYTES) socket.destroy();
      else chunks.push(chunk);
    });
    socket.once('end', () => handle(socket, Buffer.concat(chunks).toString('utf8')));
  }

  function handle(socket, text) {
    let payload;
    try {
      payload = JSON.parse(text);
    } catch {
      socket.destroy(); // a liveness probe, or not a hook
      return;
    }
    const id = crypto.randomUUID();
    const event = String(payload.hook_event_name || payload.event || '?');
    const waits = !!(payload._edge && payload._edge.waits === true);
    const started = Date.now();
    const took = () => `${((Date.now() - started) / 1000).toFixed(1)}s`;

    if (!waits) {
      // Nothing to print: the hook must not wait for the trip to the Mac.
      socket.end();
      Promise.resolve(forward(id, text, false))
        .then(() => log(`${event} delivered in ${took()}`))
        .catch((error) => log(`${event} lost: ${error.message}`));
      return;
    }

    log(`${event} waiting (${id})`);
    let done = false;
    // Node says nothing when a hook that half-closed dies, until a write
    // fails. The hook strips these spaces from the reply.
    const keepalive = setInterval(() => socket.write(' '), keepaliveMs);
    const finish = () => { done = true; clearInterval(keepalive); };
    socket.once('close', () => {
      if (done) return;
      finish();
      log(`${event} hook gone after ${took()} (${id})`);
      Promise.resolve(cancel(id)).catch((error) => log(`cancel failed: ${error.message}`));
    });
    Promise.resolve(forward(id, text, true)).then((reply) => {
      if (done) return;
      finish();
      log(`${event} answered after ${took()}, ${reply ? 'with a reply' : 'no reply'}`);
      if (reply) socket.end(reply);
      else socket.destroy();
    }, (error) => {
      if (done) return;
      finish();
      log(`${event} failed after ${took()}: ${error.message}`);
      socket.destroy(); // never an answer of our own: the agent asks itself
    });
  }

  function listenOnce() {
    return new Promise((resolve, reject) => {
      const candidate = net.createServer({ allowHalfOpen: true }, onConnection);
      candidate.once('error', reject);
      candidate.listen(socketPath, () => resolve(candidate));
    });
  }

  // The newest window takes the socket, even from one that still answers: after
  // a reload VS Code can keep the old one running with no way back to the Mac.
  async function take() {
    prepareFolder(path.dirname(socketPath));
    server?.close(); // first: closing removes whatever file is at the path
    server = null;
    fs.rmSync(socketPath, { force: true });
    server = await listenOnce();
    log(`listening on ${socketPath}`);
  }

  // Whoever closes takes the file with it, so one still running puts it back.
  function watch() {
    if (disposed) return;
    standbyTimer = setTimeout(async () => {
      try {
        if (!fs.existsSync(socketPath) && !disposed) await take();
      } catch (error) {
        log(error.message);
      }
      watch();
    }, standbyMs);
  }

  async function start() {
    if (disposed) return;
    await take();
    watch();
  }

  function dispose() {
    disposed = true;
    clearTimeout(standbyTimer);
    for (const socket of open) socket.destroy();
    if (server) server.close(); // removes the socket file
    server = null;
  }

  return { start, dispose, socketPath };
}

module.exports = { createRelay, defaultSocketPath };
