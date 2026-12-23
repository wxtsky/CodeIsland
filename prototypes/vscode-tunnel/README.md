# VS Code tunnel prototype

A throwaway spike for [docs/vscode-tunnel.md](../../docs/vscode-tunnel.md): can
two small extensions carry hooks and approvals from a tunnel machine to the
island? Not for release, and no change to CodeIsland itself.

```
remote hook → remote half → VS Code tunnel → local half → CodeIsland's main socket
```

One shortcut: CodeIsland's main socket refuses anything naming a remote host, so
the local half removes those fields. **Test sessions show as sessions of this
Mac.** The real feature gives each host a socket of its own.

## Build and test

```bash
./package.sh                  # build/codeisland-spike-{local,remote}.vsix
node --test test/relay.test.js
```

## Run it on a tunnel machine

The remote needs `python3`. CodeIsland must be running on the Mac.

1. **Mac, once:** run **Extensions: Install from VSIX…** and pick
   `build/codeisland-spike-local.vsix`. It carries the remote half.
2. Open a window on the tunnel machine. Choose **Set Up**
   when asked. This installs the remote half there and adds Claude Code hooks to
   its `settings.json` (a copy is kept). Reload if asked.
3. Run **CodeIsland Spike: Send Test Approval**. A card for
   `echo codeisland tunnel spike` should show on the island. It runs nothing.

## What to try

| # | Do | Expected |
|---|---|---|
| 1 | Send a test approval, answer it on the island | A notification in VS Code shows the decision |
| 2 | Send one, press **Cancel** on the VS Code notification | The card disappears within a few seconds |
| 3 | Send one, wait an hour or more, answer | Still answered |
| 4 | Send one, close the window | The card disappears |
| 5 | Send one, turn the Mac's Wi-Fi off for a minute, then on | Unknown. This is what we want to learn |

For a real agent, start a new Claude Code session on the remote. Hooks are not
added if CodeIsland hooks are already installed on that machine.

## Logs

- Mac: `~/.codeisland/spike-local.log`. Its first lines show what the Mac half
  can see of the remote's name.
- Remote: `~/.codeisland/spike-remote.log`.

They hold event names, timings and ids, not prompts or commands. The test
approval's answer is logged.

## Remove it

Run **CodeIsland Spike: Remove Claude Hooks** on the remote, then uninstall both
extensions.

## Results so far

| Question | Result |
|---|---|
| Relay, real remote hook, stand-in island | 9 tests pass (macOS; Linux container, Node 22) |
| Both packages in VS Code 1.151, one local window | Approval round trip worked |
| Running CodeIsland holds a relayed approval, drops it when the hook is killed | Yes (connection level; card not checked by eye) |
| Real tunnel, Linux remote: test approval | Card showed on the island; clicking it raised the VS Code window; Allow and Deny reached VS Code (also after the fix below) |
| Reload leaving the old remote half running | It kept the socket and lost events. Fixed: the newest window takes it |
| Waiting hook killed, over a real tunnel | The relay noticed and the Mac closed the request |
| Hours-long wait, dropped network over a real tunnel | Not yet tried |
| A real Claude Code approval over a real tunnel | Card showed; Allow on the island answered it |
| Dev container | Not yet tried |
