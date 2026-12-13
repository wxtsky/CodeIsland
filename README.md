<h1 align="center">
  <img src="logo.png" width="56" height="56" alt="CodeIsland logo" valign="middle">&nbsp;
  CodeIsland
</h1>

<p align="center">
  <b>Your AI coding agents, live in the MacBook notch.</b><br>
  See what every agent is doing, approve tool calls and answer its questions — without leaving the window you're in.
</p>

<p align="center">
  <a href="https://github.com/wxtsky/CodeIsland/releases/latest"><img src="https://img.shields.io/github/v/release/wxtsky/CodeIsland?style=flat-square&color=4c8bf5&label=release" alt="Latest release"></a>
  <a href="https://github.com/wxtsky/CodeIsland/releases"><img src="https://img.shields.io/github/downloads/wxtsky/CodeIsland/total?style=flat-square&color=2ea44f" alt="Downloads"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-111111?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+">
  <a href="https://apps.apple.com/us/app/code-island-buddy/id6773881129"><img src="https://img.shields.io/badge/iPhone%20%26%20Watch-Buddy-0d96f6?style=flat-square&logo=appstore&logoColor=white" alt="Code Island Buddy on the App Store"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/wxtsky/CodeIsland?style=flat-square&color=8250df" alt="MIT license"></a>
  <a href="https://github.com/wxtsky/CodeIsland/stargazers"><img src="https://img.shields.io/github/stars/wxtsky/CodeIsland?style=flat-square&color=e3b341" alt="GitHub stars"></a>
</p>

<p align="center">
  <a href="#installation">Install</a> •
  <a href="#highlights">Highlights</a> •
  <a href="#supported-tools">Supported tools</a> •
  <a href="#how-it-works">How it works</a> •
  <a href="#build-from-source">Build</a>
  <br>
  <b>English</b> | <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <img src="docs/images/readme-hero.png" width="760" alt="CodeIsland expanded from the MacBook notch, showing Claude Code, Codex, Cursor and Gemini CLI sessions">
</p>

## Why CodeIsland?

Coding agents spend a lot of time either working or waiting on you — and you only find out by switching to their window. CodeIsland turns the notch into a live status bar for all of them: which session is thinking, which one needs an approval, which one just finished. Approve the tool call or answer the question right there, or click once to jump to the exact terminal tab.

It works with **30+ AI coding tools**, installs its hooks for you, and keeps everything on your Mac.

## Highlights

<table>
<tr>
<td width="50%" valign="top">

**👀 See everything at a glance**

- Live status, current tool and latest reply for every session; finished replies render as Markdown (lists, tables, code)
- The agent's own task checklist as a progress bar, Claude Code's "while you were away" recap, and (opt-in) model + reasoning effort
- Git branch and worktree on each card; group sessions by project or tool
- Claude usage stats, plus opt-in plan limits (5-hour and weekly)
- A pixel-art mascot per tool, animated by what the agent is doing

</td>
<td width="50%" valign="top">

**✋ Act without switching windows**

- Approve, deny or always-allow tool calls; answer multi-question prompts
- One click to the exact terminal tab, IDE window, or tmux / zellij / Herdr pane
- Global shortcuts for approve, deny, skip and jump
- Auto-proceed for agents you already run in YOLO / Turbo mode

</td>
</tr>
<tr>
<td width="50%" valign="top">

**🧘 Stays out of your way**

- Smart suppress: no ping while you're already looking at that session's tab
- Quiet hours, per-event 8-bit sounds, a "glance dot" completion mode
- Hides in full screen, steps around menu-bar icons, adjustable open/close speed
- Silence rules for directories you never want to hear about
- Mutes itself while the screen is locked or asleep; a failed tool call no longer rings the error sound, only a turn that dies does
- Opt-in follow-up reminders for approvals, questions and finished work you haven't looked at yet

</td>
<td width="50%" valign="top">

**🌐 Beyond this Mac**

