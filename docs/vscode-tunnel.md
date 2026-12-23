# VS Code Remote Tunnels support

Status: proposal. CodeIsland itself is unchanged. A throwaway
[prototype](../prototypes/vscode-tunnel/README.md) of the relay has run across a
real tunnel.

## Problem

An agent (Claude Code, Codex, …) runs on a machine reached with VS Code Remote
Tunnels, on a different network from the Mac. Its session should appear on the
island, and its permission requests and questions should be answerable there.
This has to work for a dev container opened through a tunnel too.

## Why it does not work today

Hooks on the remote machine write to a Unix socket there,
`/tmp/codeisland-<uid>/island.sock` (see
[hook-edge-protocol.md](hook-edge-protocol.md)). The only thing that puts an
island behind that socket is `ssh -N -R`, run by `SSHForwarder`. The installer
also reaches the machine only through `ssh` (`RemoteInstaller.runSSH`).

A tunnel gives the Mac no SSH route, so there is no socket to write to and no
way to install the hooks. The connection that does exist belongs to VS Code.

## Options

| Option | Needs on each machine | Verdict |
|---|---|---|
| **A. VS Code extension relay** | The extension | **Recommended.** Uses the connection VS Code already has |
| B. Microsoft `devtunnel` forwarding port 22 | `sshd` and `devtunnel` | No code, works with the existing SSH host type. A second tunnel to run per machine. Not tested |
| C. A VPN (Tailscale, ZeroTier) | The VPN and `sshd` | No code. Not possible where the network cannot be changed |
| D. The Mac listens on a public endpoint | Nothing | Rejected: exposes approve/deny to the internet |
| E. VS Code port forwarding | Nothing | Forwards remote ports to the client. The other direction is not documented |

## What the user does

Nothing in VS Code's extension list, and nothing to copy to a machine.

1. Turn on **VS Code tunnels** in CodeIsland. The app, which carries both
   halves, installs the local one with `code --install-extension`.
2. Open a tunnel window and choose **Set Up** when asked. The local half, which
   carries the remote one, installs it on that machine with
   `workbench.extensions.installExtension`. VS Code puts a workspace extension on
   the remote. The hooks follow.

Something still has to run on the remote, as with SSH hosts: that is where the
agent's hooks fire. It is only the installing that goes away.

Both halves must declare `untrustedWorkspaces` support: without it, the install
command waits on a workspace trust prompt.

## Design (option A)

```
agent hook
  → codeisland-remote-hook.py        (remote, as today)
  → /tmp/codeisland-<uid>/island.sock
  → remote half: workspace extension (remote or dev container)
  → VS Code command, over the tunnel
  → local half: UI extension         (Mac)
  → the host's own socket
  → HookServer                       (CodeIsland)
```

