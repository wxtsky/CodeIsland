# Changelog

## [v1.0.42] - 2026-12-03

### English
- **The island no longer quits now and then while it draws a card or the collapsed bar.** To size a card's branch name, the collapsed bar's project name and a few other labels, CodeIsland asked macOS for the monospaced system font each time a card was drawn, measured the text, and let the font go. macOS sometimes answers that request with no font, when the last copy of it has just been released, and measuring text with no font ends the app: on macOS 27, v1.0.41 crashed repeatedly this way ("attempt to insert nil object"). These labels are now sized from the font's fixed character width and by SwiftUI's own layout, without asking macOS for a font, and come out exactly as wide as before (#405, thanks @franksde)
- **Remote hosts no longer get stuck at "Connecting…" or on the install spinner.** After a network change or a sleep, a host could stay at "Connecting…", or connected with its install spinner turning, until CodeIsland quit; Disconnect → Connect brought it back, but the stuck work stayed behind, and Reinstall didn't clear it either. Each short ssh command CodeIsland runs for a host (the checks before and after the tunnel comes up, the uploads, the install, the cleanup before the tunnel) was waited for in a way that could hang for good and tie up a thread. They now run without holding a thread, their output is read as it arrives, and each is stopped at its time limit (SIGTERM, then SIGKILL, with whatever it started); a step that runs out of time says so in Settings ("ssh did not finish within 25 s") instead of "unknown error". Disconnect, Reinstall, a new connect and removing a host stop whatever the old connect still had running, and the install spinner shows only while an install actually runs. A connect still not up after 60 seconds is stopped and retried like a dropped tunnel, so waking up and the network coming back really reconnect the host. The log names each step with how long it took and how it ended (#394, thanks @KingsleyCl)
- **A host's SSH_AUTH_SOCK reaches every ssh CodeIsland runs for it.** The field (for a 1Password, Bitwarden or Secretive agent) only reached the tunnel; the checks and the install ran without it, and since v1.0.40 the check before the tunnel runs first, so a host that needed its agent couldn't connect at all
- **Connecting to a remote host no longer forwards your SSH agent to it.** The short SSH commands CodeIsland runs itself (the socket checks, the uploads and the hook install, at every connect, retry and wake) took whatever your ssh_config sets for the host, so `ForwardAgent yes`, a forwarded GPG agent or a `RemoteForward` there was handed to the host each time, with nobody at the Mac. They now forward nothing; your own SSH sessions are unchanged
- **A Codex conversation in the ChatGPT app shows one card again.** Newer ChatGPT builds start Codex's app-server from a helper process inside the app (`Codex (Aperitif).app`, which runs the app's Node service) rather than from the app itself, so CodeIsland didn't recognise the conversation's hooks as Desktop's and took them for a Codex CLI session: each Desktop conversation got a second card, without its title, whose status changed in step with the real one. Session discovery made the same mistake about Desktop's app-server, which could keep a Codex CLI card on the island for as long as ChatGPT ran. CodeIsland now recognises the helper by what it runs, not by its name, which follows a Chromium setting; cards an earlier version saved twice come back as one after a restart (#397, thanks @Max-Samson; #417, thanks @v1siuol; #419, thanks @ZhuoHuaToKnow)
- **Opening the session list no longer stalls the island.** With about ten sessions, hovering the island open froze it for 150 to 250 ms every time, and longer the first time. Each opening built the list and every card again, measured them several times over, and laid them out again at each width while the island widened. The list now stays laid out while the island is collapsed, and opening it only reveals it: about 6 ms in the same test. The collapsed list adds almost no work while you work: session updates wait for its next opening, its clocks stop, and it moves out of the pointer's way, so moving across a browser's tabs just below the notch no longer opens the island. While the list is open, an update redraws only that session's card (#416, thanks @Everbeast; #419, thanks @ZhuoHuaToKnow; #398, thanks @JFSAS; hover report by @franksde)
- **Clicking the island no longer takes the keyboard from the app you're typing in.** Every click on the island (Allow, Deny, a session row, an option) made it the key window, so the caret left your editor or terminal and what you typed next went nowhere until you clicked back. Now only a click into one of the island's text fields (a question's typed answer or its "Other" field) takes the keyboard, and picking "Other" puts the caret in its field straight away. The remove-idle banner still closes on Esc. A card that opens by itself never takes the keyboard (#408, thanks @berkboz)
- **A Claude Desktop turn that ends on a question waits for your answer instead of ringing "done".** Claude Desktop's Code tab often ends a turn with a question and one or two buttons in the box under it (its own `mcp__ccd_turn__wrap_up` tool). Such a turn ends like a finished one, so the island played the completion sound and showed the card as done while the session was waiting on you. It now plays the question sound instead, shows the question and its buttons on the card with "Answer in Claude Desktop to continue", and pushes and reminds you like the other questions you answer in another app, until you answer (a button sends your next message) or the session moves on. A turn that only sums up, with no question, ends as before. Nothing extra is installed: the hooks CodeIsland already sets up see the question (#418, thanks @Junyu06)
- **A pi or Oh My Pi turn that fails rings the error sound, not "done".** When a turn died (a provider 5xx or "overloaded", a failed login, an unknown model, pi's retries running out), pi and Oh My Pi reported it to the island exactly like a turn that answered, so the completion chime played, a "done" card popped and a completion was pushed for work that never finished. Both now report such a turn the way Claude Code reports one: the island rings the task-error sound, the card reads ERROR until your next prompt, and the push carries pi's own reason instead of a completion. A turn that fails and then recovers on a retry still ends as done, and Esc still ends a turn quietly. Restart pi or Oh My Pi (or `/reload`) after updating (#404, thanks @uniStark)
- **A subagent's failed turn no longer marks its session finished.** When a Claude Code subagent stopped on an API error (overloaded, rate limited, …) while its question or approval was waiting in the island, the session's card went idle, as if its turn were done, though the session was still working. The card now keeps showing the session at work, as when a subagent finishes normally. As before, the subagent's request leaves the island without CodeIsland deciding anything for you, and the session's own requests stay where they are
- **An Antigravity card no longer reads "running" after you decline or cancel a tool call, and it shows when Antigravity is asking you.** Antigravity sends no hook while its own permission prompt is up, and none when a call is declined there ("No, cancel") or cancelled with Esc, so the card kept showing the tool as running for as long as `agy` or the Antigravity app stayed open. When a card's tool call has heard nothing for 3 seconds, CodeIsland now looks up that step's status in Antigravity's own conversation store, read-only and nothing but the step numbers and their status. While Antigravity asks you, the card waits for you, names the call it asks about, chimes once and reminds you like other prompts that can only be answered where they were asked (the island still can't approve Antigravity's calls, #339). A declined or cancelled call ends the card's turn as stopped, and an allowed one goes back to running. The store is read again only after Antigravity has written to it, and a store that is missing or shaped differently changes nothing (#423, thanks @Junyu06)
- **A remote Codex set to auto review is handed back to Codex instead of waiting on a card.** With `approvals_reviewer = "auto_review"` on an SSH host, every approval still showed a card on the island and waited for you to click Allow: the island never reads a remote host's Codex config or rollout (and never decides a remote request by this Mac's), and the remote hook didn't say who reviews the request. It now reads that from Codex's own record of the request's turn on the host (that turn's `turn_context`, and only that turn's) and sends it along. A request Codex's auto reviewer handles goes back to Codex; a turn you review, or one the hook couldn't read, still shows the card. The remote hook is updated on the next connect, or with Reinstall (#393, thanks @KingsleyCl)
- **Codex Desktop's Plan mode questions can be answered from the island.** Codex Desktop asks them over its own connection to its app-server, which CodeIsland's connection never saw, so a Desktop question only marked its card as waiting. When Codex Desktop and CodeIsland both run with `CODEX_APP_SERVER_USE_LOCAL_DAEMON=1` (Codex Desktop's own switch, not a documented setting; the Codex setup note in the README says how to set it), Desktop runs its turns on Codex's shared local app-server and CodeIsland joins it: a question shows on the island, including one already open when CodeIsland connects, and your answer goes back to that exact request. The question shows in Desktop too, and whichever answer comes first counts. CodeIsland connects only to the socket Codex itself publishes in its private folder, never to one another account could have put there. It replies only when you answer or skip, so a card the island takes down on its own leaves the question open in Desktop, and a connection that keeps failing is retried at most every ten seconds. Without the switch nothing changes (#420, thanks @ZhuoHuaToKnow)
- **Questions from Qoder IDE get the answers you pick.** Qoder IDE reads a permission answer in a shape of its own (a flat `permissionDecision`), not the nested `decision` that Qoder CLI and the Qoder app read, so the options you picked on the island didn't reach it. CodeIsland now answers Qoder IDE, approvals included, in Qoder IDE's shape, with your answers in the request's input. Qoder CLI (also when it runs in Qoder IDE's terminal) and the Qoder app keep theirs (#420, thanks @ZhuoHuaToKnow)
- **OpenCode 2 accepts the options you pick.** OpenCode 2 checks a chosen option by its value, but the plugin sent the label the island shows. Where the two differ, OpenCode turned the answer down, and the question stayed open in OpenCode after its card had left the island. The plugin now sends each option's value, and text you type as you typed it; OpenCode 1.x is unchanged. Restart OpenCode after updating (plugin v12) (#420, thanks @ZhuoHuaToKnow)
- **Pi's `ask_user_question` questionnaires can be answered on the island.** With `@juicesharp/rpiv-ask-user-question` 2.13.9 or later installed in pi, a questionnaire also opens as a question card: pick an option, tick several, or type your own answer, and the model gets the same answer the terminal dialog would have given it, while that dialog closes. Skip declines the questionnaire, as Esc does in the terminal. Answering in the terminal takes the card away; hosts with their own dialogs (VS Code, Zed) keep them, and option previews and notes stay in the terminal. pi's extension updates on launch; restart pi or `/reload` (#402, thanks @argsno)
- **DeepSeek Harness approvals show what they're about to run, on the session's own card.** The dsh-island plugin sends a DSH conversation's events with the agent's id as `agent_id`, and CodeIsland took that for a subagent, so the conversation's tool steps and approvals were filed under a subagent of its own card, and the card never showed the running tool. DSH's approval request also carries no arguments, so the approval card said "bash" and not what bash was about to run. Both are fixed: the steps land on the card, and the approval card shows the input from the call's own tool step. The README now explains how to point dsh-island 0.2 and later, which talks to a panel of its own by default, back at CodeIsland (#399, thanks @Zzgb)
- **A Grok permission prompt rings the approval sound.** Grok CLI has no PermissionRequest hook, so when Grok stopped to ask before running a command, the card turned to "waiting for approval" but nothing rang. Its permission prompt now rings the approval sound once, and pushes like other waits the island can't answer when pushes are on. Sounds follow Settings → Sound as before (#401, thanks @zoewys)
- **A card's header no longer runs past the expanded panel.** Beside a long project name, the branch keeps room for a dozen characters, but the session title next to it took half the space without leaving the branch that room, so a card with a long project, branch and title came out wider than the panel and was cut off at both edges, at every text size; a header full of tags (a remote host, subagents, YOLO, the model) could do the same in German or Turkish. The branch, the title and the tags now share the row without any of them pushing it past the card, and every header that fit before looks exactly as it did. A squeezed terminal badge also keeps "tmux" on one line instead of a tall sliver (#395, thanks @alvinli1991)
- **In the compact list, a session with nothing to show yet gets a full-width row.** A row whose session had no prompt, reply or recap yet (one that has only just started, say) shrank to its mascot, name and status word and sat in the middle of the list; it now runs edge to edge like the others
- **The session list scrolls when it's taller than the screen, also with Max Visible Sessions set to Unlimited.** The list only started scrolling past the number of sessions that setting shows, or past the height the island sets aside for them, but the island's window stops at the bottom of the screen. With Settings → Appearance → Max Visible Sessions at "Unlimited" (or a large number such as 10 on a short screen), a dozen sessions on a 13" MacBook ran past the bottom edge, and the cards below them and the footer were out of reach. The list now also scrolls as soon as its cards don't fit the room the screen leaves them; a list that fits looks exactly as before
- **Card ages stay current.** The age on a card ("12m") only changed when the card happened to be redrawn; it now turns over every minute while the list is open
- **An idle card's recap keeps its second line in a long list.** In a list long enough to scroll, the cards were measured at another width and an idle card's two-line recap was cut to one line
- **Gemini Desktop on the island (opt-in).** Google's Gemini app for Mac runs no hooks, so CodeIsland can now follow it through macOS Accessibility instead. Turn it on under Settings → Hooks → Gemini Desktop and allow CodeIsland in System Settings → Privacy & Security → Accessibility; the section says when that access is missing. The open conversation gets a card with its title and live status, and when the reply is done, a completion card with up to 600 characters of it. Background tasks report through their sidebar badges, and a task that needs your input waits on its card, which says to answer in Gemini, until you do. Clicking a card brings Gemini to the front. Gemini's window is read locally and read-only, in whatever language Gemini runs in; nothing is read while Gemini is closed, and while it sits in the background with nothing running it is read every 10 seconds (every 2 while you use it or a turn runs) (#421, thanks @shengyu-meng)
- **Themes for the island (optional).** Settings → Appearance → Theme offers Default, Warm (a dark brown panel with cream text), Mono (greys, with orange kept for what needs you) and High contrast (stronger text and saturated status colours). The panel, the replies and the task lists recolour at once. Green, orange, grey and red keep their meaning in every theme, and each agent's mascot keeps its own art. Default looks exactly as before (#414, thanks @berkboz)
- **Codex's 5-hour and weekly limits in the session list (optional).** Settings → Appearance → Show Codex limits adds a Codex line to the list's footer, drawn like Claude's plan limits: a bar with the even-pace tick, the percentage, and the time until it resets. The numbers come from Codex's own session logs on this Mac, with no network and no sign-in, so they are as fresh as Codex's last turn; the tooltip says when Codex logged them. Only your account's limit is shown (not a model's separate one), the line stays up after midnight and follows resumed sessions, and with Claude's limits above it the list scrolls a little sooner so the panel stays on screen. Off by default (#413, thanks @berkboz)
- **Session dots in the collapsed bar (optional).** Turn on Settings → Appearance → Session Dots in Compact Bar, and the collapsed island shows one dot per session instead of the active/total count, in the session list's order. Orange needs you, green is working or thinking, red failed, and a grey ring is resting (idle, done, or stopped by you). Past eight sessions the rest become "+N". Hovering the dots lists each session with its status, and VoiceOver reads the same list. Off by default (#412, thanks @berkboz)
- **A Pixel critter style for Claude and Codex (optional).** Settings → Mascots → Mascot Style → Pixel critter draws Clawd and Dex as a matching pair of 16×16 critters: terracotta for Claude, off-white with a blue antenna for Codex. They have poses for sleeping, thinking, running, approval and question, and in the collapsed island a happy hop when a turn finishes and a slump when it fails, shown only while nothing else is going on. Every other agent keeps its mascot, and Classic stays the default (#415, thanks @berkboz)
- **Open Only for Decisions.** A new switch in Settings → Behavior, off by default: the island opens by itself only for an approval or a question. A finished turn pops no card or green dot and isn't followed up, the island doesn't open at launch, and Smart Suppress no longer keeps an approval or question card closed while its terminal is in front. While it's on, "On completion" shows "Do nothing". Smart Suppress still holds back pushes and follow-up reminders while you're at the agent's terminal, sounds play as you set them, and hovering still opens the list (#410, thanks @berkboz)
- **List only Claude Desktop sessions.** A new switch in Settings → Appearance, off by default, leaves Claude Code sessions run from a terminal, an IDE or a script (`claude -p`) off the expanded list, so they don't crowd out the Claude app's own Code-tab and Cowork sessions. A finished turn of such a session pops no completion card or green dot (its sound and push are unchanged), but it joins the list while it needs you, so its approval or question is answered there as usual. Sessions a Code-tab session spawned stay with it, and the remove-idle banner and the "N sessions" link count only what the list shows. Other agents are listed as usual, and the count on the notch still includes every session (#411, thanks @berkboz)
- **Code-tab sessions show the title the Claude app gives them.** A Claude Code session started in the Claude app's Code tab showed its transcript's title, or its folder name, instead of the name in the app's sidebar, renames included. The card now shows the app's title. CodeIsland reads only that session's own file in the app's storage, and only for sessions the app runs. A session whose working folder changed after it started also finds its own title again (#409, thanks @berkboz)
- **Keep the Mac awake while an agent works.** Settings → Behavior → Keep Awake While Working is off by default. "Mac" holds off idle sleep while a session or subagent on this Mac is thinking or running a tool (a remote host's sessions don't count: its agents keep working whether or not this Mac sleeps); "Mac and display" keeps the screen on too. Waiting for your answer doesn't count. It lets go as soon as the work ends, the setting changes or CodeIsland quits; closing the lid, choosing Sleep and a scheduled shutdown or sleep still happen, and Settings says when one is scheduled (#402, thanks @argsno)
- **The hover delay goes down to 0.00 s.** Settings → Behavior → Hover Delay Before Expanding now reaches 0.00 s, which opens the session list as soon as the pointer reaches the island, with the usual opening animation. Every pass of the pointer toward the menu bar then opens it too, which is why the default stays at 0.50 s. Approval and question cards keep their place (#421, thanks @shengyu-meng)
- **A click on a kitty session switches to its tab.** kitty takes commands from outside only over its remote-control socket, and CodeIsland, a GUI app, has no terminal to send them through, so a click only brought kitty to the front and kitty tabs never counted as the one you were looking at. With `allow_remote_control socket-only` and `listen_on unix:$TMPDIR/kitty-{kitty_pid}` in `kitty.conf`, the hooks and the pi, Oh My Pi, OpenClaw and OpenCode plugins now pass that socket along (or CodeIsland reads it from the agent's own process), so a click goes to the session's window in the right kitty, even with several open. Folders with spaces, brackets or other special characters are matched as written, and a kitty installed from its disk image works without linking `kitten` anywhere. CodeIsland only uses a socket of yours: never a network address, and never for a remote session. The plugins update on launch; restart the agent or `/reload` (#402, thanks @argsno)
- **Click-to-jump reaches the Tern pane a session runs in.** Tern sets no bundle id and was in no terminal list, so clicking a session running in Tern fell through to the fallback, which opened Terminal.app when no other known terminal was running. CodeIsland now recognises Tern, labels the card Tern, and shows the session's own block with `tern focus` (in its own window, when there are several). Smart Suppress counts a Tern session as seen only while its block is the one on screen: the focused block of the shown tab of the shown session, with Tern in front. The block id and window key from the hook are checked before they reach the `tern` command line (#422, thanks @Arete-FFF)
- **The Qoder CN desktop app is recognised.** Sessions from Qoder 国行's standalone app (`Qoder CN.app`, whose hooks live in `~/.qoder-cn`) were treated as a terminal run: no app badge, no Smart Suppress, and a click only raised the app. They now carry a Qoder CN badge, count as the app being in front, and a click brings forward the window of the session's project (#403, thanks @52547XRR)
- **Clicking a DeepSeek Harness card brings DeepSeek Harness forward.** DSH sessions arrive with no terminal of their own, so a click raised an unrelated terminal or nothing. It now raises the DeepSeek Harness app. A `dsh` session that does name a terminal keeps its terminal jump (#392, thanks @conghuhu)
- **Grok, Cline, pi, OpenClaw, Kiro, MiniMax, AiWork and MiMo get Buddy slots of their own.** The Buddy protocol had 16 slots, so these agents were sent as Claude, or, for MiMo, as OpenCode. Each now has its own id. The Buddy firmware and the Wear OS companion in this repository show each one under its own name until it gets a sprite (on the firmware MiMo is drawn as OpenCode and the rest as Claude, as before), and a Buddy that isn't reflashed shows them as Claude. Pressing Buddy's button now focuses a session of the agent it shows, including the sources shown on another agent's slot, such as Trae CLI or Qoder CN on Trae's and Qoder's, which used to find nothing (#396, thanks @vclub)
- **CodeIsland's short ssh commands no longer go through a multiplexing master.** With ControlMaster/ControlPersist in `~/.ssh/config`, a master made before a sleep or a network change hung every check sent through it, and a master one of CodeIsland's commands started kept running after it. Like the tunnel already did, these commands now open a connection of their own

### 中文
- **灵动岛不会再在绘制卡片或收起状态栏时偶尔闪退。** 为了算出卡片上分支名、收起状态栏里项目名等几个标签的宽度，CodeIsland 每画一次卡片都要向 macOS 要一次等宽系统字体，量完文字就把字体释放。而这款字体的最后一份刚被释放时，macOS 偶尔会什么字体都不给，拿着"空字体"去量文字会直接让应用退出：在 macOS 27 上，1.0.41 因此反复闪退（报错 "attempt to insert nil object"）。现在这些标签的宽度改由字体固定的字符宽度和 SwiftUI 自己的排版算出，不再向 macOS 要字体，算出的宽度和以前完全一样（#405，感谢 @franksde）
- **远程主机不再一直卡在「连接中…」或安装转圈。** 网络变化或睡眠唤醒之后，远程主机可能一直停在「连接中…」，或者显示已连接、安装进度却一直转圈，直到退出 CodeIsland；手动「断开 → 连接」能恢复界面，但卡住的任务仍残留在后台，「重新安装」也清不掉。CodeIsland 为主机执行的每条短 ssh 命令（隧道建立前后的检查、上传、安装、建隧道前的清理）以前的等待方式可能永远不返回，还会一直占着一个线程。现在它们不再占用线程，输出边运行边读取，到了时限就停止（先 SIGTERM，再 SIGKILL，连同它启动的进程）；超时的步骤会在设置里写明原因（「ssh did not finish within 25 s」），不再是「unknown error」。「断开」「重新安装」、新的连接和删除主机都会停掉旧连接还在运行的任务，安装转圈只在安装真正进行时显示。连接 60 秒后仍未建立会被停止，并像隧道断开一样按重连策略重试，所以唤醒和网络恢复时确实会重新连接。日志会写明每一步的名称、耗时和结束方式（#394，感谢 @KingsleyCl）
- **主机的 SSH_AUTH_SOCK 对 CodeIsland 运行的每条 ssh 都生效。** 这个字段（用于 1Password、Bitwarden、Secretive 等 agent）以前只作用于隧道，检查和安装都没有带上；而从 v1.0.40 起建隧道前的检查要先通过，所以需要这个 agent 才能登录的主机根本连不上
- **连接远程主机时不再把你的 SSH agent 转发过去。** CodeIsland 自己执行的短 SSH 命令（每次连接、重试和唤醒后做的 socket 检查、上传和 hook 安装）沿用 ssh_config 里对这台主机的全部设置，于是那里的 `ForwardAgent yes`、转发的 GPG agent 或 `RemoteForward` 每次都会交给这台主机，而且是在没人看着的时候。现在这些命令什么都不转发；你自己的 SSH 会话不受影响
- **ChatGPT 桌面版里的 Codex 对话重新只显示一张卡。** 较新的 ChatGPT 不再由 App 本身启动 Codex 的 app-server，而是交给 App 里的一个辅助进程（运行 Node 服务的 `Codex (Aperitif).app`），CodeIsland 因此认不出这些 hook 来自桌面版，把它们当成了 Codex 命令行会话：每个桌面版对话都多出一张没有标题的卡，状态和真正那张同步变化。会话扫描也把桌面版的 app-server 误当成命令行会话，可能让某张 Codex 命令行卡片在 ChatGPT 运行期间一直留在灵动岛上。现在 CodeIsland 按这个辅助进程在做什么来认它，不看它的名字（名字取决于 Chromium 的一个设置）；旧版本重复保存的卡片，重启后会合并成一张（#397，感谢 @Max-Samson；#417，感谢 @v1siuol；#419，感谢 @ZhuoHuaToKnow）
- **展开会话列表时灵动岛不再卡顿。** 有十个左右会话时，每次悬停展开灵动岛都会卡住 150 到 250 毫秒，第一次更久。每次展开都要重新创建列表和每张卡片，反复测量多遍，并在灵动岛变宽的过程中按每个宽度重新排版。现在灵动岛收起时，列表保持排好的状态，展开只是把它揭开：同样的测试里约 6 毫秒。你工作时，收起的列表几乎不增加开销：会话的更新等到下次展开再接收，里面的时钟会停下，它还会移出鼠标能碰到的范围，所以鼠标划过刘海正下方的浏览器标签页不会再把灵动岛展开。列表展开时，一次更新只重绘对应会话的那张卡片（#416，感谢 @Everbeast；#419，感谢 @ZhuoHuaToKnow；#398，感谢 @JFSAS；悬停问题由 @franksde 报告）
- **点一下灵动岛，不再抢走你正在打字的 App 的键盘。** 以前点灵动岛上的任何地方（允许、拒绝、会话行、选项），它都会变成键盘焦点窗口：编辑器或终端里的光标没了，接下来敲的字无处可去，得再点回去才行。现在只有点进灵动岛的文本框（提问的手动输入框或「其他」输入框）才会接管键盘；选「其他」时光标直接落进输入框。清理空闲卡片的横幅仍然可以按 Esc 关闭。自己弹出的卡片从不抢键盘（#408，感谢 @berkboz）
- **Claude 桌面版的回合以提问结束时，会等你回答，而不是响「完成」。** Claude 桌面版的 Code 标签页经常在一轮结束时，在底部的框里问你一个问题，附带一两个按钮（这是它自带的 `mcp__ccd_turn__wrap_up` 工具）。这样的回合和正常做完的回合一样结束，灵动岛于是响完成提示音、卡片显示已完成，而会话其实在等你。现在改为响提问提示音，卡片上显示问题和按钮文字，并提示「请在 Claude Desktop 中回答后继续」；和其他需要在别的 App 里回答的问题一样推送并按设置提醒，直到你回答（点按钮会发出下一条消息）或会话继续往下进行。只做总结、没有提问的回合照旧按完成处理。不需要额外安装任何东西：CodeIsland 已经安装的 hook 就能看到这个问题（#418，感谢 @Junyu06）
- **pi 和 Oh My Pi 的回合失败时响错误提示音，不再响「完成」。** 回合出错中止时（服务商返回 5xx 或「overloaded」、登录失败、模型不存在、pi 重试用尽），pi 和 Oh My Pi 报给灵动岛的内容和正常答完的回合一模一样，于是任务根本没完成，却响了完成提示音、弹出完成卡片、推送了「已完成」。现在两者都像 Claude Code 那样报告失败的回合：灵动岛响「任务错误」提示音，卡片显示 ERROR 直到你发出下一条提示，推送的是 pi 自己给出的错误原因而不是「已完成」。出错后重试成功的回合仍按完成处理，用 Esc 停止的回合仍然安静结束。更新后请重启 pi 或 Oh My Pi（或执行 `/reload`）（#404，感谢 @uniStark）
- **子代理出错中止时，不再把所在会话标成已完成。** Claude Code 的子代理因 API 错误（过载、触发限流等）中止时，如果它的提问或审批还在灵动岛上等待，会话卡片会变成空闲，好像这一轮已经结束，其实会话还在工作。现在卡片会继续显示会话在工作，和子代理正常结束时一样。和以前一样，子代理的那条请求会从灵动岛上撤下，CodeIsland 不会替你做任何决定；会话自己的请求原样保留
- **拒绝或取消 Antigravity 的工具调用后，卡片不再一直显示「运行中」；Antigravity 等你批准时，卡片也会显示出来。** Antigravity 弹出自己的权限提示时不发任何 hook，调用在提示上被拒绝（「No, cancel」）或用 Esc 取消后也什么都不发，所以只要 `agy` 或 Antigravity 应用还开着，卡片就一直显示工具在运行。现在卡片上的工具调用 3 秒没有新消息时，CodeIsland 会去 Antigravity 自己的对话数据库里查这一步的状态，只读，而且只读步骤编号和状态。Antigravity 在问你时，卡片显示在等你，写明问的是哪个调用，响一次提示音，并像其他只能在原处回答的请求一样提醒你（灵动岛仍然不能替 Antigravity 批准，#339）；被拒绝或取消的调用让这一轮以「已中断」结束，放行后回到运行中。只有 Antigravity 写过数据库才会再读；数据库不存在或格式不同时什么都不改（#423，感谢 @Junyu06）
- **远程 Codex 开启自动审批后，请求交回 Codex，不再等卡片。** SSH 主机上的 Codex 设置了 `approvals_reviewer = "auto_review"` 时，每个审批仍会在灵动岛上弹卡片，等你点「允许」：灵动岛从不读取远程主机的 Codex 配置或 rollout（也从不用本机的配置决定远程请求），而远程 hook 没有告诉它这个请求由谁审批。现在远程 hook 会在主机上从 Codex 自己对该请求所在轮次的记录（这一轮的 `turn_context`，且只看这一轮）里读出审批方并一起发送。由 Codex 自动审批器处理的请求交回 Codex；由你审批的轮次，或 hook 读不到记录时，仍然显示卡片。远程 hook 会在下次连接或点「重新安装」时更新（#393，感谢 @KingsleyCl）
- **Codex 桌面端计划模式的提问可以在刘海里回答了。** Codex 桌面端通过它自己与 app-server 的连接提问，CodeIsland 的连接看不到这些提问，所以桌面端一提问，卡片只会显示「等待中」。现在只要 Codex 桌面端和 CodeIsland 都带着 `CODEX_APP_SERVER_USE_LOCAL_DAEMON=1` 运行（这是 Codex 桌面端自己的开关，不是公开的设置项；设置方法见 README 的 Codex 配置说明），桌面端就会在 Codex 的本机共享 app-server 上执行回合，CodeIsland 也会接入：提问会出现在刘海里（包括 CodeIsland 连上之前就已在等待的提问），你的回答会回到原来那个请求。提问在桌面端同样显示，先在哪边回答就以哪边为准。CodeIsland 只连接 Codex 自己在私有目录里发布的 socket，绝不会连到别的账户可能放置的 socket。只有你回答或跳过时它才会回复，刘海自行撤下的卡片不会替你作答，提问仍留在桌面端；连接一直失败时，最多每十秒重试一次。不设置这个开关时一切照旧（#420，感谢 @ZhuoHuaToKnow）
- **Qoder IDE 的提问能收到你选的答案了。** Qoder IDE 读取权限回复的格式和别家不同（扁平的 `permissionDecision`），而不是 Qoder CLI 和 Qoder 应用读取的嵌套 `decision`，所以你在刘海里选的选项传不到它那里。现在 CodeIsland 按 Qoder IDE 自己的格式回复它（审批也一样），答案放在请求的输入里。Qoder CLI（包括在 Qoder IDE 终端里运行时）和 Qoder 应用保持原来的格式（#420，感谢 @ZhuoHuaToKnow）
- **OpenCode 2 能接受你选的选项了。** OpenCode 2 按选项的值（value）校验答案，插件发过去的却是刘海上显示的标签（label）。两者不一致时，OpenCode 会拒收这个答案，卡片已从刘海消失，提问却还在 OpenCode 里等着。现在插件发送选项的值，你自己输入的文字照原样发送；OpenCode 1.x 不受影响。更新后请重启 OpenCode（插件 v12）（#420，感谢 @ZhuoHuaToKnow）
- **Pi 的 `ask_user_question` 问卷可以在刘海上回答。** 在 pi 里安装 `@juicesharp/rpiv-ask-user-question` 2.13.9 或更高版本后，问卷会同时打开成提问卡片：可以选一项、勾选多项或自己输入回答，模型收到的答案和在终端对话框里回答时一样，终端里的对话框随之关闭。点「跳过」等同于在终端里按 Esc，会拒绝这份问卷。在终端里先回答了，卡片会自动消失；自带对话框的宿主（VS Code、Zed）继续用它们自己的对话框，选项预览和备注仍只在终端里显示。pi 扩展会在启动时更新，重启 pi 或执行 `/reload` 即可（#402，感谢 @argsno）
- **DeepSeek Harness 的审批显示要执行的内容，并落在会话自己的卡片上。** dsh-island 插件发出的 DSH 事件把 agent 的 id 放在 `agent_id` 里，CodeIsland 把它当成了子代理，于是对话的工具调用和审批都记到了卡片下的「子代理」名下，卡片上看不到正在运行的工具。DSH 的审批请求本身也不带参数，审批卡片只写「bash」，不知道它要跑什么。现在两点都修好了：工具调用落在卡片上，审批卡片会显示同一调用的工具事件里的参数。README 里补充了说明：dsh-island 0.2 起默认发给它自己的面板，需要配置 `socketPath` 指回 CodeIsland（#399，感谢 @Zzgb）
- **Grok 请求权限时会响「需要审批」的提示音。** Grok CLI 没有 PermissionRequest hook，Grok 停下来等你批准命令时，卡片虽然变成「等待批准」，却没有任何提示音。现在它的权限提示会响一次「需要审批」的提示音；开启推送时，也会像其他只能在原处回答的等待一样推送。提示音仍按「设置 → 声音」的选择（#401，感谢 @zoewys）
- **会话卡片的标题行不再超出展开的面板。** 项目名很长时，分支名会保留至少 12 个字符的位置，可旁边的会话标题先占走了一半空间、没给分支名留够，于是项目名、分支名和标题都很长的卡片会比面板还宽，左右两边都被裁掉，任何字号都会这样；标签很多的标题行（远程主机、子代理、YOLO、模型名）在德语或土耳其语界面下也会溢出。现在分支名、会话标题和标签一起分配这一行的空间，谁都不会把它挤出卡片；原本放得下的标题行看起来和以前一模一样。被挤窄的终端标签里的 "tmux" 也不再竖着排成细长一条（#395，感谢 @alvinli1991）
- **精简列表里，还没有内容可显示的会话也占满一整行。** 会话还没有提问、回复或摘要时（比如刚刚启动），它那一行会缩成只剩吉祥物、名称和状态，孤零零地停在列表中间；现在它和其他行一样从左铺到右
- **会话列表比屏幕还高时可以滚动了，「最大显示会话数」设为「不限制」也一样。** 以前列表只有在会话数超过这个设置、或高度超过灵动岛为它预留的空间时才会滚动，可灵动岛的窗口最多只到屏幕底部。把「设置 → 外观 → 最大显示会话数」设为「不限制」（或在较矮的屏幕上设成 10 这样的大数）时，13 英寸 MacBook 上十几个会话就会超出屏幕底边，下面的卡片和底栏都够不着。现在只要卡片放不进屏幕留给它们的空间，列表就会滚动；放得下的列表和以前完全一样
- **卡片上的时长保持最新。** 卡片上的时长（如「12m」）以前只在卡片碰巧重绘时才变；现在列表展开期间每分钟更新一次
- **长列表里，空闲卡片的回顾能显示完整的两行。** 需要滚动的列表里，卡片是按另一个宽度测量的，空闲卡片原本两行的回顾被截成了一行
- **灵动岛支持 Gemini 桌面端（需手动开启）。** Google 的 Gemini Mac 版不运行 hook，CodeIsland 现在改为通过 macOS 辅助功能跟随它。在 设置 → Hooks → Gemini Desktop 中打开，并在 系统设置 → 隐私与安全性 → 辅助功能 中允许 CodeIsland；缺少这项权限时设置页会提示。当前打开的对话会有自己的卡片，显示标题和实时状态，回复完成后弹出完成卡片，可预览最多 600 个字符的回复。后台任务通过侧栏徽标报告进度，需要你输入的任务会在卡片上显示等待中，并提示你到 Gemini 里回复，直到你回复为止。点击卡片会把 Gemini 调到前台。读取只在本机进行、只读，无论 Gemini 使用哪种界面语言都能识别；Gemini 没有运行时不做任何读取，在后台闲置时每 10 秒读取一次（你在使用它或有任务运行时每 2 秒一次）（#421，感谢 @shengyu-meng）
- **灵动岛可以换主题（可选）。** 「设置 → 外观 → 主题」可选默认、暖色（深棕底配米色文字）、单色（灰色为主，橙色只留给需要你处理的内容）和高对比度（文字更亮、状态色更饱和）。面板、回复内容和任务列表会立即换色。绿色、橙色、灰色和红色在每个主题里含义不变，各家 agent 的吉祥物保持原样。默认主题和以前完全一样（#414，感谢 @berkboz）
- **会话列表可以显示 Codex 的 5 小时与每周额度（可选）。** 「设置 → 外观 → 显示 Codex 额度」会在会话列表底部加一行 Codex 额度，样式与 Claude 套餐额度相同：进度条、匀速刻度、百分比和距重置的时间。数据读自本机 Codex 自己的会话日志，不联网也不需要登录，所以只和 Codex 最近一轮一样新；悬停提示会写明 Codex 记录这些数字的时间。只显示你账户本身的额度（不会混入某个模型单独的额度），过了午夜也不会消失，续接（resume）的会话也能跟上；和 Claude 额度叠在一起时，会话列表会提前一点开始滚动，面板不会超出屏幕。默认关闭（#413，感谢 @berkboz）
- **收起的灵动岛可以用圆点显示会话（可选）。** 打开「设置 → 外观 → 紧凑栏显示会话圆点」后，收起的灵动岛会按会话列表的顺序为每个会话显示一个圆点，代替「活跃/总数」计数。橙色表示需要你处理，绿色表示运行中或思考中，红色表示出错，灰色圆环表示闲着（空闲、已完成或被你停止）。超过八个会话时，其余的合并为「+N」。鼠标悬停在圆点上会列出每个会话的名称和状态，VoiceOver 也会读出同样的内容。默认关闭（#412，感谢 @berkboz）
- **Claude 和 Codex 可以换成「像素小怪」风格（可选）。** 「设置 → 角色 → 角色风格 → 像素小怪」会把 Clawd 和 Dex 画成一对 16×16 的像素小怪：Claude 是赤陶色，Codex 是米白色、头顶一根蓝色天线。它们有睡觉、思考、运行、等待批准、提问几种姿态；在收起的灵动岛上，一轮结束时会开心地跳一下，出错时会瘫下来，只在没有别的事情时显示。其他 agent 的吉祥物不变，默认仍是「经典」风格（#415，感谢 @berkboz）
- **仅在需要决定时展开。** 设置 → 行为 里新增的开关，默认关闭：灵动岛只在审批请求或提问时自动展开。一轮回复完成时不弹卡片、不亮绿点、也不再跟进提醒；启动时不展开；Agent 终端在前台时，智能抑制也不再把审批或提问卡片收起来。开启期间，「任务完成时」显示为「无动作」。你在 Agent 的终端前时，智能抑制照样暂缓推送和跟进提醒，提示音按你的设置播放，悬停照样打开会话列表（#410，感谢 @berkboz）
- **仅列出 Claude Desktop 会话。** 设置 → 外观 里新增的开关，默认关闭：从终端、IDE 或脚本（`claude -p`）运行的 Claude Code 会话不再出现在展开的列表里，不会挤掉 Claude 桌面版自己的 Code 标签页和 Cowork 会话。这类会话一轮回复完成时不弹完成卡片、不亮绿点（提示音和推送照旧）；需要你处理时它会出现在列表里，审批和提问照常在列表里回答。Code 标签页会话派生出的子会话跟着它一起显示；清理空闲卡片的横幅和「N 个会话」链接只统计列表里显示的会话。其他智能体照常列出，刘海上的计数仍包含所有会话（#411，感谢 @berkboz）
- **Code 标签页里的会话显示 Claude 桌面版给它起的标题。** 在 Claude 桌面版 Code 标签页里启动的 Claude Code 会话，以前显示的是对话记录里的标题或文件夹名，而不是桌面版侧边栏里的名字（包括你改过的名字）。现在卡片显示桌面版的标题。CodeIsland 只读取桌面版存储里该会话自己的那个文件，也只针对由桌面版运行的会话。启动后换过工作目录的会话，也能重新找到自己的标题（#409，感谢 @berkboz）
- **Agent 工作时可以让 Mac 保持唤醒。** 设置 → 行为 →「Agent 工作时保持唤醒」默认关闭。选「阻止系统空闲睡眠」时，只要本机上有会话或子 Agent 在推理或执行工具，系统就不会因空闲而睡眠（远程主机上的会话不算：无论本机睡不睡，远程 Agent 都照常工作）；选「阻止系统与屏幕空闲睡眠」时屏幕也保持亮着。等待你回答的时间不算在内。工作一结束、改了设置或退出 CodeIsland 就立即释放；合盖、手动睡眠以及定时关机或睡眠照常发生，系统设有定时任务时设置页会提示（#402，感谢 @argsno）
- **悬停展开延迟可以设为 0.00 秒。** 设置 → 行为 → 悬停展开延迟现在可以拉到 0.00 秒：指针一碰到灵动岛就展开会话列表，展开动画照旧。代价是指针每次移向菜单栏、经过灵动岛时也会展开，所以默认值仍是 0.50 秒。审批和提问卡片照样优先显示（#421，感谢 @shengyu-meng）
- **点击 kitty 里的会话，会切到它所在的标签页。** kitty 只通过远程控制 socket 接收外部命令，而 CodeIsland 是 GUI 程序，没有可用来发命令的终端，所以以前点击只会把 kitty 提到前台，kitty 标签页也从不被算作"正在看"。在 `kitty.conf` 里加上 `allow_remote_control socket-only` 和 `listen_on unix:$TMPDIR/kitty-{kitty_pid}` 后，hook 以及 pi、Oh My Pi、OpenClaw、OpenCode 插件会把这个 socket 一起带过来（取不到时 CodeIsland 直接从 agent 进程里读），点击就会跳到对应 kitty 实例里的会话窗口，开着多个 kitty 也不会跳错。目录名带空格、括号或其他特殊字符时也按原样匹配；用官方磁盘映像装的 kitty 不必再把 `kitten` 链接到别处。CodeIsland 只会连接你自己的 socket：不连网络地址，远程会话也不会用它。插件会在启动时更新，重启 agent 或执行 `/reload` 即可（#402，感谢 @argsno）
- **点击跳转能直达会话所在的 Tern 窗格。** Tern 不设置 bundle id，也不在已知终端列表里，点击跑在 Tern 里的会话会落到兜底逻辑：没有其他已知终端在运行时，会打开 Terminal.app。现在 CodeIsland 能识别 Tern，卡片标为 Tern，并用 `tern focus` 切到会话所在的那个 block（有多个窗口时切到对应的窗口）。只有当 Tern 在前台、并且这个 block 正显示在屏幕上（当前会话的当前标签页里获得焦点的那个 block）时，Smart Suppress 才认为你在看它。hook 传来的 block id 和窗口 key 会先校验，再交给 `tern` 命令（#422，感谢 @Arete-FFF）
- **能识别 Qoder CN 桌面 App 了。** Qoder 国行独立 App（`Qoder CN.app`，hook 在 `~/.qoder-cn`）的会话以前被当成终端里跑的会话：没有 App 标签，Smart Suppress 不生效，点击也只会把 App 拉到前台。现在卡片显示 Qoder CN 标签，App 在前台时算作正在看，点击会切到该会话项目所在的窗口（#403，感谢 @52547XRR）
- **点击 DeepSeek Harness 的卡片会唤起 DeepSeek Harness。** DSH 的会话没有自己的终端，以前点击只会拉起一个无关的终端，或者什么都不发生。现在会把 DeepSeek Harness App 切到前台；带有终端信息的 `dsh` 会话仍然跳到对应终端（#392，感谢 @conghuhu）
- **Grok、Cline、pi、OpenClaw、Kiro、MiniMax、AiWork 和 MiMo 在 Buddy 上有了自己的编号。** Buddy 协议原来只有 16 个编号，这些 agent 发给 Buddy 时都显示成 Claude（MiMo 显示成 OpenCode）。现在每个都有自己的编号。仓库里的 Buddy 固件和 Wear OS 伴侣 App 会在专属像素图做出来之前，先用它们自己的名字显示（固件上 MiMo 画成 OpenCode，其余画成 Claude，和以前一样）；没有刷新固件的 Buddy 会把它们显示成 Claude。按 Buddy 的按键现在会聚焦它正显示的那个 agent 的会话，包括显示在别家编号上的来源，比如显示在 Trae、Qoder 编号上的 Trae CLI、Qoder CN，以前按了什么都找不到（#396，感谢 @vclub）
- **CodeIsland 的短 ssh 命令不再经过连接复用的 master。** `~/.ssh/config` 里配置了 ControlMaster/ControlPersist 时，睡眠或网络变化前建立的 master 会让经由它发出的每次检查都卡住，而 CodeIsland 的命令自己启动的 master 还会在命令结束后继续运行。现在这些命令和隧道一样，各自建立独立的连接

## [v1.0.41] - 2026-10-28

### English
- **The island no longer keeps a CPU core busy while its mascots move.** A moving mascot, the glow behind a waiting one, the shimmer on "Thinking…" and on a running tool's name, and the pulsing badge on the collapsed bar each asked for a redraw on every frame the display showed, and each redraw measured the whole island again: 120 times a second on a 120 Hz screen, every session card included, though the mascots only move 20 times a second. With the island open and a few sessions that took about a quarter of a core here, more on older Macs, and hovering to open it made it worse. Everything that moves now runs on one 20-frames-a-second clock and redraws only what moves: the open island does about a sixth of the work it did, the collapsed bar with a session running half, and an island with nothing running still does nothing. The behaviour previews in Settings run on the same clock (#381, thanks @finch-ift and @kuznetsov-m; #391, thanks @conghuhu)
- **Reduce Motion stills the waiting glow too, and Animation Speed "Off" stops redrawing.** Most mascots kept pulsing the glow behind them while they waited, even with Reduce Motion on; it now holds steady like the rest. With Settings → Mascots → Animation Speed set to Off, the mascots stood still but were redrawn on every frame; now they're drawn once
- **"Always allow" keeps working in the session you click it in.** Codex reads `~/.codex/rules` and `config.toml` only when a session starts, so the rule "Always" saved did nothing for the session you clicked it in, and the same command asked again and again. CodeIsland now answers that session's requests the rule covers itself, and only that session's; sessions started later get the rule from Codex. Gemini CLI, Qwen Code, the Qoder IDE, Trae CLI, ZCode, OpenCode, MiMo, pi, Oh My Pi, OpenClaw and DeepSeek Harness didn't keep "Always allow … this session" either: most allowed one call and asked again, while OpenCode and ZCode saved a broader rule of their own to the folder or project. CodeIsland now keeps it for the session for them too, and tells the agent only "allow". Requests of the same session that were already waiting when you click "Always" are answered with it if it covers them (#380, thanks @unaisshemim)
- **Codex "Always" saves rules Codex can use.** Codex matches a rule only against plain commands and checks every command on the line, so a rule from the first words of `cd app && make test` left `make test` asking, and one from `swift build 2>&1 | tail` or `cat ~/notes` never matched. "Always" now saves a rule for each command (up to four, all named on the link: "commands starting with cd app or make test"). A command Codex can't match against a rule holds for the session, and the link says so. An MCP tool's approval is saved only for a server your `config.toml` declares (not `codex_apps` or a plugin's server); otherwise the link says "this session"
- **MiniMax Code's "Always" covers its file tools.** It matched the rule `Read(*)` as a path, which never matched; the rule now names just the tool
- **Shortcuts work with a second display.** With a monitor attached, a shortcut often found the island somewhere you couldn't see it. With Display set to Auto, the island stayed on the MacBook while you worked on a monitor above it (or on the lower part of a taller monitor beside it), and after you moved between two windows of one app on different displays it took a few seconds to follow, so Toggle Panel opened or closed it on the other screen. Hide in Fullscreen hid the island whenever the app in front had a fullscreen window on any display, or just a maximized one on a larger monitor; Toggle Panel then opened an island that stayed hidden, and approve, deny and skip acted on a card you couldn't see. Now Auto follows the window in front on any display arrangement, Hide in Fullscreen only counts a fullscreen app on the island's own display, and a shortcut brings the island to you: onto the display you're working on, and over a fullscreen app until it closes again. On a hidden island a card shortcut first shows the card; the next press acts (#384, thanks @unaisshemim)
- **A pinned display stays pinned.** Settings → General → Display remembered the chosen display by its place in the list of displays, and that order follows the primary display: making a monitor the primary display, or reconnecting monitors in another order, quietly moved the island to the other display. It now remembers the display itself. While that display is unplugged the island follows Auto and goes back as soon as the display returns; meanwhile Settings shows the choice as "Pinned display (not connected)". An existing choice carries over unchanged
- **A half-typed answer survives the island moving to another display.** A question card kept what you had typed and picked (a typed answer, the "Other" text, the earlier answers of a multi-question card) in its view, which the island rebuilds whenever it moves to another display or the displays change, so all of it was lost. It's now kept for the request until it's answered or skipped, and with Display set to Auto the island no longer moves while your pointer is on it or you're typing into it; it follows once you've left it
- **pi and Oh My Pi ring once per task, when it's really done.** The chime played every time pi or Oh My Pi ended a run, but a retry, error recovery, compaction, a queued message or a subagent's result starts another run right after. One task could chime while still working, and a pi session handing work to a pi-subagents child chimed, with no reply, before the child had answered. CodeIsland now waits until pi (0.80.4 and later) or Oh My Pi (17.0.2 and later) has nothing left to run, and the card shows the final reply. Stopping a pi or Oh My Pi turn with Esc now ends it quietly, as in Claude Code. Older versions behave as before. Restart pi or Oh My Pi (or `/reload`) after updating (#386, thanks @uniStark)
- **A request you answer in Claude Desktop leaves the island when its call finishes.** Answering a Claude Code request in the Claude app, such as which branch the changes go on, changes the call's input, so the island didn't recognise the call finishing as the one it was waiting on, and the pending card stayed until your next message or the end of the turn. The call is now also known by the input it was first asked with, however long you take to answer; as before, the card goes without CodeIsland deciding anything for you (#389, thanks @Junyu06)
- **Claude Code's background compaction no longer wakes a finished card.** About 54 minutes after a turn ends, Claude Code compacts an idle session in the background before its prompt cache expires. CodeIsland took that for work: the finished card switched to "thinking" and stayed there, and a card the idle cleanup had already removed came back. The compaction now leaves the card as it was (no "thinking", no sound, the last reply kept, idle cleanup on schedule), and a removed card stays gone. A compaction during a turn and a manual /compact still show "Compacting context…" (#388, thanks @Junyu06)
- **Clear idle cards from the session list.** When the expanded list has idle cards, a trash button in its header asks in a banner above the list whether to remove them ("Remove 3 idle cards?"), and marks the cards it would remove. A session that is working, waiting for you or still running a subagent is never removed, and a parent and its child sessions go together or not at all. Removing only takes cards off the island, not the conversations: a card comes back as soon as its session does something again (a prompt, a tool, a permission request or a question). Until then, session discovery and other background updates don't bring it back; restarting CodeIsland forgets which cards you removed (#385, thanks @alvinli1991)
- **Clicking a Codex Desktop card opens its thread.** The jump raised Codex's window but left it on whichever thread it showed last; it now opens the card's own thread, and a minimized window comes back. Raising any desktop app (Codex, Claude, an IDE, a harness's app) also brings forward the copy that is running, instead of launching another install with the same bundle id, such as an old Codex.app next to ChatGPT.app (#387, thanks @ljt990218)
- **DeepSeek Harness has a mascot of its own.** DSH cards showed Claude's crab; they now show a pixel DeepSeek whale that bobs while idle, spouts while a turn runs and raises an alert dot when DSH waits for you. Settings → Mascots lists it too (#390, thanks @conghuhu)
- **Grok and DeepSeek Harness get their own section in Group by CLI.** Their sessions were listed under "Other"

### 中文
- **吉祥物动起来时，灵动岛不再一直占着一个 CPU 核心。** 正在动的吉祥物、等待中吉祥物身后的光晕、「思考中」和运行中工具名上的流光，以及收起状态栏上闪动的提醒图标，都会让屏幕每刷新一帧就重绘一次，而每次重绘都要把整个灵动岛重新排版：在 120 Hz 屏幕上每秒 120 次，连每张会话卡片都一起重算，尽管吉祥物本身每秒只动 20 帧。展开灵动岛、开着几个会话时，在本机要占掉约四分之一个核心，旧一些的 Mac 更多，鼠标悬停展开时尤其明显。现在所有动画共用一个每秒 20 帧的时钟，只重绘真正在动的部分：展开时的工作量约为原来的六分之一，收起且有会话运行时约为一半，没有会话在运行时依然完全不占用。设置里「行为」页的预览动画也改用同一个时钟（#381，感谢 @finch-ift 和 @kuznetsov-m；#391，感谢 @conghuhu）
- **「减弱动态效果」也会让等待光晕静止，动画速度设为「关闭」后不再重绘。** 以前大多数吉祥物等待时身后的光晕，即使开了「减弱动态效果」也照样闪动，现在会和其他动画一样保持静止。「设置 → 角色 → 动画速度」设为「关闭」时，吉祥物虽然不动，却仍每帧重绘一次；现在只绘制一次
- **「始终允许」在你点它的会话里一直有效。** Codex 只在会话启动时读取 `~/.codex/rules` 和 `config.toml`，所以「始终允许」保存的规则对点下它的那个会话不起作用，同一条命令一遍遍地问。现在由 CodeIsland 替这个会话回答规则覆盖到的请求，且只限这个会话；之后新开的会话由 Codex 自己读取规则。Gemini CLI、Qwen Code、Qoder IDE、Trae CLI、ZCode、OpenCode、MiMo、pi、Oh My Pi、OpenClaw 和 DeepSeek Harness 原本也没有保住「本会话始终允许」：多数只放行这一次，下次照样问；OpenCode 和 ZCode 则把范围更大的规则存进了目录或项目。现在同样由 CodeIsland 在本会话内保持，并且只告诉 agent「允许」。点「始终允许」时同一会话里已在排队、且被它覆盖的请求也会一起放行（#380，感谢 @unaisshemim）
- **Codex 的「始终允许」只保存 Codex 用得上的规则。** Codex 只对纯命令匹配规则，而且一行里的每条命令都要匹配：从 `cd app && make test` 开头几个词生成的规则管不到 `make test`，从 `swift build 2>&1 | tail` 或 `cat ~/notes` 生成的规则永远匹配不上。现在「始终允许」为每条命令各存一条规则（最多四条，链接逐条写明，如「始终允许以 cd app 或 make test 开头的命令」）。Codex 无法用规则匹配的命令改为在本会话内有效，链接也如实写明。MCP 工具的授权只在 `config.toml` 声明了该服务器时才保存（`codex_apps` 和插件的服务器不算），否则链接写「本会话」
- **MiniMax Code 的「始终允许」也覆盖文件工具。** 它把规则 `Read(*)` 当成路径比较，从来匹配不上；现在规则只写工具名
- **双显示器下快捷键也能正常使用。** 以前接上外接显示器后，快捷键常常作用在一个你看不见的灵动岛上。显示器设为「自动」时，在 MacBook 上方的显示器上工作（或在旁边更高的显示器的下半部分），灵动岛会一直留在 MacBook 上；在两块屏幕上同一个 App 的两个窗口之间切换后，它要过几秒才跟过来，于是「切换面板」在另一块屏幕上展开或收起。「全屏时隐藏」只要前台 App 在任意一块屏幕上有全屏窗口（甚至只是在更大的显示器上最大化的窗口）就会隐藏灵动岛，这时「切换面板」展开的灵动岛仍然看不见，批准、拒绝、跳过则作用在你看不到的卡片上。现在「自动」在任何显示器排列下都跟随前台窗口，「全屏时隐藏」只看灵动岛所在的那块屏幕，快捷键会把灵动岛带到你面前：移到你正在使用的屏幕上，在全屏 App 上方显示，直到再次收起。灵动岛隐藏时，卡片快捷键第一次按下只显示卡片，再按一次才执行（#384，感谢 @unaisshemim）
- **固定的显示器不会再变。** 「设置 → 通用 → 显示器」以前按显示器在列表中的位置记住你的选择，而这个顺序跟随主显示器：把外接显示器设为主显示器，或换个顺序重新连接显示器，灵动岛就会悄悄换到另一块屏幕上。现在记住的是显示器本身。这块显示器断开期间，灵动岛按「自动」显示，重新连接后立即回到它上面；这期间设置里显示为「已固定的显示器（未连接）」。已有的选择会原样保留
- **灵动岛换到另一块屏幕时，问题卡片上没打完的回答不会丢。** 问题卡片把你输入和选择的内容（打了一半的回答、「其他」里的文字、多题卡片前面几题的答案）存在视图里，而灵动岛每次换屏或显示器变化都会重建视图，这些内容就全没了。现在它们跟着请求保存，直到回答或跳过；显示器设为「自动」时，鼠标停在灵动岛上或正在里面输入时也不再搬家，等你离开后再跟过去
- **pi 和 Oh My Pi 一个任务只响一次，而且是真正做完时。** 以前 pi 或 Oh My Pi 每结束一轮运行就响一次，但重试、错误恢复、上下文压缩、排队的消息或子代理的结果都会紧接着开始新的一轮：任务还在进行就响了，pi 把工作交给 pi-subagents 子代理时，父会话会在子代理答复之前先响一次，而且没有回复内容。现在 CodeIsland 会等到 pi（0.80.4 及以上）或 Oh My Pi（17.0.2 及以上）没有后续要运行时才结束回合，卡片显示最终回复。用 Esc 停止 pi 或 Oh My Pi 的回合现在也会安静结束，和 Claude Code 一样。更早的版本行为不变。更新后请重启 pi 或 Oh My Pi（或执行 `/reload`）（#386，感谢 @uniStark）
- **在 Claude 桌面版里回答过的请求，调用结束时卡片随即消失。** 在 Claude 桌面版里回答 Claude Code 的请求（比如改动放在哪个分支）会改变这次调用的输入，灵动岛于是认不出结束的正是它在等的那个调用，待处理卡片一直留到下一条消息或这一轮结束。现在也按调用最初请求时的输入来认，不管你隔多久才回答；卡片撤下时照旧不替你做任何决定（#389，感谢 @Junyu06）
- **Claude Code 的后台压缩不再唤醒已完成的卡片。** 一轮结束大约 54 分钟后，Claude Code 会赶在提示缓存过期前，在后台压缩闲着的会话。CodeIsland 把这当成了在干活：已完成的卡片变回「思考中」并一直停着，已被空闲清理掉的卡片也会重新出现。现在这次压缩不会改动卡片（不进入「思考中」、不响提示音、保留最后一条回复，空闲清理照常进行），已清理的卡片也不会回来。一轮进行中的压缩和手动 /compact 仍显示「Compacting context…」（#388，感谢 @Junyu06）
- **一键清理会话列表里的空闲卡片。** 展开的会话列表里有空闲卡片时，标题栏会出现一个垃圾桶按钮，点一下会在列表上方询问是否移除（「移除 3 张空闲卡片？」），并标出会被移除的卡片。正在工作、在等你处理、或还有子代理在运行的会话不会被移除；父会话和它的子会话要么一起移除，要么都保留。移除只是把卡片从灵动岛上拿掉，对话本身不受影响：会话一有新动作（新的提示、工具调用、权限请求或提问），卡片就会回来。在那之前，会话发现等后台更新不会让它重新出现；重启 CodeIsland 后不再记得移除过哪些卡片（#385，感谢 @alvinli1991）
- **点 Codex 桌面版的卡片会打开对应的对话。** 以前跳转只把 Codex 窗口拉到前台，停在它上次显示的对话；现在直接打开这张卡片的对话，最小化的窗口也会恢复。唤起任何桌面 App（Codex、Claude、IDE、托管 agent 的 App）时，也改为把正在运行的那一份拉到前台，不会再拉起另一份同 bundle id 的安装（比如 ChatGPT.app 旁边残留的旧 Codex.app）（#387，感谢 @ljt990218）
- **DeepSeek Harness 有了自己的吉祥物。** DSH 的卡片以前显示的是 Claude 的螃蟹；现在是一只像素风 DeepSeek 鲸鱼：空闲时轻轻浮动，干活时喷水，等你批准或回答时亮起提醒点。设置 → 角色里也能看到它（#390，感谢 @conghuhu）
- **「按 CLI 分组」里 Grok 和 DeepSeek Harness 有了自己的分组。** 以前它们的会话被归到「其他」

## [v1.0.40] - 2026-10-23

### English
- **An interrupted turn no longer rings "done".** Stopping a turn yourself (Esc in Claude Code, a stopped Hermes turn, a cancelled Cline task) played the task-complete chime as if it had finished. It now ends quietly; each agent's card behaves as before
- **A subagent's failure no longer hides its parent's completion push.** A subagent that ended on an error pushed that error under its parent's card, and the push dedupe then dropped the parent's own "done" moments later, so the phone heard "error" for a turn that finished fine. Only a session's own failure pushes now
- **Smart Suppress covers queued completion cards too.** A completion card that waited behind another one appeared even when its session's terminal tab was the one in front. The tab check now runs whenever a card actually appears, right away or out of the queue
- **Follow-up reminders from several sessions all ring.** Reminders shared the failed-turn sound's debounce, so a second session's reminder right after another's stayed silent
- **A Cursor Task folded into its chat stays quiet.** With Agent Sub-Sessions on Merge into main or Hide, a Task whose own Stop folds its card away no longer rings, pushes or opens a completion card for a card that no longer exists
- **An aborted AiWork stream isn't chased as finished.** It no longer gets a "still waiting · finished" reminder and push
- **A turn that ends without a card hands the island on.** A Hermes gateway chat, or a Stop with On completion set to Glance dot or Do nothing, kept the island's active spot instead of passing it to another working session
- **Silent tool steps no longer ask the window server whether the screen is locked.** With sounds on, every tool hook read the lock state on the main thread before checking whether that event plays a sound at all
- **Agent Sub-Sessions treats every kind of child the same way.** Codex subagent threads, Cursor Tasks, plugin-proxied sessions (such as omo in OpenCode) and children that name their parent (pi, Oh My Pi) now go through one set of rules. With Show separately, a Codex thread or Cursor Task whose parent is known keeps its own card but stays quiet (no chime, completion card or push), as pi children already did; its approvals and questions still alert you. A child stays where it started: switching the setting mid-run, or Cursor's process becoming ambiguous, no longer moves it between cards
- **Hide never answers a request for you.** In some cases Hide approved a hidden child's request automatically. Now a Codex or Cursor child's request shows on a card of its own (or goes back to Codex's auto-review), and a plugin-proxied request goes back undecided so the agent asks you itself. A request that's waiting is also never denied because its card was folded or hidden by a background pass
- **Codex subagent fixes.** With Merge into main, a folded thread's follow-up turns show up again (they were dropped), and a thread's Stop no longer ends its parent's turn early. A rollout that says a thread is a root beats a same-process guess, Desktop threads only fold into Desktop cards, and Desktop grandchildren fold into the right card
- **Remote hosts no longer lose events.** The remote hook sent its event and closed the connection at once, and macOS's network listener silently drops a connection whose client has already closed before it is set up, so remote sessions lost events (5 to 23 of 80 in a test run even with an idle island, nearly all of them while the island was busy), and a lost Stop or SessionEnd left a card behind. The island now accepts hook connections with a plain socket on a background queue, where the kernel keeps every request until it is read, however early its hook closed. Remote tool steps still leave right after sending, so a tool call on a remote host doesn't wait for a round trip; lifecycle events wait briefly for the island's answer so an older CodeIsland doesn't lose them either
- **One reading of every hook, local or remote.** The bridge's understanding of hooks (which agent sent it, Cursor's imported Claude hooks, Cline, Hermes, Gemini answers and more) moved into a single component the island also runs on events from remote hosts, so a fix lands for both at once. The remote hook now sends facts about its environment instead of interpreting events itself; it is updated on the next connect. `docs/hook-edge-protocol.md` describes the protocol for other clients such as the community Windows bridge
- **Remote sessions can't act on this Mac.** A remote session's process id is never watched or signalled here, its transcript path is never read from this Mac's disk, Smart Suppress never inspects this Mac's terminals for it, and links in its replies open only on the web. "Always allow" on a remote Codex request now holds for that session instead of writing a rule into this Mac's `~/.codex`, and a remote Codex request is never handed to auto-review because of this Mac's Codex settings. A hook could also name any program as its Herdr binary, and CodeIsland ran it while checking whether the Herdr pane was in front: it now only runs a program called `herdr`, and never for a remote session. Rules an earlier version saved for a remote request stay in `~/.codex/rules/codeisland.rules` until you remove them
- **iPhone Buddy can't answer requests for now.** The Mac accepted every iPhone Buddy that found it without checking which device it was, so any nearby device running the app could approve, deny or answer a pending request. Until Buddy can pair with the Mac it still shows your sessions but can't answer for you; Settings → iPhone Buddy says so
- **Only you approve a request.** When an agent's activity suggested that a pending approval had been answered in the terminal, CodeIsland answered it "allow", on any tool step in the same session from any agent. Claude Code's and Codex's approvals carry no id and subagents share their parent's session, so a subagent reading a file could approve the parent's pending command. A request CodeIsland drops on its own is now answered with no decision, so the agent asks in its own prompt, and it counts as stale only on a step from the same agent with the same tool and input. A session ending, a hook going away or a replaced request no longer answers "deny" for you either, and requests are matched to their own card, so another host can't answer a local one by its id. A request too large for the island to read (over 10 MB) is left to its agent as well, instead of being denied
- **Codex "Always" says exactly what it saves.** The rule came from a `prefix_rule` anywhere in the request, including text the model wrote, and the card never showed it, so a request to run `ls -la` could save a rule allowing every `bash` command. The rule now comes from the command itself (its first three words), and the link names it: "Always allow commands starting with git push --force — saved to ~/.codex/rules". A request no rule can describe is allowed for the session instead
- **Each remote host talks to the island over a socket of its own.** Remote hooks reached the same socket as local ones and said themselves which host they came from, so anything on a remote host that could reach the forwarded socket could leave the host out and be taken for a local session, or claim to be another host. Each connected host now gets its own socket in a private folder, the island stamps every request arriving there with that host whatever it claims, and the Mac's own socket refuses requests that claim to come from a remote host. The SSH tunnel starts only after the host's socket is listening, so it never leads to a socket someone else holds. On the remote host, the forwarded socket is now set to the SSH user alone; a new per-host option, Agents Run as Other Users, opens it to the other accounts there for agents that run in containers or under sudo
- **A remote host can't wear the island down.** Each host now has limits (1 MB per request, 300 s to finish sending one, 64 open connections, 32 requests waiting for an answer), so one host can't use up the island's memory or connections and starve local agents' approvals
- **The island's socket on a remote host sits in a private folder.** The forwarded socket is now `/tmp/codeisland-<uid>/island.sock`, in a folder only the SSH user can enter, checked before the tunnel starts and again once it is up; if a check fails, the host says why instead of connecting. On the Mac, each host's socket moved into your private temporary folder, which no other account can create first. The remote hook also asks the kernel who is listening before it sends anything. An agent started before the update still runs the old hook command, which now tries that folder first, so a tunnel an older version left running can't swallow its events. On an SSH host, Hermes asks once more to approve CodeIsland's hooks, because their command changed (see Hermes in the README)
- **Host settings can't turn into commands.** Every ssh call now ends its options before the host, so a host or user field starting with `-` (such as `-oProxyCommand=…`) can't become an ssh option, and the values CodeIsland puts into commands on the host are shell-quoted. A host with an empty id no longer connects
- **A second CodeIsland quits instead of taking over.** Launching another copy while one was running took the hook socket away from the first. The second copy now quits; to run a development build alongside, give it its own `CODEISLAND_SOCKET_PATH` (`scripts/dev-hot-restart.sh --socket-path …`). That script now stops only the build it started, never the installed app
- **Hooks only talk to a socket you own.** `/tmp/codeisland-<uid>.sock` is a predictable path, and on a Mac shared by several accounts another user could create it first: CodeIsland then failed to listen without saying so, and every hook (the bridge, the pi, Oh My Pi, OpenCode and OpenClaw plugins, the remote hook) sent its events, prompts and commands there, where an answer could approve a tool and rewrite its input. Every client now checks that the socket belongs to its own user before sending anything, and the bridge also checks who is listening; if the path is held by someone else, Settings → Hooks says by whom, with a Try Again button. The bridge's debug log, which holds every hook's raw input, is now readable only by you and is never written through a link
- **Your session file and hook scripts are yours alone.** `~/.codeisland` was readable by the other accounts on the Mac, and its `sessions.json` holds every session's last prompt and reply. The folder is now private to you (files 0600, scripts 0700), and existing installs are tightened at launch
- **The bridge log records what each hook was, not what it said.** Since June it wrote every hook's full input (prompts, commands, file contents) to `/tmp/codeisland-bridge.log`, without a size limit. It now writes one line per hook (event, source, session, tool and field names, no values), keeps about 5 MB, and logs whole payloads only with `CODEISLAND_DEBUG=1`
- **Diagnostics exports leave out secrets and conversations.** The export copied each CLI's settings verbatim, API tokens in `env` included, and the whole sessions file. Settings are now redacted (env values, keys, tokens, passwords, auth headers, well-known key formats), and sessions keep their structure with prompts cut to 80 characters and no replies, as the export's description says
- **Links in replies open only on the web.** In every session, a link in an agent's reply opens only if it is http, https or mailto; a `file:` or app link, which an agent could write to run something when clicked, does nothing
- **OpenCode's terminal title can't carry escape codes.** The plugin wrote the session title to the terminal with only newlines removed, so a title holding control characters could send other terminal sequences (such as a clipboard write). They are now removed (plugin v11)
- **An approval waits as long as its agent does.** A held approval or question was cancelled after 5 minutes although the agent waits up to a day, so an approval left while you stepped away could no longer be answered. It now stays answerable until its agent gives up. When one waiting hook is killed, only its own request goes away: the other requests of the same session used to be denied with it
- **Remote tool steps that arrive out of order keep the running tool.** A long tool result from a remote host can arrive after the next tool has started; the card no longer marks the newer tool finished because of it
- **Less work on the main thread.** Session titles, model names, Cursor's YOLO badge and the end-of-turn check for desktop apps are read in the background now, and session discovery runs entirely off the main thread. A title that came from a hook or from Codex's app-server is no longer cleared by a session store that has none, so a Codex subagent card split out of its parent keeps its agent's name. A pending approval or question no longer makes every hook re-split the card's text for an ESP32 Buddy that isn't connected (137 ms a hook behind a 1 MB prompt), and `sessions.json` keeps the first 64 K characters of each prompt and reply instead of re-encoding a whole pasted log on every save
- **A launch leaves hook configs that are already current alone.** Every launch rewrote about 15 of your CLI configs (Codex, Cursor, Gemini, Qwen, Factory, Trae and others) with nothing changed but their key order, so dotfiles under git showed a diff after each launch. A config is now written only when its hooks need to change
- **A grep that Claude Code runs is no longer mistaken for its session.** Claude Code's own binary is also the `grep`, `find` and `rg` that its shell and Grep tool run, and its background helpers. Session discovery could bind a card to one of those processes, so the card disappeared when the grep finished, and an orphaned grep could be sent SIGTERM and its card removed. Cards now follow only Claude Code's CLI, and CodeIsland never signals one of its helpers
- **Claude Code sessions sharing a folder keep their own process.** With several sessions open in one folder (several terminals in your home folder, say), discovery gave the newest transcript to whichever process it found first: a card could follow another session's process and disappear when that terminal closed, and the other session got no card until its next hook. CodeIsland now pairs each process with the session Claude Code itself records for it; with older Claude Code it works as before
- **Codex's state database is read while Codex has it closed.** Codex deletes the database's WAL files whenever its last connection closes (an idle Codex Desktop, for one), and every read CodeIsland made then failed, so Desktop threads, subagent links, finding a thread's transcript and the end-of-turn check came up empty. CodeIsland now reads the closed database as a snapshot, and never creates or changes anything in `~/.codex`
- **pi is recognized by its own program only.** pi and Oh My Pi were matched by the start of a program's name, so pinentry (which gpg starts to sign a commit), pigz or pico in a pi session's folder could be taken for pi: the card followed it and went when it exited, and once orphaned it could be sent SIGTERM. Now only `pi`, `omp` or pi's npm package counts
- **Smaller fixes.** A malformed `_ppid` in a hook can no longer crash CodeIsland; remote card keys no longer get the host prefix twice; a SessionStart no longer unlinks a child from its parent; guesses by process id never match a card on another host; subagent rows created by a request take the hook's agent type

### 中文
- **自己打断的回合不再响「完成」。** 自己停止一个回合（Claude Code 里按 Esc、停止 Hermes 回合、取消 Cline 任务）时，以前会响「任务完成」提示音，好像它真的做完了。现在会安静结束，各 agent 的卡片表现不变
- **子代理出错不再吞掉父会话的完成推送。** 子代理以错误结束时，错误推送记在父卡片名下，几秒后父会话自己的「完成」推送被去重规则丢掉，手机上只收到「出错」，实际这个回合是正常完成的。现在只有会话自己的失败才会推送
- **智能抑制也覆盖排队中的完成卡片。** 排在另一张卡片后面的完成卡片，即使它的终端标签页就在前台，也照样弹出。现在每次卡片真正出现时（立即或从队列中出来）都会检查标签页
- **多个会话的跟进提醒都会响。** 提醒和「回合失败」提示音共用同一个防抖，另一个会话刚提醒过时，紧接着的提醒就不响了
- **折叠进对话的 Cursor Task 保持安静。** 「Agent 子会话」设为合并到主会话或隐藏时，因自身 Stop 而被折叠掉的 Task 卡片，不再响铃、推送，也不会为已经不存在的卡片弹出完成卡片
- **被中止的 AiWork 流不再被当成已完成去跟进。** 不再收到「仍在等待 · 已完成」的提醒和推送
- **不弹卡片就结束的回合会让出刘海位置。** Hermes 网关对话，或「任务完成时」设为「仅亮起指示点」或「无动作」时的 Stop，以前会一直占着刘海的活跃位置，不让给其他正在工作的会话
- **静默的工具步骤不再向窗口服务器查询锁屏状态。** 声音开启时，每个工具 hook 都会先在主线程读取锁屏状态，然后才检查这个事件是否需要响铃
- **「Agent 子会话」对各类子会话一视同仁。** Codex 子线程、Cursor Task、插件代理的会话（例如 OpenCode 里的 omo），以及会声明父会话的子代理（pi、Oh My Pi）现在走同一套规则。「独立显示」时，能确定父会话的 Codex 子线程和 Cursor Task 保留自己的卡片，但保持安静（不响铃、不弹完成卡片、不推送），和 pi 子代理一样；它们的审批和提问仍会提醒。子会话在哪里开始就留在哪里：运行中切换设置，或 Cursor 进程变得无法区分，都不会再把它挪到别的卡片上
- **「隐藏」不再替你回答请求。** 以前「隐藏」在某些情况下会自动批准被隐藏的子会话的请求。现在 Codex 或 Cursor 子会话的请求会显示在它自己的卡片上（或交回 Codex 的自动审查），插件代理的请求原样交回、不作决定，由 agent 自己来问你。正在等待的请求也不会因为卡片被后台流程折叠或隐藏而被拒绝
- **Codex 子线程修复。** 「合并到主会话」时，已折叠的子线程后续的回合重新显示（以前会丢）；子线程的 Stop 也不会再提前结束父会话的回合。rollout 记录表明是根线程时，优先于同进程的推测；桌面版子线程只会并入桌面版卡片；桌面版的孙线程会并入正确的卡片
- **远程主机不再丢事件。** 远程 hook 发完事件就立刻关闭连接，而 macOS 的网络监听器会悄悄丢掉「建立前客户端就已关闭」的连接，于是远程会话会丢事件（即使灵动岛空闲，一轮测试里 80 个也会丢 5 到 23 个；灵动岛忙时几乎全丢），丢了 Stop 或 SessionEnd 就会留下僵尸卡片。现在灵动岛改用后台队列上的普通 socket 接收 hook 连接，内核会把每个请求保留到被读取为止，不管 hook 多早关闭。远程的工具事件仍然发完就走，远程主机上的每次工具调用不用等一次往返；生命周期事件会短暂等待灵动岛的回复，这样旧版 CodeIsland 也不会丢
- **本机和远程的 hook 用同一套解读。** bridge 对 hook 的理解（是哪个 agent 发来的、Cursor 导入的 Claude hook、Cline、Hermes、Gemini 的答复格式等）收进了一个组件，灵动岛也用它处理来自远程主机的事件，修一处两边同时生效。远程 hook 改为只发送环境信息、不再自己解读事件，下次连接时会自动更新。`docs/hook-edge-protocol.md` 说明了这个协议，供社区的 Windows bridge 等其他客户端参考
- **远程会话不能再在本机上执行操作。** 远程会话的进程号不会在本机被监控或发送信号，它的 transcript 路径不会从本机磁盘读取，智能抑制不会为它检查本机终端，它回复里的链接只会在浏览器中打开。对远程 Codex 请求点「总是允许」，现在只在该会话内有效，不再往本机的 `~/.codex` 写规则；远程 Codex 请求也不会因为本机的 Codex 设置而交给自动审查。另外，hook 可以把任意程序声明为 Herdr 可执行文件，CodeIsland 在检查 Herdr 面板是否在前台时会运行它；现在只运行名为 `herdr` 的程序，远程会话则一律不运行。旧版本为远程请求保存的规则仍留在 `~/.codex/rules/codeisland.rules` 里，不需要的话请自行删除
- **iPhone Buddy 暂时不能替你回答请求。** Mac 以前会接受任何找到它的 iPhone Buddy，并不核对是哪台设备，于是附近任何运行这个 App 的设备都能批准、拒绝或回答挂起的请求。在 Buddy 能与 Mac 配对之前，它仍会显示你的会话，但不能替你作答；「设置 → iPhone Buddy」里有说明
- **只有你能批准请求。** 以前 agent 的活动一旦显示某个挂起的审批「已经在终端里回答过」，CodeIsland 就会替它回答「允许」，而且同一会话里任何 agent 的任何工具步骤都算数。Claude Code 和 Codex 的审批请求不带 id，子代理又和父会话共用会话，于是一个子代理读一下文件，就可能批准父会话正在等待的命令。现在 CodeIsland 自行撤掉的请求一律回复「不做决定」，由 agent 在自己的提示里询问你；而且只有同一个 agent 的、工具和输入都一致的步骤，才会让请求被视为过期。会话结束、hook 退出、请求被取代时，也不会再替你回答「拒绝」；请求只和它自己的卡片匹配，其他主机无法凭 id 回答本机的请求。灵动岛读不完的超大请求（超过 10 MB）现在也交给 agent 自己处理，不再直接拒绝
- **Codex 的「总是允许」会明确写出它保存的规则。** 以前规则取自请求中任意位置的 `prefix_rule`（包括模型写的内容），卡片上也从不显示，于是一个运行 `ls -la` 的请求，可能保存一条允许所有 `bash` 命令的规则。现在规则取自命令本身（前三个词），链接会写明，例如「总是允许以 git push --force 开头的命令——保存到 ~/.codex/rules」。无法用规则描述的请求，改为只在本次会话内允许
- **每台远程主机通过自己的 socket 与灵动岛通信。** 以前远程 hook 和本机 hook 连的是同一个 socket，由 hook 自己说明来自哪台主机，于是远程主机上任何能连到转发 socket 的程序，都可以不写主机、被当成本机会话，或者冒充另一台主机。现在每台连接的主机在一个私有目录里有自己的 socket，灵动岛给从那里进来的每个请求盖上这台主机的章，不管它自称什么；本机的 socket 则拒绝自称来自远程主机的请求。SSH 隧道只在这台主机的 socket 开始监听之后才建立，因此不会通向别人占用的 socket。远程主机上转发出来的 socket 现在只有 SSH 用户本人能用；新增的主机选项「Agent 以其他用户身份运行」，可以为在容器或 sudo 下运行的 agent，向那台主机上的其他账户开放
- **远程主机无法拖垮灵动岛。** 每台主机现在都有上限（单个请求 1 MB、发完一个请求最多 300 秒、同时打开 64 个连接、同时等待答复的请求 32 个），一台主机无法耗尽灵动岛的内存或连接，进而让本机 agent 的审批失效
- **远程主机上的 socket 放进了私有目录。** 转发出来的 socket 现在是 `/tmp/codeisland-<uid>/island.sock`，所在目录只有 SSH 用户能进入；隧道建立前会检查一次，建立后再检查一次，检查不通过时主机会说明原因，而不是继续连接。在 Mac 上，各主机的 socket 移到了你的私有临时目录，其他账户无法抢先创建。远程 hook 在发送任何内容之前，也会先向内核确认正在监听的是谁。更新前就已启动的 agent 仍在用旧的 hook 命令，现在它会先找这个目录，旧版本遗留的隧道不会再吞掉它的事件。在 SSH 主机上，Hermes 会再请你批准一次 CodeIsland 的 hook，因为命令变了（见 README 中 Hermes 的说明）
- **主机设置不会变成命令。** 现在每个 ssh 调用都会在主机名之前结束选项，以 `-` 开头的主机或用户字段（比如 `-oProxyCommand=…`）不会再被当成 ssh 选项；CodeIsland 放进远程命令里的值也都做了 shell 转义。id 为空的主机不再连接
- **第二个 CodeIsland 会直接退出，不再抢占。** 以前在一个实例运行时再启动一份，会把 hook socket 从第一个手里抢走。现在第二份会直接退出；如果要同时运行开发版，请给它单独的 `CODEISLAND_SOCKET_PATH`（`scripts/dev-hot-restart.sh --socket-path …`）。这个脚本现在只会停掉它自己启动的构建，不会再停掉已安装的 App
- **hook 只会连到属于你自己的 socket。** `/tmp/codeisland-<uid>.sock` 是可预测的路径，在多个账户共用的 Mac 上，别的用户可以抢先创建它：CodeIsland 会无声地监听失败，而所有 hook（bridge，pi、Oh My Pi、OpenCode、OpenClaw 插件，远程 hook）都会把事件、提示词和命令发到那里，对方的答复还能批准工具调用、改写工具输入。现在每个客户端在发送任何内容之前，都会确认 socket 属于自己的用户，bridge 还会核对正在监听的是谁；路径被别人占用时，「设置 → Hooks」会说明被谁占用，并提供「重试」按钮。bridge 的调试日志记录着每个 hook 的原始输入，现在只有你自己能读，也不会再通过链接写入
- **会话文件和 hook 脚本只属于你自己。** `~/.codeisland` 以前其他账户也能读，而其中的 `sessions.json` 存着每个会话最近的提示词和回复。现在这个目录只有你能访问（文件 0600，脚本 0700），已有的安装会在启动时自动收紧权限
- **bridge 日志只记录 hook 是什么，不记录它说了什么。** 从 6 月起，它会把每个 hook 的完整输入（提示词、命令、文件内容）写进 `/tmp/codeisland-bridge.log`，而且没有大小限制。现在每个 hook 只记一行（事件、来源、会话、工具和字段名，不含值），最多保留约 5 MB，只有设置 `CODEISLAND_DEBUG=1` 时才记录完整内容
- **诊断导出不再包含密钥和对话内容。** 导出以前会原样复制各个 CLI 的设置（包括 `env` 里的 API token）和整个会话文件。现在设置会先脱敏（env 的值、各类 key、token、密码、认证头、常见密钥格式），会话只保留结构，提示词截到 80 个字符、不含回复，和导出说明一致
- **回复里的链接只会在浏览器中打开。** 在所有会话里，agent 回复中的链接只有 http、https 或 mailto 才能打开；`file:` 或 app 链接（agent 可以借此让你点击后运行某些东西）点了不会有反应
- **OpenCode 写入的终端标题不能再夹带控制字符。** 插件写终端标题时只去掉了换行，标题里的控制字符可以发出其他终端序列（比如写入剪贴板）。现在会全部去掉（插件 v11）
- **审批会一直等到 agent 放弃为止。** 等待中的审批或提问以前 5 分钟后就会被取消，而 agent 最长会等一天，于是离开座位期间收到的审批，回来后已经无法回答。现在会一直可以回答，直到 agent 自己放弃。某个等待中的 hook 被杀掉时，只会撤掉它自己的请求；以前同一会话的其他请求会被一并拒绝
- **远程工具事件乱序到达时，不会误报正在运行的工具已结束。** 远程主机上较长的工具结果，可能在下一个工具开始之后才到达；卡片不会再因此把新工具标记为已完成
- **主线程的负担更轻。** 会话标题、模型名、Cursor 的 YOLO 标记，以及桌面 app 的回合结束检测，现在都在后台读取；会话发现的扫描也全部移出了主线程。来自 hook 或 Codex app-server 的标题，不会再被一个没有标题的会话存储清空，所以从父会话拆出来的 Codex 子线程卡片会保留它的 agent 名称。有待处理的审批或提问时，每个 hook 不再为没有连接的 ESP32 Buddy 重新切分卡片文字（1 MB 的 prompt 下每个 hook 要 137 ms）；`sessions.json` 只保留每条 prompt 和回复的前 64K 个字符，不再每次保存都重新编码整段粘贴进来的日志
- **启动时不再改写已经是最新的 hook 配置。** 以前每次启动都会把大约 15 个 CLI 配置（Codex、Cursor、Gemini、Qwen、Factory、Trae 等）重写一遍，内容不变，只是键的顺序变了，放在 git 里管理的 dotfiles 每次启动都会出现 diff。现在只有 hook 确实需要改动时才写入
- **Claude Code 跑的 grep 不再被当成它的会话。** Claude Code 自己的可执行文件同时也是它的 shell 和 Grep 工具调用的 `grep`、`find`、`rg`，以及它的后台辅助进程。会话发现可能把卡片绑到这些进程上：grep 一结束卡片就消失；成了孤儿的 grep 还可能被发 SIGTERM，连同卡片一起移除。现在卡片只跟随 Claude Code 的 CLI 进程，CodeIsland 也不会再向它的辅助进程发信号
- **同一文件夹里的 Claude Code 会话各自跟随自己的进程。** 同一个文件夹里开着多个会话时（比如主目录里开了好几个终端），会话发现会把最新的转录交给它最先找到的那个进程：卡片可能跟着别的会话的进程走，那个终端一关卡片就消失，而另一个会话要等到下一次 hook 才有卡片。现在 CodeIsland 按 Claude Code 自己为每个进程记录的会话来配对；旧版 Claude Code 的行为保持不变
- **Codex 关闭数据库时也能读取它的状态库。** Codex 每次关闭最后一个连接（比如 Codex Desktop 空闲时）都会删掉数据库的 WAL 文件，此时 CodeIsland 的读取全部失败，Desktop 线程、子代理关联、线程转录的定位和回合结束检测都会落空。现在 CodeIsland 会把已关闭的数据库当作快照读取，也绝不会在 `~/.codex` 里创建或修改任何东西
- **pi 只按它自己的程序名识别。** 以前按程序名的开头匹配 pi 和 Oh My Pi，所以 pi 会话目录里的 pinentry（gpg 签名提交时会启动它）、pigz、pico 可能被当成 pi：卡片会跟着它走，它一退出卡片就消失，成了孤儿时还可能被发 SIGTERM。现在只认 `pi`、`omp` 或 pi 的 npm 包
- **其他小修复。** hook 里格式错误的 `_ppid` 不会再让 CodeIsland 崩溃；远程卡片的 key 不会再重复加主机前缀；SessionStart 不会再解除子会话和父会话的关联；按进程 id 的推测不会匹配到其他主机上的卡片；由请求创建的子任务行会使用 hook 里的 agent 类型

## [v1.0.39] - 2026-10-22

### English
- **Releases ship the code they list again.** v1.0.36, v1.0.37 and v1.0.38 carried v1.0.35's app and hook bridge under new version numbers. After the build Mac moved to Xcode 27, SwiftPM's new default build system wrote its products to `.build/out/Products/Release`, while the release script kept copying from `.build/<arch>-apple-macosx/release`, where the v1.0.35 build still sat. Everything those three releases list arrives with this one. The release script now pins SwiftPM's native build system (the new one also writes both architectures to the same folder, so the second overwrote the first, and records the 14.0 deployment target as the SDK, which runs AppKit in its old-SDK compatibility mode), asks SwiftPM where the products are (#379, thanks @Naitellos), deletes the previous ones before building and refuses a binary with the wrong architecture or SDK
- **Codex app-servers started by ChatGPT's bundled tools keep their CLI identity.** A `codex app-server` started by one of ChatGPT's bundled tool hosts (such as `Contents/Resources/cua_node/bin/node_repl`) shares ChatGPT's bundle id, so it was taken for Desktop's shared app-server and its threads were keyed as Desktop threads. Only an app-server whose parent is the app's own executable in `Contents/MacOS` counts as Desktop now (#372, thanks @burgerseater)
- **The island stays responsive with many Claude sessions open.** With Agent Sub-Sessions set to Merge into main or Hide, every hook event and discovery scan walked all of `~/.cursor/projects` on the main thread once per Claude card, looking for a Cursor Task transcript with that card's id. With a large Cursor history that took most of the main thread (80% of samples with 18 cards), and hovering or expanding the island stuttered. The lookup now reads an index built in the background, each card is looked up at most five times in its first two minutes, and remote cards and Show separately never walk at all. Session discovery also lists each Claude project folder once per scan instead of reading every transcript's date once per Claude process (#374, thanks @x4vierli)
- **Clicking a Codex or Claude Code card in tmux lands on its own pane.** Several Codex sessions started from one shared background process all inherited the pane that process started in, so clicking any of them switched to the same pane. CodeIsland now finds the pane each session really runs in from the process tree, matches a session that shares a process by its pane's title and folder, and when the hook's pane is known to be another session's and nothing else matches, brings the terminal forward without switching panes instead of guessing. When a pane can't be checked at all (several clients, a detached session, tmux not answering) the hook's pane is used as before. A Codex CLI session no longer opens Codex.app just because the desktop app is running, Claude Code sessions missing terminal info pick up their Ghostty/tmux details from their process, and Settings… (⌘,) or reopening the app shows the real settings window instead of a blank one (#373, thanks @cynicalight)
- **Only the session you started rings when pi or Oh My Pi subagents finish.** pi-subagents runs each background child as a pi session of its own that loads the same CodeIsland extension, and Oh My Pi loads it into every task subagent, so each child got a card and rang the completion sound: one parent with two children chimed three times. The extensions (pi v5, Oh My Pi v9) now tell CodeIsland which session a child works for (`_parent_session_id`, which any agent can send), and Agent Sub-Sessions applies to them: Show separately keeps each child on its own card that never chimes, pops a completion card or sends a push; Merge into main folds it into the parent's card as a subagent; Hide hides it. A child's approvals and questions still alert you and are never answered automatically. A subagent compacting its context no longer shows its parent card as Compacting. Restart pi or Oh My Pi (or `/reload`) after updating (#378, thanks @uniStark)
- **Cursor sessions show as Cursor, not Claude.** Cursor also runs the Claude Code hooks in `~/.claude/settings.json` ("Include third-party Plugins, Skills, and other configs", on by default), with its own payload. CodeIsland's Claude hook carries no `--source`, and Cursor's processes are never used to guess a source, so those events, most of a Cursor agent's tool activity, landed on cards labelled Claude. A payload carrying `cursor_version` now counts as Cursor's own (Cursor CLI under cursor-agent), locally and over Remote-SSH; Claude Code itself running inside Cursor stays Claude. A prompt or finished turn that reaches both of CodeIsland's hooks rings once instead of twice, cards already saved as Claude switch on their next event, Cursor Task cards still fold under their chat, and a hook Cursor runs never waits on the island or answers in a format Cursor can't use (#377, thanks @4pure)
- **Remote hosts reconnect after the Mac wakes.** An SSH host only retried after its tunnel dropped, 10 times with growing gaps, then gave up for good, and nothing listened for wake or the network. With the lid closed every attempt failed at once and each dark wake fired the next overdue one, so a long sleep used them all up and the host stayed down until you clicked Connect. Waking up (including the displays coming on after Power Nap) or the network coming back now reconnects every host you still want connected, with a fresh backoff and a short wait for Wi-Fi; offline, a failure waits for the network instead of using up an attempt; after the fast retries it keeps trying every 15 minutes. A host you disconnected stays disconnected, one you connected by hand is restored too, and a failed host that is still retrying shows a Disconnect button. A host that failed slowly no longer retries every few seconds forever, and Disconnect while a connection is being prepared no longer leaves an ssh tunnel running (#375, thanks @KingsleyCl)

### 中文
- **发布包重新装着它列出的代码。** v1.0.36、v1.0.37、v1.0.38 实际装的是 v1.0.35 的主程序和 hook 桥接程序，只换了版本号。构建机升级到 Xcode 27 后，SwiftPM 新的默认构建系统把产物写到 `.build/out/Products/Release`，发版脚本却仍从 `.build/<架构>-apple-macosx/release` 复制，那里一直放着 v1.0.35 的构建结果。这三个版本列出的改动都随本版本一起送达。发版脚本现在固定使用 SwiftPM 的 native 构建系统（新构建系统还会把两个架构写进同一个目录，后编译的覆盖先编译的，并把 14.0 的部署目标记成 SDK 版本，让 AppKit 以旧 SDK 兼容模式运行），向 SwiftPM 询问产物位置（#379，感谢 @Naitellos），构建前删除旧产物，架构或 SDK 不对的二进制拒绝打包
- **ChatGPT 内置工具启动的 Codex app-server 保持命令行身份。** ChatGPT 内置工具（例如 `Contents/Resources/cua_node/bin/node_repl`）启动的 `codex app-server` 和 ChatGPT 共用同一个 bundle id，之前被当成桌面版共享的 app-server，它的对话被算作桌面版对话。现在只有父进程是 App 自己 `Contents/MacOS` 里的可执行文件时，才算桌面版（#372，感谢 @burgerseater）
- **开着很多 Claude 会话时，刘海不再卡顿。** 「Agent 子会话」设为合并到主会话或隐藏时，每个 hook 事件和每次会话发现扫描，都会为每张 Claude 卡在主线程上遍历一遍 `~/.cursor/projects`，查找对应 id 的 Cursor Task 记录。Cursor 历史多时，主线程大部分时间耗在这里（18 张卡时 80% 的采样），悬停和展开刘海明显卡顿。现在改为查后台建好的索引，每张卡只在头两分钟里最多查五次，远程卡片和「独立显示」模式完全不遍历。会话发现也改为每轮扫描每个 Claude 项目目录只列一次，不再为每个 Claude 进程逐个读取 transcript 的修改时间（#374，感谢 @x4vierli）
- **在 tmux 里点 Codex 或 Claude Code 的卡片，会跳到它自己的 pane。** 从同一个后台进程启动的多个 Codex 会话，都继承了这个进程最初所在的 pane，点哪张卡都切到同一个 pane。现在按进程树找到每个会话实际所在的 pane；共享进程的会话按 pane 的标题和目录匹配；如果确定 hook 给的 pane 属于别的会话、又找不到唯一匹配，就只把终端提到前台，不再猜。完全无法验证时（多个 client、session 已 detach、tmux 没有响应）照旧使用 hook 的 pane。Codex 桌面版开着时，点命令行会话不会再打开 Codex.app；缺少终端信息的 Claude Code 会话会从进程里补全 Ghostty/tmux 信息；按 ⌘, 或「设置...」、以及重新打开 app，都会显示真正的设置窗口，不再出现空白窗口（#373，感谢 @cynicalight）
- **pi 和 Oh My Pi 的子代理完成时，只有你自己启动的会话会响。** pi-subagents 把每个后台子代理作为独立的 pi 会话运行，加载的是同一个 CodeIsland 扩展；Oh My Pi 也会把扩展加载进每个任务子代理。于是每个子代理都有自己的卡片，各响一次完成提示音：一个父会话带两个子代理会响三次。现在扩展（pi v5、Oh My Pi v9）会告诉 CodeIsland 子代理属于哪个会话（`_parent_session_id`，其他 agent 也可以发送），「Agent 子会话」设置也对它们生效：「独立显示」时子代理保留自己的卡片，但不响铃、不弹完成卡片、不推送；「合并到主会话」时并入父卡片，作为子任务显示；「隐藏」时不显示。子代理的审批和提问仍会提醒，也不会被自动批准。子代理压缩上下文时，父卡片也不再显示「Compacting」。更新后需重启 pi 或 Oh My Pi（或执行 `/reload`）（#378，感谢 @uniStark）
- **Cursor 的会话显示为 Cursor，不再是 Claude。** Cursor 也会运行 `~/.claude/settings.json` 里的 Claude Code hooks（「Include third-party Plugins, Skills, and other configs」，默认开启），传的是 Cursor 自己的 payload。CodeIsland 的 Claude hook 不带 `--source`，Cursor 的进程又不参与来源推断，于是这些事件（Cursor agent 的大部分工具调用）都落到了标成 Claude 的卡片上。现在带 `cursor_version` 的 payload 算作 Cursor 自己的事件（在 cursor-agent 下算 Cursor CLI），本机和 Remote-SSH 都一样；在 Cursor 里运行的 Claude Code 本身仍是 Claude。同一个提示或回合结束同时触发 CodeIsland 的两个 hook 时只响一次，不再响两次；已存成 Claude 的卡片在下一个事件到达时自动改过来；Cursor 的子任务卡片仍会折叠到所属对话下；Cursor 运行的 hook 不会等待灵动岛审批，也不会输出 Cursor 无法识别的答复（#377，感谢 @4pure）
- **Mac 唤醒后，远程主机会自动重连。** 以前 SSH 主机只在隧道断开后按递增间隔重试 10 次，之后就永久放弃，也不监听唤醒和网络变化。合盖时每次重试都会立刻失败，每次 DarkWake 又会触发下一次到期的重试，睡得久了 10 次用完，主机就一直断着，直到手动点「连接」。现在系统唤醒（包括 Power Nap 之后屏幕点亮）或网络恢复时，会对仍需保持连接的主机重置退避并重连，并稍等 Wi‑Fi 就绪；离线时失败会等网络恢复，不消耗重试次数；快速重试用完后每 15 分钟再试一次。手动断开的主机保持断开，手动连上的主机唤醒后也会恢复，仍在重试的失败主机会多出「断开」按钮。连接很慢才失败的主机不再每隔几秒无限重试，在连接准备阶段点「断开」也不会再留下运行中的 ssh 隧道（#375，感谢 @KingsleyCl）

## [v1.0.38] - 2026-10-11

### English
- **Codex Desktop threads show up again on current ChatGPT builds.** Newer ChatGPT releases moved Codex's binary from `ChatGPT.app/Contents/Resources/codex` to `Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex`, and CodeIsland only knew the old place. Its process scan never found Desktop's app-server, so Desktop threads were never read from Codex's state database, and the live app-server connection could not start (it retried every 10 seconds while ChatGPT ran). Both now find the new binary. Because the same file also runs Codex CLI, discovery tells the two apart by what the process runs and who started it: the `app-server` ChatGPT starts is Desktop; ChatGPT's cloud `exec-server`, one-shot commands like `login`, and CodeIsland's own app-server connection are skipped; a terminal session or the app-server Claude Code's Codex plugin starts is a CLI session

### 中文
- **新版 ChatGPT 下，Codex 桌面版对话重新显示在刘海上。** 新版 ChatGPT 把 Codex 程序从 `ChatGPT.app/Contents/Resources/codex` 挪到了 `Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex`，CodeIsland 只认旧位置：进程扫描找不到桌面版的 app-server，于是从不读 Codex 状态库里的桌面版对话；和 app-server 的实时连接也起不来（ChatGPT 运行期间每 10 秒重试一次）。现在两处都能找到新位置的程序。由于终端里的 Codex 用的也是这个程序，发现流程按进程在跑什么、由谁启动来区分：ChatGPT 启动的 `app-server` 是桌面版；ChatGPT 的云端 `exec-server`、`login` 这类一次性命令，以及 CodeIsland 自己的 app-server 连接都会跳过；终端会话和 Claude Code 的 Codex 插件起的 app-server 按命令行会话处理

## [v1.0.37] - 2026-10-11

### English
- **One card per Codex conversation with ChatGPT Desktop open.** Two cases showed the same Codex conversation twice. A Codex task started from Claude Code's Codex plugin (`/codex:rescue`) runs its own `codex app-server`, whose transcript carries the same `source` as a Desktop thread; it was taken for one and got a second, Desktop-badged card. Transcripts now count as Desktop only when their `originator` is Desktop's, so the plugin's tasks (and the threads they spawn) stay on the card their hooks build (#368, #369). Separately, newer ChatGPT builds start Codex's app-server from `ChatGPT.app/Contents/Resources/codex-cli/` without a bundle id in its environment, so Desktop threads' hooks were keyed as CLI sessions next to the Desktop card. The bridge now recognises a Codex process running `app-server` directly under ChatGPT and marks its hooks as Desktop; terminal Codex and the plugin's app-server, which use the same binary, are unaffected. With Plugin Sub-Sessions merged, a Desktop thread's own hooks are no longer folded into another thread as its sub-session (#370, #371). Thanks @Junyu06

### 中文
- **开着 ChatGPT 桌面版时，一个 Codex 对话只显示一张卡。** 有两种情况会让同一个 Codex 对话出现两张卡。一是在 Claude Code 里用 Codex 插件（`/codex:rescue`）起的任务：插件自己起一个 `codex app-server`，对话记录里的 `source` 和桌面版一样，于是被当成桌面版对话，多出一张带桌面版标记的卡。现在只有 `originator` 是桌面版的对话记录才算桌面版，插件的任务（以及它派生的子任务）留在 hook 建的那张卡上（#368、#369）。二是新版 ChatGPT 从 `ChatGPT.app/Contents/Resources/codex-cli/` 启动 Codex 的 app-server，环境变量里没有 bundle id，桌面版对话的 hook 被当成命令行会话，和桌面版那张卡并排出现。现在桥接程序发现 Codex 进程在跑 `app-server` 且父进程就是 ChatGPT 时，把它的 hook 标为桌面版；终端里的 Codex 和插件起的 app-server 用的是同一个程序，不受影响。「插件子会话」设为合并时，桌面版对话自己的 hook 也不会再被当成别的对话的子会话吞掉（#370、#371）。感谢 @Junyu06

## [v1.0.36] - 2026-10-10

### English
- **Question cards can be dismissed.** A question card used to stay up until it was answered: moving away or clicking elsewhere never folds a card, and Skip is an answer (for AskUserQuestion it denies the tool call). A new Hide button closes the card without answering, like the one on approval cards: the agent keeps waiting, so you can answer in the terminal, and the collapsed bar's question badge reopens the card. A closed question doesn't come back on its own, isn't followed up by reminders, and isn't acted on by the skip shortcut; a new question, even from the same session, opens as usual
- **Click-to-jump reaches the exact Claude Desktop session.** A Claude Code session run from Claude Desktop's Code tab only raised Claude Desktop, which stayed on whichever session it last showed. The bridge now forwards the id Claude Desktop gives each Code-tab session (`CLAUDE_CODE_HOST_SESSION_ID`), and a click opens `claude://code/continue?session=<id>` — the link Claude Desktop's own Dock menu uses — so the card lands on its session. Sessions without the id (not started from Claude Desktop, or not yet seen by an updated bridge) raise the app as before
- **MiniMax Code CLI on the island.** `mcode` sessions show up as their own cards — live status, running tool, prompts and replies. mcode loads shell hooks only through a plugin, so CodeIsland writes a local plugin pack at `~/.minimax/plugins/codeisland/` (honours `$MINIMAX_DATA_DIR`) when MiniMax Code is installed; the next mcode session picks it up. Approvals can be answered from the island for 10 seconds — the longest mcode lets a plugin hook wait — after which mcode's own prompt takes over. Settings → Hooks → MiniMax Code CLI
- **Claude plan limits on the collapsed island.** With "Show Claude plan limits" on, a chip (window, ring, percent) takes the left wing's tool slot while no tool is running, and its tooltip lists every window. "Collapsed island shows" picks Auto, 5-hour, weekly, weekly (model-specific: the window the server keeps for one model) or nothing. Auto shows a weekly window: one ahead of pace or past 80% first, else one late in the week with plenty left (green ring: budget worth spending before it resets), else the tighter one; the 5-hour window takes over only while it can really block you (past 50% and more than 10 points ahead of pace). The chip's percent carries a small pace mark: points ahead of (amber) or behind (green) spending the window evenly; the panel footer gives the same in its tooltip. The tooltip adds the lead as window time and when the budget runs out at this rate, or where it lands at reset; the mark is hidden for the first 10% of a window and after it resets, and on menu-bar-height bars (external displays) it stays in the tooltip. On notched screens the bar grows to the left by just what the chip needs, so the chip never reaches under the notch and the right wing stays put. While the chip is on, limits also refresh with the island collapsed: once at launch, on Stop as before, and every 10 minutes to catch resets. With the setting off, the collapsed bar is unchanged
- **Xiaomi MiMo and MiMo Code on the island.** The Xiaomi MiMo desktop app (mainland and overseas editions) runs MiMo Code as its engine, and both load plugins from `~/.config/mimocode/plugins/`, so CodeIsland installs one plugin there (no MiMo config file is edited) and covers both: live status, running tool, session titles, completion alerts, and approvals and questions answered from the island or in MiMo, whichever comes first. Clicking a desktop session brings Xiaomi MiMo to the front; a `mimo` CLI session jumps back to its terminal. Restart MiMo once after updating so it loads the plugin. Settings → Hooks → MiMo Code / Xiaomi MiMo
- **Hermes cards show the prompt, the reply and the session title.** Hermes fires `on_session_end` after every turn, not when a session ends, and CodeIsland read it as the latter: each reply deleted the card, and the next turn started a blank one showing only a status and a session id. The end of a turn now settles the card like any other agent's (completion card and sound; a stopped turn shows as interrupted), a new `pre_llm_call` hook puts the prompt on the card as soon as it's sent, and a new `on_session_finalize` hook removes the card when the session really ends (`/new`, quitting `hermes`, closing a desktop conversation, the gateway shutting down). Gateway chats (Telegram, Discord, Slack, WhatsApp, email and the rest, and the API server) update their card without a completion card or sound, and an idle one goes after 10 minutes; the CLI, the TUI, the desktop app and ACP editors behave like any other agent. The title Hermes generates, which no hook carries — and, while a hook isn't approved yet, the latest prompt and reply — come from Hermes's own session store (`$HERMES_HOME/state.db`, opened read-only off the main thread; for SSH hosts the remote hook reads the store there). The bridge also stops forwarding the full conversation Hermes attaches to every turn hook. Hermes asks once before running each new hook: answer `y` the next time you start `hermes` in a terminal. The gateway and the desktop app can't ask and skip a hook nobody approved, so approve them in a terminal once or set `hooks_auto_accept: true` in `config.yaml` (#364, thanks @geminiwhale)
- **A session list that leads with what needs you.** Every card says its status in a word — NEEDS YOU, WORKING, THINKING, DONE, STOPPED, or ERROR when a turn failed — with a matching stripe down its edge; the project name's colour no longer carries it alone. Sessions waiting on you come first, then the working ones, then the rest by latest activity. The order holds while the pointer is on the list, so nothing moves under your cursor (with "Group by status", which now lists Waiting before Running, a card also keeps its section until the pointer leaves). Your prompt (›), the agent's reply (●) and the running tool (a ▸ chip) each get their own marker, where "$" used to mark both. The inline approval buttons follow the redesigned approval card: Allow once is the one filled button, Deny is outlined, and "Always allow <tool>" is a link. New: Settings → Appearance → Session list density → Compact shows one line per session and opens only the sessions that need you, so eight fit on a 14" MacBook without scrolling
- **Approval and question cards with one clear answer.** The approval card says what is being asked — "Bash wants to run a command", "Edit wants to change Dashboard.tsx", "github wants to call create_pull_request" — under the agent, project and branch asking, with its place in the queue ("1 of 3"). Allow once is the only filled button, in the trailing slot; Deny is outlined; Hide (was Dismiss) is plain text; Always is now a link that states its scope: "Always allow Bash this session", or for Codex where the rule is saved (`~/.codex/rules`, or `~/.codex/config.toml` for an MCP tool). The question card follows the same order: Confirm / Submit filled (dimmed until there is something to send), Skip outlined, Hide as text. A button shows its keyboard shortcut only once you have turned that shortcut on. Card text follows Settings → Appearance → Content Font Size, and a command taller than the window scrolls instead of being cut off
- **A clearer panel header and usage footer.** The grouping tabs are spelled out — ALL · STATUS · AGENT — in brighter pixel type with taller click targets (beside a notch that leaves too little room they fall back to ALL · STA · AGT). Quit asks once: the first click turns the power button into a red "QUIT?" pill, and only a second click within 3 seconds quits; waiting, moving the pointer away or the panel closing puts the button back, VoiceOver announces the question, and Reduce Motion swaps the two without sliding. With plan limits on, the footer is one line that leads with what can stop you — each window's bar, percent (warning colours near the cap) and reset countdown — with the token sparkline at its end; the token totals and the pace numbers moved into its tooltip. Without plan limits the token line uses words instead of arrows ("last 5h: 422K in · 96K out   Today: 922K in · 233K out"), and its tooltip breaks "in" down into new input, cache writes and cache reads
- **Cards that fit, and say who's asking.** An approval card now names the agent and project it belongs to, like the question card. A tall session list, a long question or a long option list scrolls inside the window instead of running off its bottom edge, so the last session, the footer and the Hide / Skip buttons stay reachable; the whole question is shown instead of three lines
- **Accessibility:** dim panel text meets WCAG AA contrast; Reduce Motion holds the mascots still and stops the shimmer and pulsing badges; the panel's icon buttons and pixel tabs have VoiceOver labels and tooltips, and Hide / Skip / Always explain themselves (Always says whether the rule lasts for the session or is saved, as Codex does)
- **Fixes:** installing Codex hooks no longer appends a duplicate `[features]` table that stopped Codex from starting, and configs already broken that way are repaired (#354); Codex's Interrupt and SessionEnd hooks stay within Codex's 3 s cap, locally and on remote hosts; Codex Auto Review chosen per turn in the Codex app is respected, and auto-review (guardian) and `/review` threads follow Plugin Sub-Sessions (#348); a completion card can no longer send the main thread into an endless layout loop that froze the app and the hooks waiting on it (#357); on notched screens the collapsed bar's question badge and finished dot no longer slide under the notch; AiWork sessions the watcher drops (the agent is gone, or monitoring for that surface was turned off) no longer leave an empty completion card behind; Claude Code (Homebrew or the native installer) is no longer mistaken for the app whose terminal it runs in, so with Plugin Sub-Sessions on "Hide" its approvals, and those of OpenCode / MiMo Code, are no longer approved automatically; Claude Code installed with Homebrew on Apple Silicon gets the PostToolUseFailure and StopFailure hooks again (its version was never detected); OpenCode session titles reach the island; Hermes hooks installed on SSH hosts actually run — Hermes executes hook commands without a shell, so the `VAR=value python3 ~/…` form was taken for a program name; they are now `env … python3 <absolute path>` and replace the old entries on the next connect; the standalone Qoder App, which shares the `~/.qoder` hooks with the Qoder IDE, is recognised: its sessions carry a Qoder badge (the IDE's now reads Qoder IDE) and a click brings the app forward (#366, #367); on a Mac without DeepSeek Harness or Cline, CodeIsland no longer creates a `~/.dsh` file (which made DeepSeek Harness look installed, and is removed at launch) or a `~/Documents/Cline/Hooks` folder, and Cline's hook scripts are no longer rewritten every few minutes

### 中文
- **提问卡片可以关闭了。** 以前提问卡片不回答就一直停在那里：鼠标移开或点别处都不会收起卡片，而「跳过」本身就是一种回答（对 AskUserQuestion 来说是拒绝这次工具调用）。现在多了和审批卡片一样的「收起」按钮：只关掉卡片、不作答，Agent 继续等待，你可以回终端回答，也可以点收起栏上的提问角标重新打开。关掉的提问不会自己弹回来，不再跟进提醒，跳过快捷键也不会动它；新的提问（哪怕来自同一个会话）照常弹出
- **点击跳转能定位到 Claude 桌面 App 里的具体会话。** 在 Claude 桌面 App 的 Code 标签里跑的 Claude Code 会话，以前点击只会唤醒 App，停在它上次显示的会话上。现在桥接程序会转发 App 给每个会话的 id（`CLAUDE_CODE_HOST_SESSION_ID`），点击时打开 `claude://code/continue?session=<id>`（App 自己 Dock 菜单用的就是这个链接），直接进入对应会话。拿不到 id 的会话（不是从 App 启动的，或者更新后还没触发过 hook）照旧只唤醒 App
- **MiniMax Code CLI 上岛。** `mcode` 会话以独立卡片显示——实时状态、正在运行的工具、prompt 与回复。mcode 只能通过插件加载 shell hook，因此检测到 MiniMax Code 时，CodeIsland 会在 `~/.minimax/plugins/codeisland/` 写入一个本地插件包（支持 `$MINIMAX_DATA_DIR`），下一次 mcode 会话启动即生效。权限审批可以在刘海上处理 10 秒——这是 mcode 允许插件 hook 等待的上限——超时后交回 mcode 自己的确认界面。设置 → Hooks → MiniMax Code CLI
- **收起态也能看 Claude 套餐额度。** 开启「显示 Claude 套餐额度」后，没有工具在运行时，左翼的工具位显示一个 chip（窗口、圆环、百分比），悬停可看全部窗口。「收起时显示」可选自动、5 小时、周、周（特定模型：服务端为某个模型单独设的周额度）或不显示。「自动」显示周额度：进度超前或超过 80% 的优先；否则本周已过半、还剩很多的那条（圆环标绿：值得在重置前用掉的额度）；再否则更紧的那条。只有 5 小时窗口真会卡住你时（用量过半且比匀速超前 10 个百分点以上）才让给它。chip 的百分比下方挂一个小的速度标记：比匀速消耗多用（橙）或少用（绿）的百分点，展开面板底栏在悬停提示里给出同样的信息；悬停提示再给出超前 / 落后折合多少窗口时间，以及照此速度多久用完、或重置时大约用到多少。窗口前 10% 的时间和窗口重置之后不显示标记；菜单栏高度的药丸（外接显示器）放不下，只在悬停提示里显示。刘海屏上药丸只向左加宽 chip 放不下的那一截，chip 不会钻到刘海底下，右翼位置也不变。chip 开启时，收起状态下也会刷新：启动时取一次，照旧由 Stop hook 驱动，另有 10 分钟一次的刷新以赶上窗口重置。设置关闭时收起栏完全不变
- **Xiaomi MiMo 与 MiMo Code 上岛。** Xiaomi MiMo 桌面端（国内版与海外版）的内核就是 MiMo Code，两者都从 `~/.config/mimocode/plugins/` 加载插件，所以 CodeIsland 在这里装一个插件（不改 MiMo 的配置文件）就同时支持两者：实时状态、正在运行的工具、会话标题、完成提醒；审批和提问可以在刘海上处理，也可以照常在 MiMo 里处理，以先操作的为准。点击桌面端会话会把 Xiaomi MiMo 切到前台，`mimo` 命令行会话照常跳回终端。更新后请重启一次 MiMo 以加载插件。设置 → Hooks → MiMo Code / Xiaomi MiMo
- **Hermes 卡片显示 prompt、回复和会话标题。** Hermes 的 `on_session_end` 其实在每一轮结束时都会触发，并不是会话结束，CodeIsland 却把它当成了会话结束：每次回复完卡片就被删掉，下一轮再新建一张只有状态和会话 ID 的空卡片。现在一轮结束时卡片像其他 Agent 一样回到空闲（弹出完成卡片、播放提示音；被中途停止的一轮标为已中断），新增的 `pre_llm_call` hook 让 prompt 一发出就显示在卡片上，新增的 `on_session_finalize` hook 在会话真正结束时移除卡片（`/new`、退出 `hermes`、关闭桌面端对话、gateway 停止）。Gateway 聊天（Telegram、Discord、Slack、WhatsApp、邮件等，以及 API Server）只更新卡片，不弹完成卡片、不响提示音，空闲 10 分钟后移除；命令行、TUI、桌面 App 和 ACP 编辑器与其他 Agent 一致。没有任何 hook 携带的会话标题（由 Hermes 自动生成），以及相应 hook 尚未获准时的最新 prompt 和回复，改从 Hermes 自己的会话库读取（`$HERMES_HOME/state.db`，只读、在主线程之外；SSH 远程主机上由远程 hook 在那边读取）。桥接程序也不再转发 Hermes 附在每个轮次 hook 上的完整对话。Hermes 在首次运行每个新 hook 前会询问一次：下次在终端启动 `hermes` 时回答 `y` 即可。Gateway 和桌面 App 无法询问，会跳过未批准的 hook，所以请在终端里批准一次，或在 `config.yaml` 里设置 `hooks_auto_accept: true`（#364，感谢 @geminiwhale）
- **会话列表先给你看要处理的。** 每张卡片用文字标出状态——待处理、运行中、思考中、已完成、已中断，这一轮失败时显示「出错」——左侧配同色竖条，状态不再只靠项目名的颜色。等你处理的会话排在最前，然后是运行中的，其余按最近活动排序。鼠标停在列表上时顺序保持不变，卡片不会在指针下挪动（「按状态分组」现在把等待中排在运行中之前，指针离开前卡片也留在原来的分组里）。你的 prompt（›）、Agent 的回复（●）和正在运行的工具（▸ 标签）各有各的符号，不再都用「$」。内联审批按钮与改版后的审批卡片一致：「允许一次」是唯一的实心按钮，「拒绝」是描边按钮，「始终允许 <工具>」是链接。新增：设置 → 外观 → 会话列表密度 → 紧凑，每个会话只占一行，只展开需要你处理的会话，14 寸 MacBook 不滚动就能放下 8 个
- **审批与提问卡片：该按哪个一目了然。** 审批卡片在发起请求的 Agent、项目和分支下方直接写明要做什么——「Bash 请求运行命令」「Edit 请求修改 Dashboard.tsx」「github 请求调用 create_pull_request」，并标出排队位置（「第 1/3 个」）。「允许一次」是唯一的实心按钮，位于最右侧；「拒绝」为描边按钮；「收起」改为纯文字；「始终允许」改为写明范围的链接：「本会话始终允许 Bash」，Codex 则写明规则保存在哪里（`~/.codex/rules`，MCP 工具为 `~/.codex/config.toml`）。提问卡片按同样的层级排列：「确认 / 提交」为实心按钮（没有可提交的内容时置灰），「跳过」为描边按钮，「收起」为文字。只有在设置里开启了对应的快捷键，按钮上才会显示它。卡片文字跟随「设置 → 外观 → 内容字体大小」；比窗口还长的命令可以滚动查看，不再被截断
- **更清楚的面板标题栏与用量底栏。** 分组标签写全为 ALL · STATUS · AGENT，像素字更亮、点击区域更高（刘海旁空间不够时退回 ALL · STA · AGT）。退出要确认一次：第一次点击会把电源按钮变成红色的「退出？」，3 秒内再点一次才会退出；超时、鼠标移开或面板收起都会恢复原样，VoiceOver 会读出提示，开启「减弱动态效果」时直接切换、不做滑动。开启套餐额度后，底栏合并成一行，先列出会卡住你的额度——每个窗口的进度条、百分比（接近上限时变色）和重置倒计时——走势图放在行尾；token 总量和进度偏差移入悬停提示。未开启套餐额度时，token 行用文字代替箭头（「近 5 小时：输入 422K · 输出 96K　今日：输入 922K · 输出 233K」），悬停提示把「输入」拆成新输入、缓存写入与缓存读取
- **卡片放得下，也看得出是谁在问。** 审批卡片和提问卡片一样，显示所属的 Agent 与项目。会话列表、长问题、长选项列表过高时在窗口内滚动，不再超出窗口底边，最后一个会话、底栏以及「收起 / 跳过」按钮始终够得着；问题完整显示，不再截成三行
- **无障碍：** 面板上的浅色文字达到 WCAG AA 对比度；开启「减弱动态效果」后吉祥物静止，闪光与脉动角标停止；面板的图标按钮和像素标签有 VoiceOver 标签与提示，「收起 / 跳过 / 始终允许」会说明各自的作用（「始终允许」会说明规则是本次会话有效还是像 Codex 那样永久保存）；「Dismiss」的中文从「忽略」改为「收起」
- **修复：** 安装 Codex hook 不再在配置末尾追加重复的 `[features]` 表导致 Codex 无法启动，已经被这样写坏的配置也会自动修复（#354）；Codex 的 Interrupt 与 SessionEnd hook 超时不再超过 Codex 的 3 秒上限（本机与远程）；Codex App 里按轮选择的「自动审查」会被尊重，自动审查（guardian）与 `/review` 线程遵循「插件子会话」设置（#348）；完成卡片不会再让主线程陷入无限布局循环、卡死 App 和等待中的 hook（#357）；刘海屏上收起栏的提问角标和完成小圆点不再被刘海挡住；AiWork 会话被监视器移除后（Agent 已结束，或关闭了该界面的监控），不再留下一张空的完成卡片；Claude Code（Homebrew 或官方安装器安装）不再被误认成它所在终端的那个 App，因此「插件子会话」设为「隐藏」时，它以及 OpenCode / MiMo Code 的审批不再被自动放行；Apple Silicon 上用 Homebrew 安装的 Claude Code 重新装上 PostToolUseFailure 与 StopFailure hook（之前检测不到它的版本）；OpenCode 的会话标题能显示到刘海上了；SSH 远程主机上安装的 Hermes hook 终于能运行——Hermes 不经 shell 直接执行 hook 命令，`VAR=value python3 ~/…` 被当成了程序名，现在改为 `env … python3 <绝对路径>`，下次连接时替换旧条目；独立的 Qoder App（与 Qoder IDE 共用 `~/.qoder` 的 hook）能被识别了：会话显示 Qoder 标签（IDE 的标签改为 Qoder IDE），点击会把 Qoder App 切到前台（#366、#367）；没有安装 DeepSeek Harness 或 Cline 的 Mac 上，CodeIsland 不再创建 `~/.dsh` 文件（它会让 DeepSeek Harness 显示为已安装，启动时会被清理掉）或 `~/Documents/Cline/Hooks` 文件夹，Cline 的 hook 脚本也不再每隔几分钟被重写一遍

## [v1.0.35] - 2026-09-24

### English
- **Task progress on session cards.** The agent's own checklist — Claude Code's TaskCreate / TaskUpdate and TodoWrite, Codex's plan — shows as a segmented bar with "2/5" and the step it's on; click for the full list. It fades once everything is done, and a plan the agent abandoned no longer lingers on an idle card. Settings → Appearance → Show task progress (on)
- **Session recap.** When Claude Code writes its "while you were away" summary, the idle card shows it under the last reply (↻). A new prompt retires it. Settings → Appearance → Show session recap (on)
- **Model and reasoning effort** on each card ("Opus 5.5 1M · xhigh", "gpt-5.6-sol · max"), read from the transcript; subagents show their own model. Off by default — Settings → Appearance
- **Replies render as Markdown.** The completion card shows the finished reply in full — headings, lists, task checkboxes, tables, code blocks with a copy button — in a scrollable area sized to the window. One-line previews in the session list are now clean text instead of raw `**`, `#` and table pipes, and so are the previews sent to the iPhone / Watch / ESP32 Buddy
- **Pushes to your phone or team chat.** Settings → Behavior → Push notifications sends approvals, questions (with numbered options), finished turns, turn errors and follow-up reminders to Bark, ntfy, DingTalk, Lark / Feishu, WeCom, Slack or Telegram — several at once, each with its own event choices and a Send test button that shows the service's real reply. By default a push only goes out while you're away (locked, screen saver, displays asleep, or 5 minutes without input), and a request that arrived while you were at the Mac is pushed when you leave. Team-chat channels send titles only unless you turn on details; commands and replies go through credential redaction. Off by default
- **Follow-up reminders.** Settings → Behavior → Follow-up reminders (off / 1 / 2 / 3 / 5 min): an approval or question still waiting rings again (up to 3 times), a finished turn you haven't looked at rings once. Reminders stop when you answer or jump to the session and wait a round while its terminal is in front or your pointer is on the card; one that came due while the screen was locked plays right after you unlock, and one held back while you're away from the Mac still reaches your phone. Also covers waits the island can only show — Claude Desktop Cowork permission prompts, Cursor's in-IDE questions, AiWork — and those reach your phone too
- **Claude Desktop Cowork on the island.** Cowork runs in a sandbox where hooks never fire, so CodeIsland reads the session files Claude Desktop keeps on your Mac (read-only): title, live status, running tool, latest reply, completion sound, and a waiting state for permission prompts. Click to open the conversation in Claude Desktop. Stopping a turn is treated as an interrupt, not a failure. Settings → Hooks → Claude Desktop
- **Several accounts.** Register extra Claude Code, Codex and Grok config directories (e.g. a second `CLAUDE_CONFIG_DIR`) in Settings → Hooks. Each gets its own hooks and status line; sessions, transcripts and usage cover all of them, and each running process is matched to the directory in its own environment. A directory that turns out to be the main one (or shares its settings file through a symlink) is never written twice or unhooked by mistake
- **Error sound only when a turn dies.** A single failed tool call (a command exiting non-zero, an edit that didn't match) no longer plays the "task error" jingle; Claude Code's `StopFailure` (API error, rate limit) does, once per burst
- **Quieter when you're not there.** Event sounds mute while the screen is locked or the screen saver runs (Settings → Sound, on). The boot jingle no longer plays when CodeIsland starts at login
- **Questions get their own auto-expand switch.** Turn off "Auto-expand on question" to keep the island collapsed: the sound plays, a badge appears, and one click opens the card. Keyboard shortcuts now act only on the card you can see — with a card hidden, approve / deny opens it instead of acting blind
- **Polish:** hover-to-expand delay (0.1–1.0 s); content font up to 16 pt; the volume slider goes much quieter at the low end; "Show project name" switch for screen sharing; About links this version's release notes and explains when the app can't update itself (running from the disk image or a translocated copy)
- **Reliability:** AppleScript for terminal jumps and Smart Suppress checks now runs out of process instead of on background threads inside the app; hook config files that are symlinks stay symlinks when CodeIsland edits them

### 中文
- **会话卡片显示任务进度。** Agent 自己的任务清单（Claude Code 的 TaskCreate / TaskUpdate 与 TodoWrite、Codex 的计划）显示为分段进度条、「2/5」和当前步骤，点击展开完整清单。全部完成后自动淡出；Agent 半途放弃的计划不会一直留在空闲卡片上。设置 → 外观 → 显示任务进度（默认开）
- **会话回顾。** Claude Code 写下「离开期间」总结时，空闲卡片会在最后一条回复下方显示它（↻），有新的提问后自动失效。设置 → 外观 → 显示会话回顾（默认开）
- **模型与推理强度标签**（「Opus 5.5 1M · xhigh」「gpt-5.6-sol · max」），从 transcript 读取；子 Agent 显示它自己的模型。默认关闭，设置 → 外观
- **回复按 Markdown 渲染。** 完成卡片完整显示本轮回复：标题、列表、任务复选框、表格、带复制按钮的代码块，放在按窗口高度自适应的滚动区域里。会话列表里的单行预览改为干净的纯文本，不再出现 `**`、`#` 和表格竖线；发给 iPhone / Watch / ESP32 Buddy 的预览同样如此
- **推送到手机或群聊。** 设置 → 行为 → 推送通知，可把审批、提问（附编号选项）、完成、整轮出错和跟进提醒推送到 Bark、ntfy、钉钉、飞书 / Lark、企业微信、Slack 或 Telegram；可同时启用多个通道，每个通道单独选择事件，「发送测试」显示服务端的真实返回。默认只在你离开时推送（锁屏、屏保、显示器睡眠，或 5 分钟无操作），你在 Mac 前时到达的请求会在你离开时补推。群聊类通道默认只推标题，可单独开启详情；命令和回复会做凭据脱敏。默认关闭
- **跟进提醒。** 设置 → 行为 → 跟进提醒（关 / 1 / 2 / 3 / 5 分钟）：还在等待的审批或提问会再次提醒（最多 3 次），你还没看的完成结果提醒一次。你作答或跳转到该会话后停止提醒；它的终端在前台、或指针停在卡片上时顺延一轮；锁屏期间到点的提醒会在解锁后立即补上；你不在 Mac 前时被压下的提醒仍会推到手机。也覆盖只能在岛上显示的等待——Claude Desktop Cowork 的权限请求、Cursor 在 IDE 里的提问、AiWork——并同样推送到手机
- **Claude Desktop Cowork 上岛。** Cowork 跑在沙盒里，hook 不会触发，CodeIsland 改为只读地读取 Claude Desktop 保存在本机的会话文件：标题、实时状态、正在运行的工具、最新回复、完成提示音，以及权限请求时的等待状态。点击在 Claude Desktop 里打开对应对话。在 Desktop 里停止回合按中断处理，不算失败。设置 → Hooks → Claude Desktop
- **多账号。** 在 设置 → Hooks 登记额外的 Claude Code、Codex、Grok 配置目录（比如第二个 `CLAUDE_CONFIG_DIR`），每个目录单独安装 hook、单独显示状态；会话、transcript 和用量统计覆盖所有目录，每个运行中的进程按它自己的环境变量归到对应目录。如果某个目录其实就是主目录（或通过软链共享同一个设置文件），不会被重复写入，也不会被误卸载 hook
- **只有整轮失败才响错误音。** 单个工具失败（命令非零退出、编辑没匹配上）不再响「任务错误」；Claude Code 的 `StopFailure`（API 错误、限流）才响，连续失败只响一次
- **你不在时更安静。** 锁屏或屏保期间事件音自动静音（设置 → 声音，默认开）。开机登录自启时不再播放启动音
- **提问有了单独的自动展开开关。** 关掉「提问时自动展开」后岛保持收起：响提示音、显示角标，点一下打开卡片。键盘快捷键现在只作用于你看得见的卡片——卡片被隐藏时，批准 / 拒绝快捷键会先打开卡片，而不是盲目执行
- **细节打磨：** 悬停展开延迟可调（0.1–1.0 秒）；内容字号最大 16pt；音量滑块低端可以调得更轻；新增「显示项目名」开关，方便共享屏幕；关于页可查看本版本更新说明，并在无法自动更新时说明原因（从磁盘映像或被系统隔离的副本运行）
- **可靠性：** 终端跳转和智能抑制检测用到的 AppleScript 改为进程外执行，不再在 App 内的后台线程跑；hook 配置文件是软链接时，CodeIsland 编辑后仍保持软链接

## [v1.0.34] - 2026-09-23

### English
- Multiple sessions no longer cross answers. The question card kept its wizard state — collected answers, selection, typed text — in SwiftUI state that wasn't tied to its request, so answering session A's card and having session B's slide into the same slot handed B the answer you'd given A. Each request now gets its own card, and a submission that doesn't match the request's questions is refused rather than mapped by position. Also: an iPhone answer to a question that wasn't at the head of the queue is no longer dropped (#333, thanks @moluoyingxiong)
- `AskUserQuestion` is no longer "denied by hook" while a background subagent is running. Subagents report under the parent's session id, and any of their activity counted as "answered in the terminal"; every drain is now scoped to the agent that asked (#340/#345, thanks @seahindeniz and @halindrome)
- Oh My Pi 18.2.x: the CodeIsland extension loads again. OMP stopped exporting the native Ask renderer, the extension threw at load, and OMP sessions, approvals and questions silently stopped reaching the island. The renderer is now optional; installed copies upgrade to v8 automatically (#346/#347, thanks @johnpoint and @haixing23)
- New **open / close speed** slider (Settings → Appearance, 0.5×–2.0×). It scales the spring response rather than swapping in a fixed duration, so the motion stays interruptible, and the close keeps its critically-damped curve (#298/#337, thanks @Luthiel and @Mrjamedd)
- Codex: richer task-level status and the agent's latest public output while a turn runs, over SSH too. Reasoning, encrypted content, tool results and subagent messages are never shown. Five more Codex events are registered (PreCompact, PostCompact, SubagentStart, SubagentStop, Interrupt) — Codex asks you to review them once in `/hooks` (#343, thanks @954708775)
- Add AiWork, both the GUI and the CLI/TUI, as a read-only view: session title, working directory, live status, the running tool, and streaming reply/thinking text all reach the notch, and a request for approval, a plan confirmation or a question lights up its waiting state and shows what is being asked — but approving, denying and answering still happen on the AiWork side, so the panel offers no buttons for them. Completion and failure each play their sound, an abort is silent. GUI and CLI are independent toggles in Hooks settings and neither installs a hook or a plugin — a running AiWork is picked up as-is. A finished conversation leaves the panel about a minute after its last activity, much sooner than the ten-minute timeout every other tool uses, and the iPhone/Watch companion shows AiWork sessions with their own AiWorkBot (#336, thanks @x4vierli)
- Claude plan limits: an opt-in "Show Claude plan limits" setting reads the Claude Code sign-in from Keychain and asks Anthropic for the same 5-hour / weekly windows `/usage` shows. The expanded session list gets a footer line with every window — mini bar, percent, reset countdown, coloured by severity. Refreshes only while the panel is open: on expand when the numbers are over a minute old, then driven by Stop hooks (15s coalesce, at most once a minute), with exponential backoff on errors and no token refresh ever — an expired token just says "run Claude Code once". Off by default; nothing is read or sent while it is off. The login is read through `security`, the tool Claude Code stores it with, so there is no Keychain prompt (#338, thanks @mutoe)
- OpenCode 2 support. OpenCode 2 replaced the plugin API wholesale, so the plugin never loaded there; the same file now serves OpenCode 1.x (`server()`) and 2 (`setup()`), with events, approvals and questions mapped to the released v2 API. v2's shared background service is never tracked as a session process, so the first TUI quitting can't take every session down with it. Also fixes 1.x multi-question answers arriving out of order and multi-select picks being joined into one string (#332, thanks @BrikerMan)
- T3 Code: sessions running under T3 Code get a **T3 Code** chip next to the terminal badge, and click-to-jump opens the T3 thread (desktop app: brings T3 forward). Detection is by the desktop bundle id or T3's own runtime binary, never a bare "t3" substring (#321, thanks @lapinvert)
- Google Antigravity: the island now observes Antigravity tool calls instead of holding them for an approval card. Antigravity's hook can refuse a call but never approve one, so the island's Allow did nothing, Antigravity asked again, and a card answered natively was left behind. The hook now hands every decision straight back to Antigravity's own prompt (#339, thanks @maskilx)
- A question card no longer pulls keyboard focus into its text field when it merely appears — it used to steal the keystrokes you were typing in your editor. It focuses only if you've already clicked into the island (#297, thanks @Jruesch72)
- Trae / Trae CN: hooks now use the six events TRAE documents (SessionStart, UserPromptSubmit, PreToolUse, PostToolUse, Stop, Notification) — the camelCase names installed before never fired — and stale entries are cleaned up. Trae CN is recognised by its real bundle (`Trae CN.app`, `cn.trae.app`), and TRAE's `agent_id` is read as the running agent, not a subagent, so later turns are no longer dropped. Turn on global hooks in Trae's settings (#341, thanks @duyinghua; #334, thanks @CXH888888)
- Grok: `/resume` inside a running TUI no longer leaves two cards. Discovery merged the resumed session into the old card before its SessionStart arrived; discovery now carries Grok's own session id, and a new session retires the *idle* card it replaced in the same process (#318, thanks @nevermorewei). Discovery also reads Grok's session search index as a read-only fallback next to the per-session directories (#331)
- Remote hosts: a custom CLI whose config path starts with `~` (or a Mac home path) is installed on the remote instead of always showing "skipped", and a skipped tool now says why. The remote installer and remote hook honour `$CLAUDE_CONFIG_DIR`, and the remote hook reads the nested transcript rows current Claude Code writes, so remote cards show the last reply again (#342, thanks @SeasonPilot; #271, thanks @halindrome)
- Docs: both READMEs rewritten — the full 30+ tool list with animated mascots for every tool (transparent, readable in light and dark), setup notes, where each integration installs, a privacy note, and new screenshots rendered from the real UI with demo data

### 中文
- 多会话不再串答案。提问卡片把向导状态（已收集的答案、选中项、输入的文字）存在没有和请求绑定的 SwiftUI 状态里，答完会话 A 的卡片后，会话 B 的卡片顶到同一个位置，就把你给 A 的答案交给了 B。现在每个请求一张独立卡片，答案和请求的问题对不上时直接拒收，不再按位置硬套。另外：用 iPhone 回答不在队首的提问时，答案不再被静默丢掉（#333，感谢 @moluoyingxiong）
- 后台子 Agent 运行时，`AskUserQuestion` 不再被「denied by hook」。子 Agent 用父会话的 id 上报，它的任何活动都被当成「已在终端里回答」；现在所有清理逻辑都只作用于发起请求的那个 Agent（#340/#345，感谢 @seahindeniz 和 @halindrome）
- Oh My Pi 18.2.x：CodeIsland 扩展恢复加载。OMP 不再导出原生 Ask 渲染器，扩展一加载就抛错，OMP 的会话、审批和提问都悄悄不再出现在刘海上。渲染器现在是可选的；已安装的扩展会自动升级到 v8（#346/#347，感谢 @johnpoint 和 @haixing23）
- 新增**展开 / 收起速度**滑块（设置 → 外观，0.5×–2.0×）。按比例缩放 spring 的 response 而不是换成固定时长，动画随时可以被打断；收起仍保持临界阻尼，不过冲（#298/#337，感谢 @Luthiel 和 @Mrjamedd）
- Codex：回合进行中显示更细的任务级状态和 Agent 最新的公开输出，SSH 远程同样支持。推理、加密内容、工具结果和子 Agent 消息永远不显示。新注册了 5 个 Codex 事件（PreCompact、PostCompact、SubagentStart、SubagentStop、Interrupt），Codex 会要求你在 `/hooks` 里审核一次（#343，感谢 @954708775）
- 新增 AiWork，GUI 与 CLI/TUI 都支持，本期为只读展示：会话标题、工作目录、实时状态、正在执行的工具，以及回复正文与思考过程的流式增量都会进刘海；需要授权、确认计划或被反问时会亮起等待状态并显示请求内容，但同意、拒绝与作答仍要回 AiWork 侧操作，面板不提供按钮。完成与失败各有提示音，中断静默。GUI 与 CLI 在 Hooks 设置里是两个独立开关，而且都不需要装 hook 或插件——AiWork 只要在跑就能被识别。跑完的会话会在最后一次活动后约一分钟离开面板，比其他工具的十分钟超时快得多；iPhone / Watch 端也能看到 AiWork 会话与它的 AiWorkBot 形象（#336，感谢 @x4vierli）
- Claude 套餐额度：新增可选设置「显示 Claude 套餐额度」，用 Keychain 里的 Claude Code 登录向 Anthropic 查询和 `/usage` 一样的 5 小时 / 周窗口。展开的会话列表底部新增一行显示全部窗口（迷你进度条、百分比、重置倒计时，按严重程度着色）。只在面板打开时刷新：展开时若数据超过一分钟就拉取，之后由 Stop hook 驱动（15 秒合并、每分钟最多一次），出错指数退避，永不刷新 token——过期只提示「运行一次 Claude Code」。默认关闭，关闭时不读取也不发送任何内容。登录信息通过 `security` 命令读取（Claude Code 自己就是用它写入的），不会弹 Keychain 授权框（#338，感谢 @mutoe）
- 支持 OpenCode 2。OpenCode 2 整体换了插件 API，原插件在 v2 下根本不会加载；现在同一个文件同时提供 1.x 的 `server()` 和 2.x 的 `setup()`，事件、审批和提问都按正式版 v2 API 映射。v2 的共享后台服务不会被当成会话进程跟踪，第一个 TUI 退出时不会把所有会话一起带走。顺带修了 1.x 多个问题时答案可能错位、多选被拼成一个字符串的问题（#332，感谢 @BrikerMan）
- T3 Code：运行在 T3 Code 下的会话，终端徽标旁会多一个 **T3 Code** 标签，点击跳转会打开对应的 T3 线程（桌面版则唤起 T3）。按桌面版 bundle id 或 T3 自己的运行时程序识别，不会误认任意带「t3」的进程（#321，感谢 @lapinvert）
- Google Antigravity：刘海改为**观察** Antigravity 的工具调用，不再拦下来弹审批卡片。Antigravity 的 hook 只能拒绝、不能批准，所以刘海上点允许没用、Antigravity 还会再问一遍，在 Antigravity 里批准后卡片还留着。现在每个决定都直接交还给 Antigravity 自己的权限弹窗（#339，感谢 @maskilx）
- 提问卡片出现时不再抢键盘焦点——之前会把你正在编辑器里敲的字吞掉。只有你已经点进刘海时才自动聚焦输入框（#297，感谢 @Jruesch72）
- Trae / Trae CN：hook 改用 TRAE 官方文档的 6 个事件（SessionStart、UserPromptSubmit、PreToolUse、PostToolUse、Stop、Notification），之前装的驼峰事件名从来不会触发，旧条目会被自动清理。Trae CN 按真实包名（`Trae CN.app`、`cn.trae.app`）识别；TRAE 的 `agent_id` 按「当前运行的智能体」处理而不是子 Agent，后续轮次不再被丢掉。需要在 Trae 设置里打开全局 Hook（#341，感谢 @duyinghua；#334，感谢 @CXH888888）
- Grok：在运行中的 TUI 里 `/resume` 不再留下两张卡片。之前文件扫描在新会话的 SessionStart 到达前，就把它合并进了旧卡片；现在扫描结果带 Grok 自己的会话 id，同一进程开始新会话时会移除被替换掉的**空闲**卡片（#318，感谢 @nevermorewei）。扫描还会把 Grok 的会话搜索索引作为只读后备，与会话目录并用（#331）
- 远程主机：配置路径以 `~`（或 Mac 上的 home 路径）开头的自定义 CLI 现在会装到远程机上，不再一直显示 skipped，被跳过时也会写明原因。远程安装器和远程 hook 会遵循 `$CLAUDE_CONFIG_DIR`；远程 hook 能读出新版 Claude Code 的嵌套 transcript 记录，远程卡片重新显示最近一条回复（#342，感谢 @SeasonPilot；#271，感谢 @halindrome）
- 文档：中英 README 全面重写——完整的 30+ 工具列表，每个工具都配了吉祥物动图（透明背景，亮暗主题都清楚），加入配置说明、各集成安装位置、隐私说明，以及用真实界面加演示数据渲染的新截图

## [v1.0.33] - 2026-09-01

### English
- Qoder IDE is recognised again after its rename — 1.25.1 renamed the bundle to `Qoder IDE.app` and its executable from `Electron` to `Qoder`, and every path CodeIsland identified the IDE by still spelled the old name, so an updated install stopped being detected at all. Both names are matched, since the rename doesn't reach installs that haven't updated (#327, thanks @JackThinking)
- Codex: "Always Allow" on an MCP tool no longer invalidates the entire `config.toml`. Writing a tools table under a server with no declared transport — the built-in `codex_app` namespace, say — made Codex reject the whole file, which surfaced days later as unrelated settings failing to save. Such calls are now approved in-session and never persisted (#328, thanks @ArminStoic)
- Codex: MCP approvals are written under the *declared* server key. `__` is the tool-name separator, so a hyphenated server arrives as `davinci_resolve` and writing that back created a second, transport-less table. Configs already broken by this are repaired at launch — CodeIsland only touches tables carrying its own stamp, and re-points one onto its real server rather than dropping the approval (#316, thanks @unaisshemim)
- Herdr: click-to-jump focuses the exact live agent pane before raising its hosting terminal, and both jump validation and smart suppression ask Herdr instead of the outer terminal. Falls back to ordinary terminal activation when Herdr routing is unavailable or stale (#239/#323, thanks @erikh3)
- Add DeepSeek Harness (DSH). It ships no shell hooks — the [dsh-island](https://github.com/cdxiaodong/dsh-island) cordis plugin forwards DSH's built-in events over the socket, and CodeIsland renders them as their own session card (#317/#315, thanks @cdxiaodong)
- The question card's session row is now a jump target: click it and the terminal that asked comes to the front, so you can read the conversation before answering. Unlike Skip, the question stays queued and answerable (#325, thanks @mutoe)
- The terminal badge names the multiplexer a session runs in — a CLI under tmux inside iTerm2 reads as both, so several sessions in one terminal window are finally distinguishable. Herdr reads the same way (#326, thanks @mutoe)
- iPhone Buddy: an approval or answer from the phone now acts on the session whose card you were looking at, not on whatever reached the head of the queue. The phone always sent the session id; the Mac was discarding it, and a Bluetooth round trip leaves a wide window for another request to arrive first (#320, thanks @huangfengjing)
- The "reply complete" placeholder is localized instead of being a hardcoded Chinese string — non-Chinese users saw 回复完成 in the session panel (#322, thanks @erikh3)
- Docs: the Codex hook-review step is finally written down. Codex won't run a hook it hasn't been shown and says so only in its own TUI (`1 hook needs review before it can run.`), which from CodeIsland's side is indistinguishable from Codex not being supported (#324, thanks @nogeek-net)
- Docs: Buddy setup is findable — which switch to use, that macOS asks for both Local Network *and* Bluetooth and why each matters, and a link to the hardware Buddy build guide that nothing pointed at before (#318, thanks @nevermorewei)
- Docs: the star-history chart renders again; GitHub's stargazer API restriction had left it showing a placeholder (#319, thanks @FaintFlower)
- Code Island Buddy (iPhone): with several sessions, the compact Dynamic Island was static on both sides — the leading total only drops after cleanup, and the trailing slot held the literal word "Sessions". It now shows `active/total`, and its dot shows the most demanding status in the group rather than the featured session's, so an approval waiting in another session is no longer invisible. Ships with the next Buddy App Store update, not with this one (#330, thanks @caishengwei)

### 中文
- Qoder IDE 改名后重新能被识别——1.25.1 把 bundle 改成 `Qoder IDE.app`、可执行文件从 `Electron` 改成 `Qoder`，而 CodeIsland 用来认这个 IDE 的路径全是旧名字，升级后完全认不出来。现在两个名字都匹配，因为改名不会自动传播到还没升级的安装（#327，感谢 @JackThinking）
- Codex：对 MCP 工具点「Always Allow」不再让整份 `config.toml` 失效。往一个没有声明 transport 的 server 下面写 tools 表（比如内置的 `codex_app` 命名空间）会让 Codex 判定整份配置无效，症状却是几天后某个毫不相干的设置保存不了。这类调用现在只在当前会话内放行，不写盘（#328，感谢 @ArminStoic）
- Codex：MCP 授权写到**真正声明过的** server key 下面。`__` 是工具名分隔符，带连字符的 server 到我们手上变成 `davinci_resolve`，照原样写回去会造出第二张没有 transport 的表。已经被写坏的配置**在启动时自动修复**——只动 CodeIsland 自己盖了注释戳的表，能对应上真实 server 的会改指过去而不是删掉（#316，感谢 @unaisshemim）
- Herdr：点击跳转会先精确聚焦到对应的 Agent 面板，再唤起宿主终端；跳转校验和智能通知抑制也改为询问 Herdr 而不是外层终端。Herdr 路由不可用或过期时回落到原有的终端跳转（#239/#323，感谢 @erikh3）
- 新增 DeepSeek Harness（DSH）。它没有 shell hook——由 [dsh-island](https://github.com/cdxiaodong/dsh-island) cordis 插件把 DSH 的内置事件转发到 socket，CodeIsland 渲染成独立的会话卡片（#317/#315，感谢 @cdxiaodong）
- 提问卡片的会话行现在可以点击跳转：点一下就把提问的那个终端唤到前台，可以先读完对话再回答。和 Skip 不同，问题仍然排在队列里、仍然可以回答（#325，感谢 @mutoe）
- 终端徽章会标出会话所在的复用器——iTerm2 里跑在 tmux 中的 CLI 两个都显示，同一个终端窗口里的多个会话终于能区分开。Herdr 同理（#326，感谢 @mutoe）
- iPhone Buddy：手机上的批准或作答现在作用于你当时看着的那张卡片对应的会话，而不是队列头。手机一直在发会话 id，是 Mac 端把它丢掉了；而蓝牙一个来回留给其它请求插队的窗口相当大（#320，感谢 @huangfengjing）
- 「回复完成」占位文案改走本地化，不再是硬编码中文——非中文用户之前会在会话面板里看到中文（#322，感谢 @erikh3）
- 文档：终于把 Codex 的 hook review 这一步写下来了。Codex 不会执行没给它过目的 hook，而且只在自己的 TUI 里提示（`1 hook needs review before it can run.`）——从 CodeIsland 这边看，跟「不支持 Codex」一模一样（#324，感谢 @nogeek-net）
- 文档：Buddy 的用法能找到了——开关在哪、macOS 会同时要**本地网络和蓝牙**权限以及各自负责什么，还有之前没有任何入口的硬件 Buddy 制作指南链接（#318，感谢 @nevermorewei）
- 文档：star history 图恢复显示；GitHub 限制 stargazer API 之后它一直是一张占位图（#319，感谢 @FaintFlower）
- Code Island Buddy（iPhone）：多会话时，缩小状态的灵动岛两边都是死的——左边的总数要等回收才减，右边是写死的「会话」二字。现在右边显示 `活跃/总数`，圆点显示整组里最需要处理的状态而不是主推会话的状态，别的会话里等待批准不再看不见。**随下一次 Buddy 的 App Store 更新发布，不在本次更新内**（#330，感谢 @caishengwei）

## [v1.0.32] - 2026-08-15

### English
- Idle CPU drops from ~10% to ~1% — a live TimelineView keeps SwiftUI re-running the whole panel layout every display cycle, so a collapsed island with nothing running now holds a static sleeping frame; also removes the 3s running-app enumeration and the 500ms observation poll (#299, thanks @cbingb666 for the stack sample that made this findable)
- Answers now go to the card's own session instead of the head of the queue — with several sessions waiting, an answer could reach the wrong CLI (#308, thanks @halindrome)
- A dismissed approval no longer silences every later permission request from every session (#309, thanks @halindrome)
- Fix the approval / question card rendering blank after ~2s on some displays — a very tall transparent panel had its compositing dropped by the macOS 26 WindowServer (#304, thanks @LikeSundayLikeRain)
- Add Grok CLI integration — native $GROK_HOME hooks, with imported Claude/Cursor hook copies suppressed so each event is delivered exactly once (#291, thanks @hyiiiii)
- Add Windows support as a community-maintained port under windows/ — C#/WPF, near feature parity, no impact on the macOS build (#275, thanks @feelingsa)
- Codex Desktop: restore discovery and lifecycle tracking, keeping app-server, rollout, hook and SQLite channels on one card (#280, thanks @hyiiiii)
- Antigravity sessions no longer stick on "thinking" — its Stop hook was written in a shape Antigravity silently ignores; existing installs are repaired automatically (#297)
- Add Qoder CN (国行 qoderclicn) — process detection, ~/.qoder-cn config root, transcripts, and a one-click installer entry (#289, thanks @someBrown)
- CodeBuddy: the boot-time auth notification no longer mints a second, never-updating session card, and a permission prompt now shows as waiting instead of spinning (#288/#290, thanks @someBrown)
- Hermes sessions settle to idle again — its one per-turn hook is now installed, backed by a timeout for daemon-backed agents (#303, thanks @al9000-max)
- Remote SSH: Codex approval requests now reach the island — the remote installer never registered PermissionRequest (#306, thanks @Em-perseon)
- Click-to-jump reaches Orca worktree terminals (per-terminal switch, so two worktrees of one repo are distinguishable) and Zed's integrated terminal (#302/#307, thanks @chelswcs and @Felictycf)
- Terminal.app click-to-jump no longer aborts on a tab-less invisible window, which used to skip every later window (#294, thanks @kuznetsov-m)
- OMP: the terminal's native Ask and the island now race — whichever you answer first wins and cancels the other (#264, thanks @haixing23)
- pi: approving on the island marks the tool call so a co-installed permission-gate can skip its terminal prompt (#286, thanks @cat0825)
- Cursor Tasks without a foldable transcript path now merge or hide via a narrow same-PID parent fallback; mascot and badge always agree on the brand (#296, thanks @zephyr110)
- Menu-bar icon is now a monochrome template image, per macOS convention — it follows light/dark, menu-bar tint and the pressed state (#313, thanks @RooobinYe)
- New setting: Auto-Expand on Approval (on by default). Turn it off and the island stays collapsed on approvals — the sound still plays and the card is one click away (#292, thanks @chris-tim)
- New setting: Always-proceed Agents — permission requests from listed agents are approved without a card, for CLIs already running in their own Turbo/YOLO mode (#283, thanks @fajarnuha)
- Qoder: omit the scalar `answer` key that its strict AskUserQuestion schema rejects (#300, thanks @ri-char)
- Sound behaviour is now testable, and pinned: a burst of queued approvals chimes once (#312, thanks @halindrome)

### 中文
- 空闲 CPU 从约 10% 降到约 1%——只要屏幕上还有一个活着的 TimelineView，SwiftUI 就每个显示周期重跑整个面板布局；现在灵动岛收起且无任务时渲染静态睡眠帧，同时去掉 3 秒一次的运行程序枚举和 500 毫秒轮询（#299，感谢 @cbingb666 提供的堆栈采样）
- 作答现在投递到卡片所属的会话，而不是队列头——多个会话同时等待时，答案可能发给错误的 CLI（#308，感谢 @halindrome）
- 关掉一张审批卡不再让之后所有会话的权限请求集体静默（#309，感谢 @halindrome）
- 修复部分屏幕上审批 / 提问卡片约 2 秒后变空白——过高的透明面板被 macOS 26 WindowServer 停止合成（#304，感谢 @LikeSundayLikeRain）
- 新增 Grok CLI 集成——接入 $GROK_HOME 原生 hooks，并抑制 Grok 导入的 Claude/Cursor hook 副本，保证每个事件只投递一次（#291，感谢 @hyiiiii）
- 新增 Windows 支持，作为社区维护的移植放在 windows/ 目录——C#/WPF，功能基本对齐，不影响 macOS 构建（#275，感谢 @feelingsa）
- Codex Desktop：恢复会话发现与生命周期跟踪，app-server / rollout / hook / SQLite 四条通道归到同一张卡（#280，感谢 @hyiiiii）
- Antigravity 会话不再卡在「思考中」——它的 Stop hook 之前写成了 Antigravity 会静默忽略的格式，已安装的配置会自动修复（#297）
- 新增 Qoder 国行版（qoderclicn）支持——进程识别、~/.qoder-cn 配置根、transcript 读取，以及设置里一键安装（#289，感谢 @someBrown）
- CodeBuddy：启动时的登录通知不再多出一张永不更新的会话卡；权限提示现在显示为「等待批准」而不是一直转圈（#288/#290，感谢 @someBrown）
- Hermes 会话恢复回到空闲——装上它唯一的每轮 hook，并为守护进程型 agent 加了沉默超时兜底（#303，感谢 @al9000-max）
- 远程 SSH：Codex 的审批请求终于能到岛上了——远程安装器此前从未注册 PermissionRequest（#306，感谢 @Em-perseon）
- 点击跳转支持 Orca 的 worktree 终端（按终端精确切换，同一仓库的两个 worktree 可区分）与 Zed 内置终端（#302/#307，感谢 @chelswcs 和 @Felictycf）
- Terminal.app 点击跳转不再因为一个无标签页的隐形窗口而中断，之前会导致其后所有窗口都被跳过（#294，感谢 @kuznetsov-m）
- OMP：终端原生 Ask 与灵动岛现在并行竞速——先答的一端生效并取消另一端（#264，感谢 @haixing23）
- pi：在岛上批准后会标记该工具调用，共存的 permission-gate 可据此跳过终端里的二次确认（#286，感谢 @cat0825）
- Cursor Task 在没有可折叠 transcript 路径时，改用收紧的同 PID 父卡兜底来合并 / 隐藏；吉祥物与角标的品牌始终一致（#296，感谢 @zephyr110）
- 菜单栏图标改为黑白模板图，遵循 macOS 惯例——跟随浅色 / 深色、菜单栏着色与按下状态（#313，感谢 @RooobinYe）
- 新增设置项「权限请求时自动展开」（默认开启）。关闭后收到审批时灵动岛保持收起——提示音照常，卡片点一下就能打开（#292，感谢 @chris-tim）
- 新增设置项「免确认的 Agent」——名单内 agent 的权限请求直接放行、不弹卡片，适合本身已开 Turbo/YOLO 模式的 CLI（#283，感谢 @fajarnuha）
- Qoder：去掉其严格 AskUserQuestion schema 会拒绝的标量 `answer` 字段（#300，感谢 @ri-char）
- 提示音行为现在可测试并已加断言：一串排队的审批只响一次（#312，感谢 @halindrome）

## [v1.0.31] - 2026-07-23

### English
- ZCode approval buttons — allow / always allow / deny now work from the island; verified against ZCode's agent-core schema, safely falls back to ZCode's own dialog when CodeIsland isn't running; restart ZCode once after updating (#258, thanks @JamesJian-tech)
- Support Codex Desktop hosted by ChatGPT.app — sessions discovered from rollout transcripts, live running/idle state from turn lifecycle events (#267, thanks @Haoo-7); Codex SessionEnd hook timeout capped at upstream's 3s limit (#279, thanks @hexsean)
- Restore OpenCode plugin for current releases — maps the new session.next.* / permission.v2.* / question.v2.* events, plugin auto-repairs to the ESM build (#257, thanks @x22x22)
- Detect Kimi Code CLI under ~/.kimi-code — new session layout, hooks, and chat text; legacy ~/.kimi still works (#274, thanks @zephyr110)
- Fold Cursor Tasks under Agent Sub-Sessions (separate / merge / hide), with closed-task tombstones so a lingering IDE process can't revive finished cards (#262, thanks @zephyr110)
- Cursor questions no longer stick on "thinking" — the card flips to a waiting state showing the question with an "Answer in Cursor to continue" hint (Cursor exposes no hook to answer from outside) (#265)
- Add Trae CLI Next hooks at ~/.trae/cli/hooks.json with the TraeX event schema; legacy Trae IDE hooks untouched (#266, thanks @Hayak3)
- Add Qoder PermissionRequest hooks so approval cards wait for you, plus Qoder support on SSH remote hosts (#272/#273, thanks @ri-char)
- Honor $CLAUDE_CONFIG_DIR — custom Claude config dirs are auto-detected (env var, ~/.config/claude, ~/.config/claude-code) with a Settings override for Finder launches (#269/#270, thanks @halindrome)
- Fix overnight CPU pegging one core — the transcript tailer mis-tracked its read offset on long lines split across writes, re-scanning the whole file on every append; also fixes silently dropped messages on split lines (#278)
- Fix the island detaching from the notch and parking below the menu bar after display reconfigure / wake (#263)
- Island width slider now works on notched displays — widen beyond the physical notch, never narrower (#268)
- iOS companion: full English localization (#260) and automatic reconnect when returning to the foreground (#261) — both reach the phone with the next App Store update of Buddy

### 中文
- ZCode 审批按钮上线——允许 / 始终允许 / 拒绝都能在岛上操作；契约对照 ZCode agent 内核 schema 逐条验证，CodeIsland 未运行时安全回落原生弹窗；升级后需重启一次 ZCode（#258，感谢 @JamesJian-tech）
- 支持 ChatGPT.app 托管的 Codex Desktop——从 rollout transcript 发现会话，按 turn 生命周期事件实时显示运行/空闲状态（#267，感谢 @Haoo-7）；Codex SessionEnd hook 超时按上游 3 秒上限收紧（#279，感谢 @hexsean）
- 恢复对新版 OpenCode 的插件支持——映射 session.next.* / permission.v2.* / question.v2.* 新事件，插件自动修复为 ESM 版本（#257，感谢 @x22x22）
- 识别迁移到 ~/.kimi-code 的 Kimi Code CLI——新会话布局、hooks 与对话内容；旧版 ~/.kimi 继续兼容（#274，感谢 @zephyr110）
- Cursor Task 纳入「Agent 子会话」设置（独立 / 合并 / 隐藏），结束的 Task 写入墓碑，IDE 进程残留不再复活已完成卡片（#262，感谢 @zephyr110）
- Cursor 提问不再卡在「思考中」——卡片转为等待态并显示问题文本与「请到 Cursor 中作答」提示（Cursor 未提供可从外部作答的 hook 通道）（#265）
- 新增 Trae CLI Next 支持——hooks 写入 ~/.trae/cli/hooks.json 并采用 TraeX 事件名；旧版 Trae IDE hooks 不受影响（#266，感谢 @Hayak3）
- 新增 Qoder 审批 hook（审批卡片会等待你操作）及 SSH 远程主机上的 Qoder 支持（#272/#273，感谢 @ri-char）
- 支持 $CLAUDE_CONFIG_DIR——自动探测自定义 Claude 配置目录（环境变量、~/.config/claude、~/.config/claude-code），并提供设置项覆盖 Finder 启动场景（#269/#270，感谢 @halindrome）
- 修复过夜后单核 CPU 满转——transcript tailer 在长行跨多次写入时读偏移记账错误，导致每次追加都整文件重扫；同时修复分片长行消息被静默丢弃的问题（#278）
- 修复显示器重配置 / 唤醒后灵动岛脱离刘海、跑到菜单栏下方的问题（#263）
- 灵动岛宽度滑块在有刘海的屏幕上生效了——可比物理刘海更宽，但不会更窄（#268）
- iOS 配套 app：完整英文本地化（#260）与回到前台自动重连（#261）——随 Buddy 下一次 App Store 更新到达手机

## [v1.0.30] - 2026-07-10

### English
- Add ZCode (Z.ai) integration — hooks written silently to ~/.zcode/cli/config.json with a strict event-name whitelist; restart ZCode after enabling (#245, thanks @JamesJian-tech for the plugin-structure intel)
- Add QoderWork integration — Qoder's standalone desktop assistant, Claude-format hooks in ~/.qoderwork/settings.json; restart QoderWork after enabling (#249)
- Add Traditional Chinese (zh-Hant) localization, hand-tuned Taiwan wording for all 287 strings (#251, thanks @hongyinull)
- Add Quiet Hours — mute all event sounds inside a configured window (spans midnight); a small moon on the collapsed pill explains the silence
- Add git branch / worktree indicator on session cards (⎇ branch, ⧉ for linked worktrees) — made for parallel-worktree agent workflows
- Add Glance completion mode — on completion, light a green dot on the collapsed island instead of expanding; clears the moment you expand (three-way setting: expand / glance / off)
- Add Claude token-usage footer under the session list — 5-hour and today windows aggregated from local transcripts (no API calls) with a 12-hour activity sparkline and cache-detail tooltip
- Add Terax terminal click-to-jump (#253, thanks @wangmian0)
- Complete cursor-cli / qoder-cli routing: dedicated process matching, real project names for Cursor sessions, grouped under their IDEs in the CLI tab; remote cwd filters honor workspace_roots and never drop lifecycle/approval hooks of tracked sessions (#248/#240/#255, thanks @zephyr110)
- Every CLI row in settings now has an icon — pixel-mascot icons for Kiro & OpenClaw, deterministic monogram tiles for the rest (including custom CLIs)
- Fix Codex "Always Allow" writing broken Starlark rules for multiline commands — newlines are now escaped, existing broken files need the bad rule removed once (#250/#252, thanks @hexsean)
- Fix blocking AskUserQuestion cards staying collapsed under Smart Suppress — OMP (and every provider) waits on the island, so the card now always opens (#256, thanks @haixing23)
- Fix legitimate dot-named repos (.dotfiles, .config) displaying their parent folder's name
- Fix remote SSH sessions showing the local machine's git branch when directory layouts match
- Fix zellij-inside-Terax losing precise pane focus on click-to-jump
- Fix the ZCode installer flipping a user's explicit hooks master switch back on
- Usage scanning is incremental (per-file byte offsets) — day-long multi-MB transcripts are read once, not on every panel expansion
- Claude sessions running in $HOME keep model detection; Cursor project-path decoding moved off the render path

### 中文
- 新增 ZCode（智谱 Z.ai）集成——hooks 静默写入 ~/.zcode/cli/config.json，严格事件名白名单防御；勾选后需重启 ZCode 生效（#245，感谢 @JamesJian-tech 提供插件结构情报）
- 新增 QoderWork 集成——Qoder 生态的独立桌面助手，Claude 格式 hooks 写入 ~/.qoderwork/settings.json；勾选后需重启 QoderWork（#249）
- 新增繁体中文本地化，287 条文案逐条采用台湾用语校对（#251，感谢 @hongyinull）
- 新增「静默时段」——设定时间段内静音全部音效（支持跨午夜）；静默期间收起的岛上会显示小月亮说明为何无声
- 会话卡片新增 Git 分支 / worktree 指示器（⎇ 分支名，linked worktree 附 ⧉ 标记）——为并行 worktree 跑多 agent 的工作流而生
- 新增 Glance 完成模式——任务完成时不弹面板，只在收起的岛上亮起绿点，展开即熄灭（完成提醒三选一：展开 / 绿点 / 无动作）
- 会话列表底部新增 Claude 用量统计——本地 transcript 聚合 5 小时窗口与今日用量（零网络请求），附 12 小时活动迷你柱状图与缓存明细悬浮提示
- 新增 Terax 终端点击跳转（#253，感谢 @wangmian0）
- 补全 cursor-cli / qoder-cli 路由：独立进程匹配、Cursor 会话显示真实项目名、CLI 分组归入所属 IDE；远程目录过滤识别 workspace_roots，且不再误拦已跟踪会话的生命周期/审批 hook（#248/#240/#255，感谢 @zephyr110）
- 设置里每个 CLI 行都有图标了——Kiro 与 OpenClaw 使用像素吉祥物图标，其余（含自定义 CLI）使用稳定配色的首字母图标
- 修复 Codex「始终允许」对多行命令写出损坏的 Starlark 规则——换行符现已转义，已损坏的规则文件需手动删除坏段一次（#250/#252，感谢 @hexsean）
- 修复智能抑制下阻塞式 AskUserQuestion 卡片不展开——OMP（及所有 provider）都在等岛上作答，卡片现在始终弹出（#256，感谢 @haixing23）
- 修复合法的 dot 开头仓库（.dotfiles、.config）显示成父目录名的问题
- 修复远程 SSH 会话在两端目录结构相同时显示本机 Git 分支的问题
- 修复 Terax 内运行 zellij 时点击跳转丢失精确 pane 聚焦的问题
- 修复 ZCode 安装器会把用户显式关闭的 hooks 总开关重新打开的问题
- 用量扫描改为增量式（按文件记录字节偏移）——日级长会话的大 transcript 只读一次，不再每次展开面板重读
- 在 $HOME 下直接运行的 Claude 会话保留模型识别；Cursor 项目路径解码移出渲染路径

## [v1.0.29] - 2026-07-06

### English
- Add OpenClaw integration — TypeScript plugin pack auto-installed and registered in ~/.openclaw/openclaw.json, with the new Molty space-lobster mascot 🦞 (#235)
- Add Claude Code Desktop support — local Code-tab sessions are recognized, tagged, and click-to-jump activates the right desktop window; terminal CLI sessions keep jumping to their terminal (#211)
- Add per-host working-directory filter for remote SSH hosts — on shared accounts, only sessions under your own project paths are shown (#240)
- Bridge the OMP / pi `ask` tool into the island's question UI: answer on the Mac (or iPhone/Watch) and the answer flows back to the agent; skipping falls through to the terminal dialog (#244)
- Auto-dodge third-party menu bar icons (e.g. Bartender) on external screens — the island slides into the nearest clear gap; a manually dragged position always wins (#219)
- Refine notch hover: a light "acknowledged" micro-expansion first, full panel only after dwelling 0.5s — quick mouse pass-throughs no longer pop the panel; width slider now steps by 1% (#208, thanks @Lucker-QY)
- Motion-polish across all 18 mascots: natural irregular blinks, asymmetric breathing, dream twitches, humanized typing with "reading the output" pauses, and de-synced float rhythms per character (#15)
- Add a Kiro pixel-ghost mascot (previously fell back to Clawd) and complete the settings mascot gallery (Molty, Kiro, Google Antigravity)
- Show enabled approve/deny shortcut bindings as badges on the approval card buttons
- Document keyboard shortcuts in the README (#31)
- Cut idle CPU by ~38% (8.5% → 5.3%): every mascot's frame loop now pauses while the panel is hidden or the Mac sleeps (previously only Clawd's did), idle scenes render at 8fps, and wake no longer replays missed frames (#225 follow-up)
- Fix launchd-managed daemons (e.g. the Hermes gateway) being SIGTERM'd in a restart loop by orphan cleanup — only true terminal orphans are ever terminated (#243)
- Fix the Watch companion crash-on-launch loop: tolerant payload decoding across app versions plus self-healing of poisoned persisted state (#246; ships with the next App Store companion build)
- Fix remote SSH install wiping user-authored hooks on every connect — managed entries now merge after yours, idempotently (#242)
- Fix cursor-cli / qoder-cli sessions showing the wrong mascot (#248, thanks @zephyr110)
- Fix Bluetooth permission being requested at launch for users who never enabled the iPhone companion
- Plus everything landed since v1.0.28: native iPad companion layout (#238), German localization (#234), Google Antigravity approval details (#233), host-GUI-client jump (#237), pi/omp mascot setting (#228)

### 中文
- 新增 OpenClaw 集成——自动安装 TypeScript 插件包并注册到 ~/.openclaw/openclaw.json，附全新太空龙虾吉祥物 Molty 🦞（#235）
- 新增 Claude Code 桌面版支持——本地 Code 标签会话可识别、可跳转到对应窗口；终端 CLI 会话仍跳回终端（#211）
- 远程 SSH 主机新增「工作目录过滤」——共享账号下只显示你自己项目路径下的会话（#240）
- OMP / pi 的 `ask` 提问接入灵动岛问答 UI：在 Mac（或 iPhone/手表）上作答后自动回填给 agent，跳过则回落到终端选择框（#244）
- 外接显示器自动避开第三方菜单栏图标（如 Bartender）——灵动岛平移到最近空档，手动拖动的位置始终优先（#219）
- 优化 hover 手感：先给一个轻量"已感知"微扩张，停留 0.5 秒才完整展开——快速划过不再误弹面板；宽度滑块步长改为 1%（#208，感谢 @Lucker-QY）
- 全部 18 个吉祥物动画质感升级：不规则自然眨眼、非对称呼吸、睡梦小动作、带"读输出"停顿的拟人打字、各角色漂浮节奏去同步（#15）
- 新增 Kiro 像素幽灵吉祥物（此前沿用 Clawd 造型），设置图鉴补全（Molty、Kiro、Google Antigravity）
- 审批卡片按钮上直接显示已启用的批准/拒绝快捷键
- README 补充键盘快捷键文档（#31）
- 空闲 CPU 降低约 38%（8.5% → 5.3%）：所有吉祥物的帧循环在面板隐藏/睡眠时暂停（此前只有 Clawd 生效），空闲动画降至 8fps，唤醒不再回放积压帧（#225 后续）
- 修复 launchd 托管守护进程（如 Hermes gateway）被孤儿清理反复 SIGTERM 导致重启风暴——现在只终止真正的终端孤儿进程（#243）
- 修复手表端启动即崩溃循环：跨版本容错解码 + 坏数据自愈（#246；随下次 App Store companion 版本生效）
- 修复远程 SSH 每次连接都覆盖用户自定义 hooks——托管条目现在合并追加且幂等（#242）
- 修复 cursor-cli / qoder-cli 会话显示错误吉祥物（#248，感谢 @zephyr110）
- 修复从未启用 iPhone 配件的用户启动时被请求蓝牙权限的问题
- 以及 v1.0.28 以来的全部改进：iPad 原生 companion 布局（#238）、德语本地化（#234）、Google Antigravity 审批详情（#233）、宿主 GUI 客户端跳转（#237）、pi/omp 吉祥物设置项（#228）

## [v1.0.28] - 2026-06-15

### English
- Add Code Island Buddy companion app for iPhone & Apple Watch — Live Activity / Dynamic Island / Lock Screen / StandBy, with opt-in Mac broadcasting (off by default) (#218)
- Add support for Pi / Oh My Pi sessions with a dedicated mascot (#222)
- Add support for Google Antigravity (Gemini-based) hooks as a new agent source (#215)
- Detect Superset terminal sessions (window-level focus; Superset exposes no per-tab focus API) (#213)
- Surface Codex Desktop plan-mode user-input questions as interactive prompts (#209)
- Fix Hermes hooks never firing at runtime — install to ~/.hermes/config.yaml (where Hermes actually reads) instead of settings.json (#226)
- Fix "Always allow" not sticking for MCP tools, which kept re-prompting the same approval (#224)
- Fix Claude Code shown with the Cursor icon when run inside Cursor's integrated terminal (#220)
- Fix the approval panel not auto-dismissing after you approve a request in the terminal (#216)
- Fix the global shortcut silently breaking after switching apps — now uses a Carbon hotkey that needs no Accessibility permission (#217)
- Fix CPU spiking to 100% after sleep/wake by pausing the idle mascot animation while hidden or asleep (#225)
- Fix remote SSH reconnection failing (ssh exited 255) by clearing the stale forwarding socket first (#206)
- Fix Warp tab activation across multiple windows and tabs (#205)

### 中文
- 新增 Code Island Buddy iPhone / Apple Watch 伴侣 App——Live Activity / 灵动岛 / 锁屏 / 待机显示，Mac 端可选开启镜像广播（默认关闭）(#218)
- 新增 Pi / Oh My Pi 会话支持，配专属吉祥物 (#222)
- 新增 Google Antigravity（基于 Gemini）hooks 支持，作为独立 agent 来源 (#215)
- 识别 Superset 终端会话（窗口级聚焦；Superset 未提供单 tab 聚焦接口）(#213)
- 把 Codex 桌面版 plan 模式的用户询问渲染成可交互弹窗 (#209)
- 修复 Hermes hooks 运行时不触发——改为写入 Hermes 真正读取的 ~/.hermes/config.yaml 而非 settings.json (#226)
- 修复 MCP 工具"始终允许"不生效、同一审批反复弹出 (#224)
- 修复在 Cursor 集成终端里运行 Claude Code 被错误显示为 Cursor 图标 (#220)
- 修复在终端里批准后审批面板不自动消失 (#216)
- 修复全局快捷键切换应用后静默失效——改用免辅助功能权限的 Carbon 热键 (#217)
- 修复休眠唤醒后 CPU 飙到 100%——隐藏或休眠时暂停空闲吉祥物动画 (#225)
- 修复 remote SSH 重连失败（ssh exited 255）——连接前先清理残留转发 socket (#206)
- 修复 Warp 跨多窗口 / 标签页的标签激活 (#205)

## [v1.0.27] - 2026-05-30

### English
- Fix Cursor / Trae / Qoder / Factory click-to-jump raising the most-recently-used window instead of the one running the clicked session — now matches the workspace window by project folder (#199)
- Install custom CLI hooks on SSH remote hosts too (claude / nested hook formats) — previously only the built-in CLIs were configured remotely (#192)

### 中文
- 修复 Cursor / Trae / Qoder / Factory 点击灵动岛跳到"最近用过的窗口"而不是正在对话的那个——现在按项目目录匹配对应 workspace 窗口 (#199)
- SSH 远程主机也会安装自定义 CLI 的 hooks（claude / nested 格式）——此前远程只配置内置 CLI (#192)

## [v1.0.26] - 2026-05-30

### English
- Add pi / Oh My Pi (OMP) coding agent integration — auto-install the bundled extension into `~/.pi/agent/extensions` and `~/.omp/agent/extensions` (#197)
- Isolate the remote SSH socket per user (`/tmp/codeisland-<uid>.sock`) so multiple OS users on a shared host no longer collide or steal each other's events (#193)
- Fix the SSH tunnel being misreported as `ssh exited (0)` when ControlMaster multiplexing makes `ssh -N` hand off the forward and exit immediately — force a dedicated connection (#190)
- Fix iTerm2 click-to-jump landing on the wrong window when the target session is fullscreen or on another Space — select the owning window so macOS switches to its Space (#198)

### 中文
- 新增 pi / Oh My Pi (OMP) 编码 agent 集成——自动把扩展装到 `~/.pi/agent/extensions` 和 `~/.omp/agent/extensions` (#197)
- 远程 SSH socket 改为按用户隔离（`/tmp/codeisland-<uid>.sock`），多用户共享主机不再互相串话或抢占事件 (#193)
- 修复 SSH 隧道在 ControlMaster 多路复用下 `ssh -N` 立即退出、被误报为 `ssh exited (0)` 的问题——强制独占连接 (#190)
- 修复 iTerm2 全屏 / 跨 Space 时点击会话跳到错误窗口——命中后选中目标窗口以触发 Space 切换 (#198)

## [v1.0.23] - 2026-04-25

### English
- Add ESP32 BLE companion device — port mascot animations to a real desk pet (#131)
- Make auto-approve tools configurable in Settings; default no longer auto-approves `ExitPlanMode` so plan-mode exit prompts an approval dialog (#126)
- Fix TraeCli YAML hook injection corruption on mixed indentation; preserve user comments via surgical merge (#122)
- Respect `$CODEX_HOME` in codex auto-config (local + ssh) (#129)
- Add WorkBuddy bundle ID for one-click jump from CodeIsland (#130)
- Fix remote SSH sessions being force-flipped to idle on local timeout (#121)
- Fix Ghostty click-to-jump no-op via System Events Accessibility fallback (#84)
- Fix Terminal.app: minimized window not raising + multi-tab clicks all jumping to same tab (root cause: AppleScript `tty` variable shadowed Terminal.app's tab `tty` property) (#124)
- Add configurable cwd-substring blocklist for hook events — filter out background plugins like claude-mem (#125)
- Add webhook forwarding for hook events to external HTTP endpoints — pipe agent activity into DingTalk / Lark / Slack receivers (#115)
- Add minimum Kiro CLI support — install hooks into `~/.kiro/agents/codeisland.json` (launch with `kiro --agent codeisland`) (#127)

### 中文
- 新增 ESP32 BLE 桌面伴侣设备——把吉祥物动画移植到实体小屏 (#131)
- "自动批准工具"可在设置里逐项配置，默认不再自动批准 `ExitPlanMode`，退出 plan 模式会弹审批 (#126)
- 修复 TraeCli YAML 在混合缩进下 hook 注入损坏的问题，并通过 surgical 合并保留用户注释 (#122)
- codex 自动配置遵循 `$CODEX_HOME`（本地和 ssh 都生效）(#129)
- 新增 WorkBuddy 一键跳转 (#130)
- 修复远程 SSH 任务被本地 timeout 误判完成 (#121)
- 修复 Ghostty 点击灵动岛无反应——加 System Events Accessibility 兜底 (#84)
- 修复 Terminal.app 最小化无法打开 + 多终端点哪个都跳同一 tab（真 root cause：AppleScript 局部变量 `tty` 跟 tab property `tty` 同名导致 Strategy 1 静默失效）(#124)
- 设置里新增"忽略指定路径的 Hook"——按子串过滤 claude-mem 等后台插件触发的事件 (#125)
- 设置里新增"Webhook 转发"——hook 事件以 JSON POST 到外部端点，方便对接钉钉/飞书/Slack (#115)
- 新增 Kiro CLI 最小可用支持——hooks 写到 `~/.kiro/agents/codeisland.json`，启动用 `kiro --agent codeisland` (#127)

## [v1.0.15] - 2026-04-07

### English
- Fix apps built with libghostty (e.g. Supacode) being misidentified as Ghostty (#27)
- Fix DMG release missing app icon by pre-building icns with all sizes
- Fix settings window opaque sidebar in .app bundle (add toolbar for translucent effect)
- Build universal binary (arm64 + x86_64) for DMG releases
- Use root Info.plist for DMG builds to include all required fields

### 中文
- 修复基于 libghostty 构建的应用（如 Supacode）被误识别为 Ghostty 的问题 (#27)
- 修复 DMG 发行版缺少应用图标的问题（预置完整尺寸 icns）
- 修复 .app 版本设置窗口侧边栏不透明的问题（添加 toolbar 实现毛玻璃效果）
- DMG 发行版改为 universal binary（arm64 + x86_64）
- DMG 构建使用完整 Info.plist，包含所有必要字段

## [v1.0.8] - 2026-04-07

### English
- Add GitHub Copilot CLI support as the 9th AI tool
- Allow horizontal drag of panel along the menu bar (Settings → General)
- Horizontal-only drag with no vertical jitter, 5px threshold to prevent accidental drag
- Reset panel to center when drag toggle is turned off
- Update mascot gif backgrounds to white for better README readability

### 中文
- 新增 GitHub Copilot CLI 支持（第 9 个 AI 工具）
- 允许沿菜单栏水平拖动面板（设置 → 通用）
- 仅水平拖动无垂直抖动，5px 阈值防误触
- 关闭拖动开关时面板自动归位居中
- 更新吉祥物 gif 为白色背景，提升 README 可读性

## [v1.0.7] - 2026-04-07

### English
- Add Homebrew Cask distribution support (`brew install --cask codeisland`)
- Add in-app auto-update: download, install and relaunch without leaving the app
- Add "Check for Updates" button in Settings → About
- Detect Homebrew installs and suggest `brew upgrade` instead of auto-update
- Add GitHub Actions CI for automated release builds
- Auto-approve safe internal tools (TaskCreate, TaskUpdate, etc.) to prevent hook blocking
- Fix compact bar showing project name and tool status from different sessions
- Fix restored sessions incorrectly shown as active when CLI process is idle
- Hide project name in tool status area when no tool is running

### 中文
- 新增 Homebrew Cask 分发支持（`brew install --cask codeisland`）
- 新增 App 内自动更新：下载、安装并重启，无需离开应用
- 设置 → 关于页面新增"检查更新"按钮
- 检测 Homebrew 安装并建议使用 `brew upgrade` 更新
- 新增 GitHub Actions CI 自动构建发布
- 自动放行安全内部工具（TaskCreate、TaskUpdate 等），防止 hook 阻塞
- 修复紧凑栏项目名和工具状态来自不同会话的问题
- 修复恢复的会话在 CLI 空闲时仍显示为活跃状态
- 修复无工具运行时仍显示项目名的问题

## [v1.0.6] - 2026-04-07

### English
- Show Claude and Codex session titles in the panel
- New idle state UI with hover interaction on the notch
- Add shimmer animation when AI is thinking
- Extend animation speed slider to 0% to freeze mascot animations
- Add Codex PreToolUse/PostToolUse hook events for tool status display
- Auto-configure codex_hooks=true in ~/.codex/config.toml
- Add IDE terminal detection for smarter notification suppress
- Add cmux terminal support
- Fix user messages rendered as markdown instead of plain text
- Add processing timeout fallback: reset to idle after 60s with no tool
- Fix idle mascot not aligned with the most recently active CLI

### 中文
- Claude 和 Codex 会话现在在面板中显示标题
- 新增空闲状态 UI，支持刘海区域悬停交互
- AI 思考时显示闪烁动画效果
- 动画速度滑块可调至 0% 以冻结吉祥物动画
- 新增 Codex PreToolUse/PostToolUse hook 事件，显示工具状态
- 自动配置 ~/.codex/config.toml 中的 codex_hooks=true
- 新增 IDE 终端检测，更智能的通知抑制
- 新增 cmux 终端支持
- 修复用户消息被渲染为 markdown 而非纯文本
- 增加处理超时回退：60 秒无工具调用后重置为空闲
- 修复空闲吉祥物未对齐最近活跃的 CLI

## [v1.0.5] - 2026-04-06

### English
- Smart suppress: only suppress notifications when looking at the specific session tab
- Support iTerm2, Ghostty, Terminal.app, WezTerm, kitty, and tmux tab detection
- Fix Codex Desktop not discovered due to case-sensitive path matching
- Fix npm/Homebrew Codex not discovered
- Fix OpenCode "Always allow" not persisting
- Fix model badge not showing
- Fix session short ID collision
- Fix bridge binary replacement drop window
- Fix hook script not updating for existing users
- Fix concurrent sessions in same repo incorrectly merged

### 中文
- 智能抑制：只有当你正在看该会话的标签页时才抑制通知
- 支持 iTerm2、Ghostty、Terminal.app、WezTerm、kitty、tmux 标签页检测
- 修复 Codex Desktop 因路径大小写不匹配无法发现
- 修复 npm/Homebrew 安装的 Codex 无法发现
- 修复 OpenCode "始终允许"没有持久化
- 修复 model 标签不显示
- 修复会话短 ID 冲突
- 修复 bridge 二进制替换存在时间窗口
- 修复已安装用户的 hook 脚本不会更新
- 修复同 repo 并发会话被错误合并

## [v1.0.4] - 2026-04-06

### English
- Fix OpenCode socket deadlock
- Fix stuck session states
- Fix AskUserQuestion parsing
- Fix double-click on outside click
- Performance: cache status/primarySource/activeSessionCount, reduce observation polling
- UI: smooth hover animations, panel collapse delay, entrance transitions

### 中文
- 修复 OpenCode socket 死锁
- 修复会话状态卡住
- 修复 AskUserQuestion 解析
- 修复外部点击双击问题
- 性能优化：缓存状态属性，减少轮询频率
- UI：平滑悬停动画，面板折叠延迟，入场过渡动画

## [v1.0.3] - 2026-04-06

### English
- Update checker: auto-check on launch + manual check
- Per-CLI hook toggles
- Boot sound: 8-bit startup jingle
- Behavior animations: animated previews for each setting
- Fix release build crash, OpenCode plugin install, hook fallback socket path

### 中文
- 更新检查器：启动时自动检查 + 手动检查
- 按 CLI 独立开关 hooks
- 启动音效：8-bit 开机音
- 行为动画：每个设置项的动画预览
- 修复发布版本崩溃、OpenCode 插件安装、hook socket 路径回退

## [v1.0.1] - 2026-04-06

### English
- Fix release build crash on Mascots/Hooks pages
- Fix OpenCode plugin installation in release builds
- Fix hook script fallback socket path
- Remove redundant page titles in settings

### 中文
- 修复吉祥物和 Hooks 设置页崩溃
- 修复发布版本中 OpenCode 插件安装
- 修复 hook 脚本 socket 路径回退
- 移除设置中多余的页面标题

## [v1.0.0] - 2026-04-06

### English
- Initial release

### 中文
- 初始发布