- SSH remote hosts — server sessions show up next to local ones
- iPhone & Apple Watch Buddy: Dynamic Island, Lock Screen, StandBy
- An ESP32 desk buddy over Bluetooth
- Pushes to your phone or team chat — Bark, ntfy, DingTalk, Lark, WeCom, Slack, Telegram — only while you're away
- Webhook forwarding of raw events for your own automations
- 7 UI languages; signed, notarized, auto-updating

</td>
</tr>
</table>

<p align="center">
  <img src="docs/images/readme-approval.png" width="640" alt="Approval card: allow or deny a Bash command from the notch"><br>
  <sub>Approve a tool call without leaving your editor…</sub>
</p>
<p align="center">
  <img src="docs/images/readme-question.png" width="640" alt="Question card: pick an answer to the agent's question from the notch"><br>
  <sub>…or answer the agent's question right in the notch.</sub>
</p>

## Supported tools

<table>
<tr>
<td align="center" width="16%"><img src="docs/images/mascots/claude.gif" width="48" alt=""><br><sub><b>Claude Code</b></sub></td>
<td align="center" width="16%"><img src="docs/images/mascots/codex.gif" width="48" alt=""><br><sub><b>Codex</b></sub></td>
<td align="center" width="16%"><img src="docs/images/mascots/gemini.gif" width="48" alt=""><br><sub><b>Gemini CLI</b></sub></td>
<td align="center" width="16%"><img src="docs/images/mascots/cursor.gif" width="48" alt=""><br><sub><b>Grok Build (Cursor)</b></sub></td>
<td align="center" width="16%"><img src="docs/images/mascots/grok.gif" width="48" alt=""><br><sub><b>Grok Build CLI</b></sub></td>
<td align="center" width="16%"><img src="docs/images/mascots/opencode.gif" width="48" alt=""><br><sub><b>OpenCode</b></sub></td>
</tr>
<tr>
<td align="center"><img src="docs/images/mascots/qoder.gif" width="48" alt=""><br><sub><b>Qoder</b></sub></td>
<td align="center"><img src="docs/images/mascots/trae.gif" width="48" alt=""><br><sub><b>TRAE</b></sub></td>
<td align="center"><img src="docs/images/mascots/copilot.gif" width="48" alt=""><br><sub><b>Copilot CLI</b></sub></td>
<td align="center"><img src="docs/images/mascots/factory.gif" width="48" alt=""><br><sub><b>Factory Droid</b></sub></td>
<td align="center"><img src="docs/images/mascots/codebuddy.gif" width="48" alt=""><br><sub><b>CodeBuddy</b></sub></td>
<td align="center"><img src="docs/images/mascots/qwen.gif" width="48" alt=""><br><sub><b>Qwen Code</b></sub></td>
</tr>
<tr>
<td align="center"><img src="docs/images/mascots/kimi.gif" width="48" alt=""><br><sub><b>Kimi Code CLI</b></sub></td>
<td align="center"><img src="docs/images/mascots/cline.gif" width="48" alt=""><br><sub><b>Cline</b></sub></td>
<td align="center"><img src="docs/images/mascots/pi.gif" width="48" alt=""><br><sub><b>Pi / Oh My Pi</b></sub></td>
<td align="center"><img src="docs/images/mascots/hermes.gif" width="48" alt=""><br><sub><b>Hermes</b></sub></td>
<td align="center"><img src="docs/images/mascots/openclaw.gif" width="48" alt=""><br><sub><b>OpenClaw</b></sub></td>
<td align="center"><img src="Sources/CodeIsland/Resources/cli-icons/antigravity.png" width="40" alt=""><br><sub><b>Google Antigravity</b></sub></td>
</tr>
<tr>
<td align="center"><img src="docs/images/mascots/kiro.gif" width="48" alt=""><br><sub><b>Kiro CLI</b></sub></td>
<td align="center"><img src="docs/images/mascots/stepfun.gif" width="48" alt=""><br><sub><b>Step Code</b></sub></td>
<td align="center"><img src="docs/images/mascots/workbuddy.gif" width="48" alt=""><br><sub><b>WorkBuddy</b></sub></td>
<td align="center"><img src="Sources/CodeIsland/Resources/cli-icons/minimax.png" width="40" alt=""><br><sub><b>MiniMax Code</b></sub></td>
<td align="center"><img src="docs/images/mascots/dsh.gif" width="48" alt=""><br><sub><b>DeepSeek Harness</b></sub></td>
<td align="center"><img src="docs/images/mascots/aiwork.gif" width="48" alt=""><br><sub><b>AiWork</b></sub></td>
</tr>
<tr>
<td align="center"><img src="docs/images/mascots/mimo.gif" width="48" alt=""><br><sub><b>MiMo Code /<br>Xiaomi MiMo</b></sub></td>
<td align="center"><sub><b>+ more</b><br>see below ↓</sub></td>
</tr>
</table>

