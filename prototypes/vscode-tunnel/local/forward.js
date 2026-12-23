// The Mac end: gives each request to the island on a connection of its own.
// No VS Code here, so the tests can drive it.
'use strict';
const net = require('net');

function defaultIslandSocket() {
  return process.env.CODEISLAND_SPIKE_ISLAND_SOCKET || `/tmp/codeisland-${process.getuid()}.sock`;
}

// SPIKE ONLY. The island's main socket answers anything naming a remote host
// with nothing, so the claims go and the session shows as one of this Mac's.
// The real feature gives each host a socket of its own instead.
function asLocal(text) {
  const payload = JSON.parse(text);
  delete payload._remote_host_id;
  delete payload._remote_host_name;
  if (payload._edge) delete payload._edge.host;
  // The session lives in a VS Code window: a click on its card goes there,
  // matched by folder name, instead of to a terminal.
  payload._term_app = 'vscode';
  payload._term_bundle = 'com.microsoft.VSCode';
  return JSON.stringify(payload);
}

function createForwarder({ socketPath = defaultIslandSocket() } = {}) {
  const pending = new Map();

  function send(id, text) {
    return new Promise((resolve, reject) => {
      const data = asLocal(text);
      const socket = net.createConnection({ path: socketPath, allowHalfOpen: true });
      const chunks = [];
      pending.set(id, socket);
      socket.once('connect', () => socket.end(data)); // half-close: request done
      socket.on('data', (chunk) => chunks.push(chunk));
      socket.once('end', () => { resolve(Buffer.concat(chunks).toString('utf8')); socket.destroy(); });
      socket.once('error', reject);
      socket.once('close', () => { pending.delete(id); resolve(''); });
    });
  }

  // Closing the connection is how the island learns the hook is gone.
  function cancel(id) {
    const socket = pending.get(id);
    if (socket) socket.destroy();
    return !!socket;
  }

  function dispose() {
    for (const socket of pending.values()) socket.destroy();
  }

  return { send, cancel, dispose, socketPath, pendingCount: () => pending.size };
}

module.exports = { createForwarder, asLocal };