An extension that runs on the UI side and one that runs on the workspace side
can call each other's commands, wherever each runs
([Supporting Remote Development](https://code.visualstudio.com/api/advanced-topics/remote-extensions)).
Arguments are serialized as JSON. Dev containers over a tunnel are a
[supported setup](https://code.visualstudio.com/docs/remote/tunnels), and the
workspace half then runs inside the container, beside the agent.

### Remote half (`extensionKind: ["workspace"]`)

- Makes `/tmp/codeisland-<uid>/` (0700) and listens on `island.sock` in it. The
  remote hook's owner and peer checks pass, as both run as the same user.
- Reads each request to the hook's half-close. A hook that waits for nothing
  (`_edge.waits` false) is closed at once, so a tool step never waits for a
  round trip to the Mac.
- Passes the request to the local half with a command. For a hook that waits,
  the command resolves with the island's answer.
- Runs the installer's commands when CodeIsland asks.
- **On any failure, closes without a reply.** The agent then asks in its own
  way. The relay never makes up an allow or a deny.
- With several windows on one machine, only one can listen. The newest takes the
  socket, even from one that still answers: after a reload VS Code can keep the
  old copy running with no way back to the Mac. The others put the socket back
  if it disappears.

### Local half (`extensionKind: ["ui"]`)

- Keeps one control connection to CodeIsland, at
  `$TMPDIR/codeisland-hosts/control.sock` (new; the folder is already private
  to the Mac's user).
- Says which remote its window is on, and gets that host's socket path.
- For each request, opens a connection to that socket, writes, half-closes and
  returns the reply. When the remote hook dies, destroys the connection, which
  is what `HookPeerWatch` already detects.

### CodeIsland

- `RemoteHost` gains a kind: `ssh` (default, so saved hosts still decode) or
  `vscode`.
- A machine set up from a window appears under **Settings → Remote**, and only
  an allowed one gets a socket.
- `RemoteHookSockets` works unchanged, so the host is named by the socket, and
  the existing size and connection limits apply. So does the folder filter.
- `RemoteInstaller` already sends every command through `runSSH`. Making that a
  transport with two implementations (SSH, VS Code) reuses the install scripts.
- A window that closes reports the host disconnected, as a dropped SSH tunnel
  does.

## The main technical problem: a hook that dies while waiting

An approval card must go away when its hook is killed or the question is
answered in the editor. CodeIsland detects this with `kqueue` on the socket. The
remote relay has no such call in Node: after the hook's half-close, Node reports
nothing when the hook dies.

Tested on macOS with Node 25:

| Relay behaviour after the hook is killed | What Node reports |
|---|---|
| Only waits | Nothing |
| Writes a byte now and then | `EPIPE`, then `close` |

So the relay writes a space every few seconds while a hook waits. The remote
hook must then strip the reply before printing it: in `_send_event`,
`codeisland-remote-hook.py`, and bump its version. A reply of only spaces must
count as no reply.

The prototype's tests show the same on Linux (Node 22, in a container).

## Limits

- Events arrive only while a desktop VS Code window is connected to the remote.
  Sessions running with no window open are not seen.
- `vscode.dev` in a browser cannot work: nothing runs on the Mac.
- Linux and macOS remotes with `python3`. Windows remotes are out of scope.
- Clicking a card should raise the VS Code window. `TerminalActivator.activate`
  returns early for remote sessions, so the `vscode` host kind needs its own
  jump: the window whose title holds the session's folder name.
- Do not add one machine both as an SSH host and as a VS Code host: they share
  the socket path, and the SSH connect removes whatever is there.
- A session that ends while its window is reloading or disconnected never sends
  `SessionEnd` to the Mac, and CodeIsland cannot check a process on another
  machine. It stays on the island, idle, until session cleanup removes it. The
  `vscode` host kind should drop a machine's sessions when its window
  disconnects and restore the live ones on reconnect. The prototype does neither.

## Security

- A host is allowed once, by the user, on the Mac.
- Anything that can call VS Code commands in that window can send events in that
  host's name. It cannot name another host or this Mac.
- The install sends code from the Mac to the remote, as the SSH install does.
- The control socket must be reachable only by the Mac's user.

## Plan

1. **Spike** ([prototypes/vscode-tunnel](../prototypes/vscode-tunnel/README.md)).
   A throwaway two-half extension, tried on a real tunnel and a dev container.
   It must answer:
   - Can a command stay pending for hours across the two extension hosts?
   - What happens to it when the window closes or the tunnel drops?
   - Does the local half see the remote's name (the workspace URI authority)?
     If not, the remote half sends it.
   - Is hook death detected on Linux as on macOS?
   - Does the install from the local half reach the tunnel machine and a dev
     container? (Read in VS Code's source and tried in a local window only.)
2. **Relay.** The extension (`vscode-extension/`), the host kind, the control
   socket, and events shown on the island.
3. **Approvals.** Held requests, keepalive, the hook's strip, cancellation.
4. **Install.** The transport for `RemoteInstaller`, and Settings UI.
5. **Release.** Ship the extension with the app, and document it in both READMEs.

Tests: the relay against a fake island socket (half-close, hook death, window
loss); Swift tests for the host kind's decoding, the allow step and the
installer transport, using the existing stand-ins.