**Also covered:** TRAE CN, TRAE CLI (1.0 and 2.0), Qoder CN and Qoder CN IDE, Qoder App, QoderWork and Qoder CLI, Cursor CLI, CodeBuddy CN, WorkBuddy AI, Claude Desktop (Code tab, and [Cowork](#cowork)), [Gemini Desktop](#gemini-desktop), ZCode — plus any tool with Claude-style hooks, added as a **custom CLI** in Settings → Hooks.

**Using kitty?** Switching to the session's tab needs kitty's remote control socket: add `allow_remote_control socket-only` and `listen_on unix:$TMPDIR/kitty-{kitty_pid}` to `kitty.conf`, then restart kitty. Without them a click only brings kitty forward — a GUI app has no terminal of its own to control kitty through. CodeIsland only uses a `unix:` socket of your own, never a TCP address.

On Pi, the `ask_user_question` tool from `@juicesharp/rpiv-ask-user-question` is answered on the island too: pick options, tick several, or type your own answer there, and the terminal dialog closes. Its option previews stay in the terminal.

**Several accounts?** Register extra Claude Code, Codex and Grok config directories (e.g. a second `CLAUDE_CONFIG_DIR`) in **Settings → Hooks**; each gets its own hooks and status, and sessions, transcripts and usage cover all of them.

**Knows where it runs:** sessions inside **tmux**, **zellij**, **Herdr** or **T3 Code** get a chip next to the terminal badge, and click-to-jump goes to the right pane or thread.

**Approvals & questions** can be answered from the island for tools whose hooks wait for a decision — Claude Code, Codex, Gemini CLI, Qoder, Qwen Code, TRAE CLI 2.0, ZCode, OpenCode, MiMo Code / Xiaomi MiMo, Pi / Oh My Pi, DeepSeek Harness (when [configured for CodeIsland](#deepseek-harness)), Kiro CLI (V3, Kiro CLI 3.4 and later) and others; MiniMax Code for the 10 seconds mcode lets a hook wait. Tools whose hooks can't carry a decision (Google Antigravity, AiWork) are shown read-only, and approvals stay in their own UI. Copilot CLI's permission prompts (Copilot CLI 1.0.111 and later) show on the island read-only too: answer them in the terminal.

**Observer Only Mode** in **Settings → Behavior** keeps the island quiet until a turn finishes or an agent asks you a question. For example, a Bash command or MCP call follows the agent’s own permission rules. CodeIsland skips its approval card and auto-approve rules. You can still answer questions on the island where the integration supports it. Turn the mode off to use your saved approval settings again.

<details>
<summary><b>Where each integration is installed</b></summary>

<br>

CodeIsland writes these for you on launch (and repairs them if they drift); each can be switched off in **Settings → Hooks**.

| Tool | Installed into |
|------|----------------|
| Claude Code | `~/.claude/settings.json` (honours `$CLAUDE_CONFIG_DIR`) |
| Codex | `~/.codex/hooks.json` — [needs a one-time review](#codex) |
| Gemini CLI | `~/.gemini/settings.json` |
| Google Antigravity | `~/.gemini/config/hooks.json` |
| Grok Build (Cursor) / Cursor CLI | `~/.cursor/hooks.json` |
| Grok Build CLI | `~/.grok/hooks/codeisland.json` |
| Qoder (IDE and Qoder App) / Qoder CN (app and IDE) / QoderWork | `~/.qoder/`, `~/.qoder-cn/`, `~/.qoderwork/` `settings.json` |
| TRAE / TRAE CN | `~/.trae/hooks.json`, `~/.trae-cn/hooks.json` (turn on global hooks in TRAE; also importing Claude Code's hooks there makes each event arrive twice) |
| TRAE CLI 1.0 / 2.0 | `~/.trae/traecli.yaml`, `~/.trae/cli/hooks.json` — 2.0 asks you to trust the hooks once |
| Factory (Factory App and Droid CLI) | `~/.factory/settings.json`, or `~/.factory/hooks.json` for an event that file defines |
| CodeBuddy, WorkBuddy, WorkBuddy AI, Qwen Code | `~/.<tool>/settings.json` (WorkBuddy AI: `~/.workbuddy-ai/`; CodeBuddy CN uses CodeBuddy's `~/.codebuddy/`) |
| Copilot CLI | `~/.copilot/hooks/codeisland.json` |
| Kimi Code CLI | `~/.kimi-code/config.toml` (or legacy `~/.kimi/`) |
| Kiro CLI | `~/.kiro/hooks/codeisland.json` and `codeisland-approvals.json` (V3); `~/.kiro/agents/codeisland.json` for V2 — launch with `kiro-cli --agent codeisland` |
| Hermes | `~/.hermes/config.yaml` — [approve the hooks once](#hermes) |
| ZCode | `~/.zcode/cli/config.json` |
| MiniMax Code | plugin at `~/.minimax/plugins/codeisland/` (honours `$MINIMAX_DATA_DIR`) |
| Cline (VS Code extension, CLI and desktop app) | `~/Documents/Cline/Hooks` |
| OpenCode | plugin at `~/.config/opencode/plugins/codeisland.js` |
| MiMo Code / Xiaomi MiMo | plugin at `~/.config/mimocode/plugins/codeisland.js` — [see below](#mimo) |
| Pi / Oh My Pi | extension at `~/.pi/agent/extensions/codeisland.ts` / `~/.omp/agent/extensions/codeisland.ts` |
| Step Code | Pi's extension at `~/.stepcode/agent/extensions/codeisland.ts` (CLI and desktop app) |
| OpenClaw | plugin at `~/.openclaw/codeisland-plugin/` |
| DeepSeek Harness | [dsh-island](https://github.com/cdxiaodong/dsh-island) plugin — [point it at CodeIsland](#deepseek-harness) |
| AiWork | nothing to install — read from AiWork's local daemon |

</details>

## Installation

### Homebrew (recommended)

```bash
brew tap wxtsky/tap
brew install --cask codeisland
```

### Manual download

1. Download `CodeIsland.dmg` from the [latest release](https://github.com/wxtsky/CodeIsland/releases/latest)
2. Drag `CodeIsland.app` into Applications
3. Launch it — hooks are installed automatically for every AI tool it detects

The app is signed and notarized, and keeps itself up to date through Sparkle.

### iPhone & Apple Watch Buddy

<a href="https://apps.apple.com/us/app/code-island-buddy/id6773881129">Code Island Buddy</a> — free on the App Store, no account, no server — mirrors your Mac sessions to the Dynamic Island, Lock Screen, StandBy and Apple Watch, and lets you approve or answer from the phone.

1. On the Mac, open **Settings → Buddy → iPhone Buddy** and turn on *Allow iPhone Buddy to discover this Mac*.
2. Open the app on the same Wi-Fi to pair; connected devices are listed under the toggle.
3. When macOS asks, allow **both** Local Network and Bluetooth. Local Network carries full snapshots while the app is open; Bluetooth carries the compact summaries that keep the Live Activity and the Watch fresh once it's in the background.

The companion source lives in this repository under `ios/CodeIslandCompanion` and `apple-companion`.

### Hardware Buddy (ESP32)

A small ESP32 screen on your desk, driven over Bluetooth: it sleeps when your agents are idle, types while they work, and waves at you when one needs an approval or an answer. Board, parts list, firmware and pairing are in **[hardware/README.md](hardware/README.md)** (in Chinese). The Mac-side switch is in **Settings → Buddy**.

## Setup notes

<a name="codex"></a>
<details>
<summary><b>Codex — trust the hooks once</b></summary>

<br>

Codex won't run a hook it hasn't been shown. After installing, Codex prints `1 hook needs review before it can run.` — run `/hooks`, review the CodeIsland entries and trust them. Until you do, Codex silently ignores them, which looks exactly like CodeIsland not supporting Codex. Codex stores a hash per trusted hook in `~/.codex/config.toml` under `[hooks.state]`, so if a CodeIsland update rewrites `~/.codex/hooks.json`, review them once more.

Codex Auto Review stays with Codex. When a turn runs under Auto Review, CodeIsland hands its permission requests back to Codex without approving or denying them. It takes the turn's reviewer from the session's local rollout (`turn_context`), so a choice made in the permission menu of the ChatGPT app (Codex's desktop app) counts, and falls back to `approvals_reviewer` in `config.toml`. Turns set to human review, and questions, still come to the island.

The ChatGPT app, Codex's desktop app (Codex Desktop before July 2026), asks its Plan mode questions over a connection of its own that the island can't answer on. To answer them from the island, have the app use Codex's shared local app-server instead: set `CODEX_APP_SERVER_USE_LOCAL_DAEMON=1` for both apps, for example with `launchctl setenv CODEX_APP_SERVER_USE_LOCAL_DAEMON 1` (it lasts until you log out; `launchctl unsetenv` removes it), keep the same `CODEX_HOME` for both, then quit and reopen ChatGPT and CodeIsland. This is the app's own switch, not a documented setting, so an update may change it. Turns started after the restart ask in both places, and whichever answer comes first counts.

While a Codex turn runs, the collapsed bar shows the agent's latest public output when no tool is active. Hidden reasoning, encrypted content, tool results and internal subagent messages are never displayed.

</details>

<details>
<summary><b>OpenCode 1.x and 2</b></summary>

<br>

A single JS plugin talks to the socket directly — no bridge binary. The same file serves OpenCode 1.x (`server()`) and OpenCode 2 (`setup()`); OpenCode 2 auto-loads it from `~/.config/opencode/plugins/`. Under OpenCode 2's shared background service, click-to-jump reaches the terminal app but not the exact tab, and questions are answered through the service's local HTTP API. Sessions already running when CodeIsland starts are picked up from OpenCode's own store, `~/.local/share/opencode/opencode.db` (its 1.x and 2 tables alike, read-only), and the desktop app's Beta and Dev builds are recognised too.

</details>

<a name="mimo"></a>
<details>
<summary><b>MiMo Code and Xiaomi MiMo desktop</b></summary>

<br>

MiMo Code is an OpenCode 1.x fork, and the Xiaomi MiMo desktop app runs it as its engine, so both load the OpenCode plugin from `~/.config/mimocode/plugins/` — CodeIsland writes it there labelled as MiMo and leaves `mimocode.json` alone. MiMo reads plugins when its engine starts, so restart the app (or `mimo`) once after the plugin is installed. Approvals and questions can be answered on the island or in MiMo, whichever comes first. Clicking a desktop session brings Xiaomi MiMo to the front; the app's `xiaomi-mimo://` links only join shared sessions, so there is no way to open one specific conversation.

</details>

<a name="hermes"></a>
<details>
<summary><b>Hermes — approve the hooks once</b></summary>

<br>

Hermes asks before it runs a hook it hasn't seen, once per hook. The next time you start `hermes` in a terminal, answer `y` to each CodeIsland entry (`codeisland-bridge --source hermes`; on an SSH host, the `codeisland-remote-hook.py` ones). Hermes running without a terminal — the gateway service, the desktop app — can't ask, so it skips a hook nobody approved, which looks like CodeIsland not seeing those sessions. Approve them in a terminal once (the approval is kept per Hermes home, so it covers the gateway and the desktop app too), or set `hooks_auto_accept: true` in `~/.hermes/config.yaml`. A CodeIsland update that adds a hook asks again for the new one.

A conversation in a Hermes desktop app (Hermes, Hermes Light or Hermes Agent) is labelled with that app, and clicking its card brings the app to the front. Gateway chats (Telegram, Discord, Slack, WhatsApp, email and the rest, and the API server) get cards too, but they don't pop a completion card or play a sound, and an idle one goes after 10 minutes. A card goes when its session ends: `/new`, quitting `hermes`, closing a desktop conversation, or the gateway shutting down. Session titles are read from Hermes's own `state.db`, read-only.

</details>

<a name="kimi-code"></a>
<details>
<summary><b>Kimi Code</b></summary>

<br>

CodeIsland installs its hooks in `~/.kimi-code/config.toml`, or in `~/.kimi/config.toml` for the older kimi-cli. Kimi Code also reports a turn that failed (its card reads ERROR, with the error sound), one you stopped with Esc (it ends without the completion sound), and the approval prompts it shows in the terminal: the card says the session is waiting for approval, and you answer in the terminal, because Kimi Code takes no answer from a hook. These hooks are added once CodeIsland finds Kimi Code 0.14.0 or later (the approval prompts from 0.8.0, failed turns with any version), as an earlier one refuses a config that names a hook it doesn't know. CodeIsland reads the version from Kimi Code's files and never runs it to ask. kimi-cli gets only the hooks it always had.

</details>

<a name="deepseek-harness"></a>
<details>
<summary><b>DeepSeek Harness</b></summary>

<br>

DSH is plugin-native, so CodeIsland installs no hooks. The [dsh-island](https://github.com/cdxiaodong/dsh-island) plugin listens to DSH's built-in events, its approval requests included, and can send them to CodeIsland's hook socket, so you can allow or deny a DSH tool call from the island. Since its version 0.2 the plugin also launches a macOS menu-bar panel of its own and sends its events there; to use CodeIsland, point the plugin at CodeIsland and turn that panel off.

DeepSeek Harness Desktop uses the `desktop` profile. Launch the app once to initialize it, quit it fully, then install the plugin with the `dsh` command installed from Desktop's **Manage dsh Command…** menu (the npm-installed `dsh` cannot manage this profile):

```bash
dsh plugin --profile desktop add github:cdxiaodong/dsh-island
```

Keep the `github:` prefix: the plugin comes from GitHub, and the npm package named `dsh-island` is a different project.

Append this to `$DSH_HOME/profiles/desktop/cordis.patch.yml` (`~/.dsh/profiles/desktop/cordis.patch.yml` by default), then restart DSH:

```yaml
- id: dsh-island
  name: dsh-island
  config:
    socketPath: /tmp/codeisland-<uid>.sock
    autoLaunchPanel: false
```

Replace `<uid>` with the output of `id -u`. For another DSH profile, use that profile name in both the install command and the patch path. `autoLaunchPanel: false` keeps the plugin from starting its own panel on CodeIsland's socket when CodeIsland isn't running yet. Start CodeIsland before DSH: approvals are answered on the island, and events with no listener are dropped. The plugin doesn't check who owns the socket it connects to, so on a Mac shared with other accounts keep CodeIsland running while DSH runs: CodeIsland holds that path for as long as it runs. An approval you leave unanswered on the island goes back to DSH's own prompt after five minutes (the plugin's `approvalTimeoutMs`). CodeIsland detects DSH through `~/.dsh` (or `$DSH_HOME`) but cannot verify that the plugin is installed.

</details>

<details>
<summary><b>Google Antigravity</b></summary>

<br>

Antigravity's app, Antigravity IDE and the `agy` CLI all read `~/.gemini/config/hooks.json`, so one install covers all three.

CodeIsland shows a turn as soon as Antigravity calls the model, including replies that use no tools. If hooks were installed before this option shipped, use **Settings → Hooks → Reinstall Hooks** to add the turn-start hook.

Antigravity's `PreToolUse` hook can refuse a tool call but can't approve one, so the island *observes* Antigravity: it shows the running tool and hands every decision straight back to Antigravity's own permission prompt, so your grants and "Always Allow" keep working.

For an isolated Antigravity profile, add its `GEMINI_HOME` directory under **Settings → Hooks → Extra Config Directories → Google Antigravity**. T3 Code uses a separate profile for each Antigravity provider instance. Select that profile root, the directory that contains `antigravity-acp`. CodeIsland will install its hooks in `config/hooks.json` inside the selected profile. T3 Code disables its Antigravity title and commit-message helpers for a profile with a nonempty global hook configuration, and can use another provider for those helpers.

</details>

<details>
<summary><b>SSH remote hosts</b></summary>

<br>

Add a host in **Settings → Remote**. CodeIsland installs a small helper and the hooks on the server (merged into your existing config, never replacing it), and forwards events back over SSH. An optional working-directory filter keeps other people's sessions off your island on shared machines. If a tool shows `skipped`, the status line says why — usually its config directory doesn't exist on that host yet.

</details>

<a name="cowork"></a>
<details>
<summary><b>Claude Desktop Cowork</b></summary>

<br>

Cowork runs inside Claude Desktop's sandbox, where hooks never fire, so CodeIsland reads the session files Claude Desktop keeps on your Mac instead (`~/Library/Application Support/Claude/local-agent-mode-sessions/`, read-only — nothing is installed or written there). Cowork conversations get a card with their title, live status, the running tool, the latest reply and a completion sound; a pending permission request lights up as waiting. Approvals are still answered in Claude Desktop — click the card to open that conversation. Only sessions active in the last few minutes appear, so old ones never come back as ghost cards. Toggle it under **Settings → Hooks → Claude Desktop**.

</details>

<a name="gemini-desktop"></a>
<details>
<summary><b>Gemini Desktop</b></summary>

<br>

Google's Gemini app for Mac runs no hooks, so CodeIsland reads its window through macOS Accessibility instead — read-only, on this Mac, and without ever switching the chat you have open. Turn it on under **Settings → Hooks → Gemini Desktop** and allow CodeIsland in System Settings → Privacy & Security → Accessibility; the section says when that access is missing. The open conversation gets a card with its title and live status, and a completion card with up to 600 characters of the reply when it's done (pushed like any agent's reply if you've set up phone or chat pushes). Background tasks report through their sidebar badges, and a task that needs your input waits on its card until you answer in Gemini. Clicking a card brings Gemini to the front. It works in whatever language Gemini runs in, and reads nothing while Gemini isn't running.

</details>

<details>
<summary><b>Doubao Work</b></summary>

Enable **Settings → Hooks → Doubao Work** to show active tasks and get local completion cues. CodeIsland reads recent task lifecycle records from the app’s local frontend logs only while Doubao Work is running. On launch it recovers active tasks across log rotations, reading up to four hours and 512 MiB. This integration keeps no saved cards, reads no prompt or reply fields, and sends no completion pushes to phone or chat channels. Click a card to bring Doubao Work forward.

</details>

<a name="push"></a>
<details>
<summary><b>Phone & chat pushes</b></summary>

<br>

**Settings → Behavior → Push notifications** sends approvals, questions (with numbered options), finished turns, turn errors and follow-up reminders to Bark, ntfy, DingTalk, Lark / Feishu, WeCom, Slack or Telegram — several at once, each with its own event choices and a **Send test** button that shows the service's real reply. By default a push only goes out while you're away (screen locked, screen saver, displays asleep, or no keyboard / mouse input for 5 minutes), and subagent turns are never pushed. Commands and messages go through the same credential redaction as the rest of the app. Pushes answer nothing: approve on the Mac.

</details>

## How it works

```
AI tool (Claude Code / Codex / Gemini / Cursor / …)
  └─ hook fires ─→ codeisland-bridge (native Swift binary)
                     └─ Unix socket /tmp/codeisland-<uid>.sock
                          └─ CodeIsland updates the notch in real time
                               └─ optional: iPhone / Watch / ESP32 Buddy, push, webhook
```

CodeIsland installs lightweight hooks into each tool's own config. When the tool fires an event — session start, tool call, permission request, question, stop — the bridge forwards it as JSON over a local Unix socket, and the island updates instantly. For events that wait on you, the answer travels back the same way.

**Privacy:** events never leave your Mac unless you opt in. The only network requests CodeIsland makes are Sparkle update checks, plus — only if you turn them on — Claude plan-limit lookups (sent to `api.anthropic.com` with your own Claude Code login), webhook forwarding to the URL you configure, and pushes to the services you set up.

## Settings

| Page | What's there |
|------|--------------|
| **General** | Language, launch at login, display selection |
| **Behavior** | Auto-expand (approvals and questions separately), hover delay, smart suppress, completion style, follow-up reminders, session cleanup, keep Mac awake while an agent is working, silence rules, auto-approve, push notifications, webhook |
| **Appearance** | Panel size, notch width, font size, reply lines, open/close speed, project name, git branch, task progress, session recap, model label, usage stats, plan limits |
| **Mascots** | Preview every character and its animations |
| **Sound** | 8-bit sounds per event, volume, quiet hours, mute while away |
| **Shortcuts** | Global hotkeys for toggle, approve, deny, always-allow, skip, jump |
| **Remote** | SSH hosts and per-host directory filters |
| **Hooks** | Install status per tool, reinstall / uninstall, extra config directories, Claude Desktop Cowork, Gemini Desktop, custom CLIs |
| **Buddy** | iPhone / Apple Watch pairing, ESP32 hardware buddy |
| **About** | Version, this version's release notes, updates, diagnostics export |

### Keyboard shortcuts

| Shortcut | Action | Default |
|----------|--------|---------|
| <kbd>⌘</kbd><kbd>⇧</kbd><kbd>I</kbd> | Toggle the island open / closed | On |
| <kbd>⌘</kbd><kbd>⇧</kbd><kbd>A</kbd> | Approve the request on screen | Off |
| <kbd>⌘</kbd><kbd>⇧</kbd><kbd>D</kbd> | Deny the request on screen | Off |

Every shortcut can be rebound in **Settings → Shortcuts**, where you can also bind *always allow*, *skip question* and *jump to terminal*. Enabled approve/deny bindings appear as badges on the approval card.

## Build from source

Requires **macOS 14+** and **Swift 5.9+**.

```bash
git clone https://github.com/wxtsky/CodeIsland.git
cd CodeIsland

# Development: debug build + launch (Buddy Bluetooth needs the .app below)
swift build && ./.build/debug/CodeIsland

# Release: universal binary (Apple Silicon + Intel)
./build.sh
open .build/release/CodeIsland.app

# Tests
swift test
```

## Requirements

- macOS 14 Sonoma or later
- Best on a MacBook with a notch; external and notch-less displays work too

## Acknowledgments

Inspired by [claude-island](https://github.com/farouqaldori/claude-island) by [@farouqaldori](https://github.com/farouqaldori) — thanks for the original idea of putting AI agent status in the macOS notch. And thanks to everyone who has contributed integrations, fixes and bug reports.

## Star history

<a href="https://star-history.dera.page/#wxtsky/CodeIsland&type=date&legend=bottom-right">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://star-history.dera.page/svg?repos=wxtsky/CodeIsland&type=date&theme=dark&legend=top-left" />
    <source media="(prefers-color-scheme: light)" srcset="https://star-history.dera.page/svg?repos=wxtsky/CodeIsland&type=date&legend=top-left" />
    <img alt="Star history chart" src="https://star-history.dera.page/svg?repos=wxtsky/CodeIsland&type=date&legend=top-left" />
  </picture>
</a>

## License

MIT — see [LICENSE](LICENSE).
