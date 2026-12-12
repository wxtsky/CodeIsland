// CodeIsland pi extension
// version: v8

/**
 * @fileoverview CodeIsland Integration Extension.
 *
 * Bridges the running pi session to the CodeIsland macOS floating-window app
 * (https://github.com/wxtsky/CodeIsland) by forwarding lifecycle events over
 * the Unix domain socket CodeIsland listens on.
 *
 * Architecture:
 *   pi (this extension)  ──→  /tmp/codeisland-{uid}.sock  ──→  CodeIsland.app
 *
 * The extension is a socket CLIENT — no server is started. If CodeIsland is not
 * running the socket does not exist and all send calls fail silently. Nothing
 * is sent to a socket this user does not own (`socketIsOwnedByUser`).
 * `CODEISLAND_SOCKET_PATH` overrides the socket path, as it does for the app.
 *
 * Subagent children (pi-subagents):
 *   A background child runs as a pi session of its own inside a detached
 *   runner that loads this same extension, with the spawning session's id in
 *   PI_SUBAGENT_PARENT_SESSION. Its payloads carry `_parent_session_id` (the
 *   parent's CodeIsland session id) and `agent_type`, so CodeIsland can fold
 *   the child into the parent's card or hide it (Agent Sub-Sessions), and
 *   never rings the completion sound for a child's turn — only the parent's.
 *
 * Event mapping:
 *   session_start          →  SessionStart
 *   session_shutdown       →  SessionEnd
 *   before_agent_start     →  UserPromptSubmit
 *   tool_call              →  PreToolUse  (or PermissionRequest for dangerous bash)
 *   tool_result            →  PostToolUse
 *   agent_settled          →  Stop, or StopFailure for a failed turn  (agent_end on a pi before 0.80.4)
 *   session_before_compact →  PreCompact
 *   session_compact        →  PostCompact
 *
 * Turn end (#386):
 *   `agent_end` ends one run, not the turn: a retry, error recovery,
 *   compaction, a queued message or a subagent's result can start another
 *   run after it. pi 0.80.4+ emits `agent_settled` once none is left, and the
 *   turn's Stop goes out there, with its latest reply. A turn the user
 *   aborted (Esc) is sent with `stop_reason: "interrupted"`, which CodeIsland
 *   ends without the completion chime.
 *
 * Failed turn (#404):
 *   A turn whose last run ended on an error rather than a reply (a provider
 *   error, an overloaded or unknown model, a failed login, retries run out)
 *   is sent as a StopFailure carrying pi's reason, as Claude Code reports one:
 *   CodeIsland rings its error sound and marks the card, instead of "done".
 *
 * Permission handling:
 *   Dangerous bash commands (`rm -rf`, `sudo`, `chmod 777`) are intercepted and
 *   sent as a blocking PermissionRequest via the codeisland-bridge binary. The
 *   extension waits for CodeIsland's decision and returns allow/block accordingly.
 *
 *   On allow, it records the toolCallId on globalThis.__codeislandAllowedToolCalls
 *   so a co-installed permission-gate.ts can skip its terminal Yes/No dialog
 *   (avoids double confirmation). On timeout / unreachable CodeIsland, no marker
 *   is set and permission-gate remains the fallback prompt.
 *
 *   Note: pi runs every extension tool_call handler; only `{ block: true }` short-
 *   circuits. An island allow alone does not disable permission-gate — the marker
 *   is the coordination point. See companion skip check in permission-gate.ts.
 *
 * Questions (@juicesharp/rpiv-ask-user-question):
 *   That package opens its questionnaire as a terminal dialog. It also emits
 *   `rpiv:ask-user:prompt` on the extension event bus and takes an answer back
 *   on `rpiv:ask-user:answer`, so this extension mirrors the questionnaire into
 *   CodeIsland's question card and answers it there. The terminal dialog stays
 *   as the fallback: Skip, an unreachable CodeIsland, an RPC host's own dialogs
 *   or an answer rpiv refuses all leave the question to it. Only the documented
 *   event names are used, so pi without the package is unaffected. The card
 *   carries choices and typed answers; option previews, notes and partial
 *   submission stay in the terminal.
 *
 * Installation:
 *   Drop this file in ~/.pi/agent/extensions/ — it is auto-discovered.
 *   Step Code, StepFun's agent built on pi, loads it from
 *   ~/.stepcode/agent/extensions/; CodeIsland writes that copy with SOURCE
 *   set to "stepfun".
 *
 * Requirements:
 *   - CodeIsland.app running on the same machine
 */

import { execFile, execFileSync } from "node:child_process";
import { existsSync, lstatSync } from "node:fs";
import { connect } from "node:net";
import { homedir } from "node:os";
import { getuid } from "node:process";
import type { AssistantMessage } from "@earendil-works/pi-ai";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

/**
 * The source CodeIsland files these sessions under. CodeIsland installs this
 * file for Step Code with this one line rewritten to "stepfun"
 * (ConfigInstaller.stepCodeExtensionSource), so it must stay a single line.
 */
const SOURCE = "pi";

// ── Socket / bridge constants ─────────────────────────────────────────────────

/** Unix socket path CodeIsland listens on (user-scoped). */
const userId = getuid?.() ?? 0;
const SOCKET_PATH =
  process.env.CODEISLAND_SOCKET_PATH || `/tmp/codeisland-${userId}.sock`;

/**
 * Whether the socket at `path` is one this user owns. The default path is a
 * predictable name in /tmp, where any user can create a socket first: theirs
 * would be sent every event and could answer a permission request. `lstat`,
 * not `stat`: a symlink, even to our own socket, stays its owner's to repoint,
 * while a socket of ours in sticky /tmp is ours alone to remove.
 *
 * Exported for tests, which pass their own `lstat` and `uid`.
 */
export function socketIsOwnedByUser(
  path: string,
  lstat: (path: string) => { isSocket(): boolean; uid: number } = lstatSync,
  uid: number | undefined = getuid?.(),
): boolean {
  if (uid === undefined) return false;
  try {
    const stat = lstat(path);
    return stat.isSocket() && stat.uid === uid;
  } catch {
    return false;
  }
}

/**
 * Bridge binary path. Used for blocking permission requests because Node's
 * half-close (`sock.end()`) causes NWConnection to close before the response
 * arrives on macOS; the bridge uses POSIX `shutdown(SHUT_WR)` which works.
 * `$HOME` first, as Node's `homedir()` reads it: Bun's ignores it, so the
 * extension's tests, which point HOME at a stand-in, ran the installed bridge.
 */
const BRIDGE_PATH = `${process.env.HOME || homedir()}/.codeisland/codeisland-bridge`;

/** Environment variable keys forwarded to CodeIsland for terminal detection. */
const ENV_KEYS = [
  "TERM_PROGRAM",
  "ITERM_SESSION_ID",
  "TERM_SESSION_ID",
  "TMUX",
  "TMUX_PANE",
  "KITTY_WINDOW_ID",
  "KITTY_LISTEN_ON",
  "CMUX_SURFACE_ID",
  "CMUX_WORKSPACE_ID",
  "ZELLIJ_PANE_ID",
  "ZELLIJ_SESSION_NAME",
  "WEZTERM_PANE",
  "HERDR_ENV",
  "HERDR_PANE_ID",
  "HERDR_SOCKET_PATH",
  "HERDR_BIN_PATH",
  "HC_TERMINAL_ID",
  "HC_TERMINAL_SOCKET",
  "__CFBundleIdentifier",
] as const;

// ── Dangerous bash patterns (mirrors permission-gate.ts) ──────────────────────

const DANGEROUS_PATTERNS: RegExp[] = [
  /\brm\s+(-rf?|--recursive)/i,
  /\bsudo\b/i,
  /\b(chmod|chown)\b.*777/i,
];

function isDangerous(command: string): boolean {
  return DANGEROUS_PATTERNS.some((p) => p.test(command));
}

// ── Environment / TTY helpers ─────────────────────────────────────────────────

/** Collects relevant terminal environment variables. */
function collectEnv(): Record<string, string> {
  const env: Record<string, string> = {};
  for (const key of ENV_KEYS) {
    if (process.env[key]) env[key] = process.env[key]!;
  }
  return env;
}

function herdrMetadata(env: Record<string, string>): Record<string, string> {
  const out: Record<string, string> = {};
  const pane = env.HERDR_PANE_ID?.trim();
  const socket = env.HERDR_SOCKET_PATH?.trim();
  if (env.HERDR_ENV === "1" && pane && socket) {
    out._herdr_pane_id = pane;
    out._herdr_socket_path = socket;
    const binary = env.HERDR_BIN_PATH?.trim();
    if (binary) out._herdr_bin_path = binary;
  }
  const hcTerminal = env.HC_TERMINAL_ID?.trim();
  const hcSocket = env.HC_TERMINAL_SOCKET?.trim();
  if (hcTerminal && hcSocket) {
    out._hc_terminal_id = hcTerminal;
    out._hc_terminal_socket = hcSocket;
  }
  return out;
}

// ── Subagent children (pi-subagents) ─────────────────────────────────────────

/**
 * The spawning session's pi id when this session is a pi-subagents child.
 *
 * pi-subagents runs a background child as a pi session of its own inside a
 * detached runner, which carries the parent's `getSessionId()` in
 * PI_SUBAGENT_PARENT_SESSION (published for extensions such as
 * pi-permission-system). Every child the runner hosts shares that value, so
 * it is read once, when the extension starts for the child's session.
 */
export function subagentParentSessionId(
  env: Record<string, string | undefined> = process.env,
): string | undefined {
  const parent = env.PI_SUBAGENT_PARENT_SESSION?.trim();
  return parent ? parent : undefined;
}

/** Fallback `agent_type` for a child whose agent name is unknown. */
const DEFAULT_SUBAGENT_TYPE = "subagent";

/**
 * The agent a pi-subagents child runs, from the `<active_agent name="…"/>`
 * tag pi-subagents puts at the top of the child's system prompt.
 */
export function subagentAgentName(systemPrompt: unknown): string | undefined {
  if (typeof systemPrompt !== "string") return undefined;
  const match = /<active_agent name="([^"<>]{1,80})"\s*\/>/.exec(systemPrompt);
  const name = match?.[1]
    ?.replace(/&quot;/g, '"')
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&amp;/g, "&")
    .trim();
  return name ? name : undefined;
}

/**
 * Walks the process tree upward to find the controlling TTY.
 * Cached at startup — pi's TTY does not change during a session.
 */
function detectTty(): string | null {
  try {
    let pid = process.pid;
    for (let i = 0; i < 8; i++) {
      const out = execFileSync("ps", ["-o", "tty=,ppid=", "-p", String(pid)], {
        timeout: 1000,
      })
        .toString()
        .trim();
      const [tty, ppidStr] = out.split(/\s+/);
      if (tty && tty !== "??" && tty !== "?") {
        return tty.startsWith("/dev/") ? tty : `/dev/${tty}`;
      }
      const ppid = parseInt(ppidStr ?? "0", 10);
      if (!ppid || ppid <= 1) break;
      pid = ppid;
    }
  } catch {}
  return null;
}

// ── Socket communication ──────────────────────────────────────────────────────

/**
 * Sends a JSON payload to the CodeIsland socket (fire-and-forget).
 * Returns `false` silently when CodeIsland is not running.
 *
 * @param payload - Event object to serialise and send.
 * @returns `true` on successful delivery, `false` otherwise.
 */
function sendToSocket(payload: object): Promise<boolean> {
  return new Promise((resolve) => {
    if (!socketIsOwnedByUser(SOCKET_PATH)) {
      resolve(false);
      return;
    }
    try {
      const sock = connect({ path: SOCKET_PATH }, () => {
        sock.write(JSON.stringify(payload));
        sock.end();
        resolve(true);
      });
      sock.on("error", () => resolve(false));
      sock.setTimeout(3_000, () => {
        sock.destroy();
        resolve(false);
      });
    } catch {
      resolve(false);
    }
  });
}

/**
 * Sends a JSON payload via the bridge binary and waits for CodeIsland's response.
 * Used for blocking permission/question requests.
 *
 * @param payload    - Blocking request object.
 * @param timeoutMs  - Maximum wait time in milliseconds (default 30 s).
 * @returns Parsed response JSON, or `null` on error / timeout.
 */
function sendAndWaitResponse(
  payload: object,
  timeoutMs = 30_000,
): Promise<Record<string, unknown> | null> {
  return sendAndWaitResponseCancellable(payload, timeoutMs).promise;
}

/**
 * Same as {@link sendAndWaitResponse} but exposes a `cancel()` that kills the
 * bridge child, so the island's card goes when the questionnaire is answered
 * or closed on the terminal side.
 *
 * @returns The response promise, and a cancel that resolves it with `null`.
 */
function sendAndWaitResponseCancellable(
  payload: object,
  timeoutMs = 30_000,
): { promise: Promise<Record<string, unknown> | null>; cancel: () => void } {
  let resolveResponse!: (value: Record<string, unknown> | null) => void;
  const promise = new Promise<Record<string, unknown> | null>((resolve) => {
    resolveResponse = resolve;
  });
  let settled = false;
  let child: ReturnType<typeof execFile> | undefined;

  const settle = (value: Record<string, unknown> | null) => {
    if (settled) return;
    settled = true;
    resolveResponse(value);
  };

  if (!existsSync(BRIDGE_PATH) || !socketIsOwnedByUser(SOCKET_PATH)) {
    settle(null);
    return { promise, cancel: () => {} };
  }

  try {
    child = execFile(
      BRIDGE_PATH,
      [],
      { timeout: timeoutMs, maxBuffer: 1_048_576 },
      (error, stdout) => {
        if (error) {
          settle(null);
          return;
        }
        try {
          settle(JSON.parse(stdout));
        } catch {
          settle(null);
        }
      },
    );
    child.stdin!.write(JSON.stringify(payload));
    child.stdin!.end();
  } catch {
    settle(null);
  }

  return {
    promise,
    cancel: () => {
      if (child && child.pid) {
        try {
          child.kill("SIGKILL");
        } catch {
          // already gone
        }
      }
      settle(null);
    },
  };
}

// ── ask_user_question (@juicesharp/rpiv-ask-user-question) ────────────────────

/**
 * Event channels of @juicesharp/rpiv-ask-user-question. Its stability policy
 * keeps channel names immutable and payloads append-only, so the names and the
 * fields read below stay valid without importing the package (it is optional —
 * pi without it must load this extension unchanged).
 */
const RPIV_ASK_PROMPT_EVENT = "rpiv:ask-user:prompt";
const RPIV_ASK_ANSWER_EVENT = "rpiv:ask-user:answer";
const RPIV_ASK_ANSWER_RESULT_EVENT = "rpiv:ask-user:answer-result";
const RPIV_ASK_BLOCKED_EVENT = "rpiv:ask-user:blocked";

/** One option of a questionnaire, as `rpiv:ask-user:prompt` carries it. */
export type RpivAskOption = {
  label: string;
  description?: string;
  /** The prompt event names rich previews but withholds their content. */
  hasPreview?: boolean;
};

/** One question of a questionnaire, as `rpiv:ask-user:prompt` carries it. */
export type RpivAskQuestion = {
  question: string;
  header?: string;
  multiSelect?: boolean;
  options: RpivAskOption[];
};

/** One entry of `rpiv:ask-user:answer`. */
export type RpivAskAnswerEntry = {
  questionIndex: number;
  optionIndexes?: number[];
  text?: string;
};

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

/**
 * The questions of an `rpiv:ask-user:prompt` payload, or `[]` when the payload
 * is not one. Defensive: the package validates its own input, but this listener
 * shares a bus with every other extension.
 */
export function rpivAskQuestions(payload: unknown): RpivAskQuestion[] {
  if (!isRecord(payload) || !Array.isArray(payload.questions)) return [];
  const questions: RpivAskQuestion[] = [];
  for (const raw of payload.questions) {
    if (!isRecord(raw) || typeof raw.question !== "string" || raw.question.length === 0) return [];
    if (!Array.isArray(raw.options) || raw.options.length === 0) return [];
    const options: RpivAskOption[] = [];
    for (const rawOption of raw.options) {
      if (!isRecord(rawOption) || typeof rawOption.label !== "string" || rawOption.label.length === 0) {
        return [];
      }
      options.push({
        label: rawOption.label,
        ...(typeof rawOption.description === "string" ? { description: rawOption.description } : {}),
        ...(rawOption.hasPreview === true ? { hasPreview: true } : {}),
      });
    }
    questions.push({
      question: raw.question,
      ...(typeof raw.header === "string" && raw.header.length > 0 ? { header: raw.header } : {}),
      multiSelect: raw.multiSelect === true,
      options,
    });
  }
  return questions;
}

/**
 * The `answers` keys CodeIsland derives from these questions: each question's
 * text, and `_2`, `_3`… for a repeated one. Mirrors the app's
 * `handleAskUserQuestion`, which keys Claude-style answers by question text.
 */
export function askUserQuestionAnswerKeys(questions: readonly RpivAskQuestion[]): string[] {
  const used = new Set<string>();
  return questions.map(({ question }) => {
    let key = question;
    if (used.has(key)) {
      let suffix = 2;
      while (used.has(`${question}_${suffix}`)) suffix += 1;
      key = `${question}_${suffix}`;
    }
    used.add(key);
    return key;
  });
}

/** Maps a questionnaire onto the Claude-style `AskUserQuestion` input CodeIsland reads. */
export function mapAskQuestionsToCodeIsland(questions: readonly RpivAskQuestion[]) {
  return questions.map((question) => ({
    question: question.question,
    ...(question.header ? { header: question.header } : {}),
    multiSelect: question.multiSelect === true,
    options: question.options.map((option) => ({
      label: option.label,
      // An empty description is kept as an empty one: CodeIsland pairs
      // descriptions to options by position, so dropping one shifts the rest.
      ...(typeof option.description === "string" ? { description: option.description } : {}),
    })),
  }));
}

export type CodeIslandAskOutcome =
  | { kind: "unavailable" }
  | { kind: "denied" }
  | {
      kind: "answered";
      answers: Record<string, unknown>;
      answerDetails: Record<string, unknown>;
    };

const isValidAnswerValue = (value: unknown): boolean => {
  if (typeof value === "string") return value.length > 0;
  return Array.isArray(value) && value.length > 0
    && value.every((item) => typeof item === "string" && item.length > 0);
};

/**
 * Reads CodeIsland's reply to an AskUserQuestion PermissionRequest. `deny` is
 * the card's Skip; `unavailable` is any reply that decides nothing — CodeIsland
 * not running, the hook gone, or a request the app drained.
 */
export function classifyCodeIslandAskResponse(
  response: Record<string, unknown> | null,
  expectedAnswerKeys?: readonly string[],
): CodeIslandAskOutcome {
  if (response === null) return { kind: "unavailable" };
  const decision = (response.hookSpecificOutput as Record<string, unknown> | undefined)
    ?.decision as Record<string, unknown> | undefined;
  if (decision?.behavior === "deny") return { kind: "denied" };
  if (decision?.behavior !== "allow") return { kind: "unavailable" };

  const updatedInput = decision.updatedInput;
  if (!isRecord(updatedInput) || !isRecord(updatedInput.answers)) {
    return { kind: "unavailable" };
  }
  const answers = updatedInput.answers;
  const keys = expectedAnswerKeys ?? Object.keys(answers);
  if (keys.length === 0 || keys.some((key) => !isValidAnswerValue(answers[key]))) {
    return { kind: "unavailable" };
  }
  return {
    kind: "answered",
    answers,
    answerDetails: isRecord(updatedInput._codeislandAnswerDetails)
      ? updatedInput._codeislandAnswerDetails
      : {},
  };
}

/**
 * One question's picked labels and typed text. CodeIsland sends both structured
 * (`_codeislandAnswerDetails`, pi only) and a display string; an older app sends
 * only the string, which is read back against the authored labels.
 */
function islandAnswerPiece(
  value: unknown,
  details: unknown,
  labels: readonly string[],
): { selected: string[]; custom?: string } | null {
  let selected: string[] = [];
  let custom: string | undefined;
  const structured = isRecord(details)
    && (Array.isArray(details.selectedOptions) || typeof details.customInput === "string");

  if (structured) {
    if (Array.isArray(details.selectedOptions)) {
      selected = details.selectedOptions.filter(
        (label): label is string => typeof label === "string" && label.length > 0,
      );
    }
    if (typeof details.customInput === "string") custom = details.customInput;
  } else if (Array.isArray(value)) {
    const values = value.filter((item): item is string => typeof item === "string" && item.length > 0);
    selected = values.filter((item) => labels.includes(item));
    const extras = values.filter((item) => !labels.includes(item));
    if (extras.length > 0) custom = extras.join("\n");
  } else if (typeof value === "string" && value.length > 0) {
    if (labels.includes(value)) selected = [value];
    else custom = value;
  } else {
    return null;
  }

  const trimmed = custom?.trim();
  return { selected, ...(trimmed ? { custom: trimmed } : {}) };
}

/**
 * CodeIsland's answer map → the entries `rpiv:ask-user:answer` takes, or `null`
 * when the answers are not a complete, valid set for these questions. The
 * package re-validates; `null` keeps us from sending one it would refuse.
 */
export function buildAskUserAnswerEntries(
  questions: readonly RpivAskQuestion[],
  answerKeys: readonly string[],
  answers: Record<string, unknown>,
  answerDetails: Record<string, unknown>,
): RpivAskAnswerEntry[] | null {
  const entries: RpivAskAnswerEntry[] = [];
  for (let index = 0; index < questions.length; index += 1) {
    const question = questions[index]!;
    const answerKey = answerKeys[index]!;
    const labels = question.options.map((option) => option.label);
    const piece = islandAnswerPiece(answers[answerKey], answerDetails[answerKey], labels);
    if (!piece) return null;

    const optionIndexes: number[] = [];
    for (const label of piece.selected) {
      const optionIndex = labels.indexOf(label);
      if (optionIndex < 0) return null;
      if (!optionIndexes.includes(optionIndex)) optionIndexes.push(optionIndex);
    }

    if (question.multiSelect === true) {
      if (optionIndexes.length === 0 && piece.custom === undefined) return null;
      entries.push({
        questionIndex: index,
        ...(optionIndexes.length > 0 ? { optionIndexes } : {}),
        ...(piece.custom !== undefined ? { text: piece.custom } : {}),
      });
      continue;
    }

    if (optionIndexes.length === 1 && piece.custom === undefined) {
      entries.push({ questionIndex: index, optionIndexes });
    } else if (optionIndexes.length === 0 && piece.custom !== undefined) {
      entries.push({ questionIndex: index, text: piece.custom });
    } else {
      return null;
    }
  }
  return entries;
}

/**
 * Builds the base fields required on every CodeIsland event payload.
 *
 * @param sessionId - Pi session UUID (prefixed with `"pi-"`).
 * @param cwd       - Current working directory.
 * @param extra     - Event-specific fields merged into the base.
 * @returns Complete event payload ready for `sendToSocket`.
 */
function base(
  sessionId: string,
  cwd: string,
  extra: Record<string, unknown>,
  tty: string | null,
): Record<string, unknown> {
  const env = collectEnv();
  return {
    session_id: `pi-${sessionId}`,
    _source: SOURCE,
    _ppid: process.pid,
    _env: env,
    ...herdrMetadata(env),
    _tty: tty,
    _server_port: 0,
    cwd,
    ...extra,
  };
}

/** Capitalises the first character of a tool name for display. */
function displayToolName(name: string): string {
  // rpiv-ask-user-question's tool reads as one word in the island's cards.
  if (name === "ask_user_question") return "AskUserQuestion";
  return name.charAt(0).toUpperCase() + name.slice(1);
}

/** The last assistant message in an event.messages array. */
function lastAssistant(
  messages: readonly unknown[],
): AssistantMessage | undefined {
  return messages
    .filter(
      (m): m is AssistantMessage =>
        !!m &&
        typeof m === "object" &&
        (m as { role?: string }).role === "assistant",
    )
    .at(-1);
}

/** Extracts plain text from the last assistant message in an event.messages array. */
function extractLastAssistantText(
  messages: readonly unknown[],
): string {
  const content = lastAssistant(messages)?.content;
  if (!Array.isArray(content)) return "";
  return content
    .filter((c): c is { type: "text"; text: string } => c?.type === "text")
    .map((c) => c.text)
    .join("")
    .trim();
}

/**
 * Why a run ended on an error instead of a reply, or undefined when it did
 * not (#404). pi ends a run whose request failed — a provider error, an
 * overloaded or unknown model, a failed login, its retries run out — on an
 * assistant message with `stopReason: "error"` and the reason in its
 * `errorMessage`; empty when it gave none.
 */
export function runFailure(messages: readonly unknown[]): string | undefined {
  const last = lastAssistant(messages);
  if (last?.stopReason !== "error") return undefined;
  return typeof last.errorMessage === "string" ? last.errorMessage.trim() : "";
}

// ── Extension ─────────────────────────────────────────────────────────────────

export default function codeislandExtension(pi: ExtensionAPI) {
  /** TTY path detected once at startup. */
  const tty = detectTty();

  /** Set when this pi session is a pi-subagents child (#378). */
  const parentSessionId = subagentParentSessionId();
  /** The child's agent, learned from its first prompt's system prompt. */
  let subagentType = DEFAULT_SUBAGENT_TYPE;

  /**
   * This pi's inter-extension event bus. Every pi with the questionnaire
   * package has one, but the extension loads on older builds too; the bus is
   * only used when both listeners and emit are there.
   */
  const eventBus = (
    pi as {
      events?: {
        on?: (channel: string, handler: (data: unknown) => void) => () => void;
        emit?: (channel: string, data: unknown) => void;
      };
    }
  ).events;
  const emitEvent = (channel: string, data: unknown): void => {
    eventBus?.emit?.(channel, data);
  };

  /**
   * Session IDs for which a blocking PermissionRequest is currently in flight.
   * Non-lifecycle events for these sessions are suppressed to prevent CodeIsland's
   * "answered externally" heuristic from auto-denying while the card is visible.
   */
  const pendingPermissionSessions = new Set<string>();
  /** Sessions for which CodeIsland has already received SessionStart. */
  const startedSessions = new Set<string>();

  /**
   * Whether this pi emits `agent_settled` (0.80.4+), where a turn's Stop goes
   * out (#386). The extension API has no version to read; registerEntryRenderer
   * arrived in the same release, so its presence marks a pi that settles. An
   * older pi never settles and its turn ends at `agent_end`, as before. One
   * that settles without it is caught at its first `agent_settled`.
   */
  let settles =
    typeof (pi as { registerEntryRenderer?: unknown }).registerEntryRenderer === "function";
  /**
   * A turn `agent_settled` has yet to end, per session: its latest reply, and
   * whether its last run was aborted.
   */
  const unsettledTurns = new Map<string, { reply: string; aborted: boolean }>();

  /**
   * The session this extension instance runs for, as its handlers last saw it.
   * The questionnaire's event bus carries no context of its own, and a bridge
   * request needs the session id and cwd to reach the right card.
   */
  let sessionContext:
    | { sessionId: string; cwd: string; mode: string }
    | undefined;

  function rememberContext(ctx: {
    cwd?: string;
    mode?: string;
    sessionManager?: { getSessionId?: () => string };
  }): void {
    const sessionId = ctx.sessionManager?.getSessionId?.();
    if (!sessionId) return;
    sessionContext = {
      sessionId,
      cwd: ctx.cwd ?? sessionContext?.cwd ?? "",
      mode: ctx.mode ?? sessionContext?.mode ?? "tui",
    };
  }

  /**
   * Questionnaires forwarded to CodeIsland and still waiting, by tool call id.
   * A questionnaire closed in the terminal cancels its bridge, which drops the
   * card: the hook going is how CodeIsland knows nobody is waiting on it.
   */
  const pendingAskBridges = new Map<string, { sessionId: string; cancel: () => void }>();
  /** Per session, how many of those are in flight. */
  const pendingAskSessions = new Map<string, number>();
  /** The questionnaire bus subscriptions, dropped with the session. */
  const unsubscribeAskEvents: Array<() => void> = [];

  /** Whether the user, not the agent, is what this session waits on. */
  function waitingOnHuman(sid: string): boolean {
    return pendingPermissionSessions.has(sid) || (pendingAskSessions.get(sid) ?? 0) > 0;
  }

  function beginAsk(sid: string): void {
    pendingAskSessions.set(sid, (pendingAskSessions.get(sid) ?? 0) + 1);
  }

  function endAsk(sid: string): void {
    const remaining = (pendingAskSessions.get(sid) ?? 1) - 1;
    if (remaining > 0) pendingAskSessions.set(sid, remaining);
    else pendingAskSessions.delete(sid);
  }

  /**
   * An event payload for this pi session. A pi-subagents child also names its
   * parent's CodeIsland session and its agent, so CodeIsland treats its turns
   * as part of the parent's (#378).
   */
  function payload(
    sessionId: string,
    cwd: string,
    extra: Record<string, unknown>,
  ): Record<string, unknown> {
    return base(sessionId, cwd, {
      ...(parentSessionId
        ? { _parent_session_id: `pi-${parentSessionId}`, agent_type: subagentType }
        : {}),
      ...extra,
    }, tty);
  }

  async function ensureSessionStarted(sessionId: string, cwd: string): Promise<void> {
    const sid = `pi-${sessionId}`;
    if (startedSessions.has(sid)) return;

    const sessionName = pi.getSessionName();
    await sendToSocket(
      payload(sessionId, cwd, {
        hook_event_name: "SessionStart",
        ...(sessionName ? { session_title: sessionName } : {}),
      }),
    );
    startedSessions.add(sid);
  }

  /**
   * Why the latest run of each session's turn failed, while it did (#404).
   * Only the turn's last run counts: a retry that recovers ends it well.
   */
  const failedRuns = new Map<string, string>();

  /**
   * Ends the session's turn. One whose last run failed ends as a StopFailure
   * carrying pi's reason, which CodeIsland rings and marks as an error the way
   * it does Claude Code's (#404); one the user aborted ends without the
   * completion chime.
   */
  async function sendStop(
    sessionId: string,
    cwd: string,
    reply: string,
    aborted: boolean,
  ): Promise<void> {
    const sid = `pi-${sessionId}`;
    const failure = failedRuns.get(sid);
    failedRuns.delete(sid);
    const sessionName = pi.getSessionName();
    if (failure !== undefined && !aborted) {
      await sendToSocket(
        payload(sessionId, cwd, {
          hook_event_name: "StopFailure",
          // What went wrong, where Claude Code's StopFailure puts it — not
          // an earlier reply, which would read as the turn's answer.
          last_assistant_message: failure || undefined,
          ...(sessionName ? { session_title: sessionName } : {}),
        }),
      );
      return;
    }
    await sendToSocket(
      payload(sessionId, cwd, {
        hook_event_name: "Stop",
        last_assistant_message: reply || undefined,
        ...(aborted ? { stop_reason: "interrupted" } : {}),
        ...(sessionName ? { session_title: sessionName } : {}),
      }),
    );
  }


  /**
   * Forwards an `ask` tool call to CodeIsland as an AskUserQuestion and waits
   * for the user's on-island answer (#244).
   *
   * @returns A block result carrying the answers when the user answered in
   *          CodeIsland, or `null` when the question should fall through to
   *          OMP's own TUI dialog (skipped, denied, or CodeIsland not running).
   */
  async function forwardAskToCodeIsland(
    event: { input: Record<string, unknown>; toolCallId: string },
    ctx: { cwd: string },
    sessionId: string,
    sid: string,
  ): Promise<{ block: true; reason: string } | null> {
    const rawQuestions = Array.isArray(event.input.questions)
      ? (event.input.questions as Array<Record<string, unknown>>)
      : [];
    if (rawQuestions.length === 0) return null;

    // Map OMP's ask schema → Claude-style AskUserQuestion input.
    const questions = rawQuestions.map((q) => {
      const options = Array.isArray(q.options)
        ? (q.options as Array<Record<string, unknown>>)
            .map((o) => ({
              label: typeof o.label === "string" ? o.label : "",
              ...(typeof o.description === "string"
                ? { description: o.description }
                : {}),
            }))
            .filter((o) => o.label.length > 0)
        : [];
      return {
        question: typeof q.question === "string" ? q.question : "Question",
        ...(typeof q.id === "string" && q.id ? { header: q.id } : {}),
        multiSelect: q.multi === true,
        options,
      };
    });

    // CodeIsland keys answers by question text, deduping repeats with `_2`,
    // `_3`… suffixes — reproduce that here so we can translate back to ids.
    const usedKeys = new Set<string>();
    const answerKeys = questions.map(({ question }) => {
      let key = question;
      if (usedKeys.has(key)) {
        let suffix = 2;
        while (usedKeys.has(`${question}_${suffix}`)) suffix += 1;
        key = `${question}_${suffix}`;
      }
      usedKeys.add(key);
      return key;
    });

    pendingPermissionSessions.add(sid);
    let response: Record<string, unknown> | null = null;
    try {
      response = await sendAndWaitResponse(
        payload(sessionId, ctx.cwd, {
          hook_event_name: "PermissionRequest",
          tool_name: "AskUserQuestion",
          tool_input: { questions },
          _pi_tool_call_id: event.toolCallId,
        }),
        86_400_000, // waiting on a human — same 24h budget as PermissionRequest hooks
      );
    } finally {
      pendingPermissionSessions.delete(sid);
    }

    const decision = (
      response?.hookSpecificOutput as Record<string, unknown> | undefined
    )?.decision as Record<string, unknown> | undefined;
    if (decision?.behavior !== "allow") return null;

    const updatedInput = decision.updatedInput as
      | Record<string, unknown>
      | undefined;
    const answers = (updatedInput?.answers ?? {}) as Record<string, unknown>;

    const lines = rawQuestions.map((q, i) => {
      const id = typeof q.id === "string" && q.id ? q.id : `q${i + 1}`;
      const value = answers[answerKeys[i]];
      const text = Array.isArray(value)
        ? value.map(String).join(", ")
        : typeof value === "string"
          ? value
          : "";
      return `${id}: ${text || "(no answer)"}`;
    });

    return {
      block: true,
      reason:
        "The user already answered these questions through the CodeIsland desktop app. " +
        "Their answers:\n" +
        lines.join("\n") +
        "\nDo not ask again — proceed using these answers.",
    };
  }

  // ── ask_user_question (@juicesharp/rpiv-ask-user-question) ────────────────

  /**
   * Waits for the user's answer on the island for one questionnaire, then
   * answers the package over its event bus. The terminal dialog stays open
   * meanwhile and wins whichever answer comes first; Skip, an unreachable
   * CodeIsland or an answer rpiv refuses leaves the question entirely to it.
   */
  async function bridgeRpivAskUserQuestion(event: unknown): Promise<void> {
    if (!isRecord(event) || typeof event.toolCallId !== "string") return;
    if (typeof eventBus?.emit !== "function") return;
    const toolCallId = event.toolCallId;
    const questions = rpivAskQuestions(event);
    if (questions.length === 0) return;

    const context = sessionContext;
    // An RPC host (VS Code pendant, Zed) walks the questionnaire through its
    // own dialogs, which an answer from here cannot reach.
    if (!context || context.mode === "rpc") return;

    const { sessionId, cwd } = context;
    const sid = `pi-${sessionId}`;
    beginAsk(sid);
    try {
      // No SessionStart here: the tool's own `tool_call` hook ran first and
      // sent it. Register the bridge in this same synchronous turn, too — the
      // questionnaire's `blocked: false` follows the prompt on this bus, and a
      // card registered after it would wait for an answer nobody will give.
      const answerKeys = askUserQuestionAnswerKeys(questions);
      const bridge = sendAndWaitResponseCancellable(
        payload(sessionId, cwd, {
          hook_event_name: "PermissionRequest",
          tool_name: "AskUserQuestion",
          tool_input: { questions: mapAskQuestionsToCodeIsland(questions) },
          _pi_tool_call_id: toolCallId,
          // The questionnaire's own terminal dialog stays usable in parallel,
          // so Smart Suppress may keep this duplicate card closed.
          _codeisland_native_ask_racing: true,
        }),
        86_400_000,
      );
      pendingAskBridges.set(toolCallId, { sessionId: sid, cancel: bridge.cancel });

      const outcome = classifyCodeIslandAskResponse(await bridge.promise, answerKeys);
      if (outcome.kind === "denied") {
        // The card's Skip, which for a question denies the tool call.
        emitEvent(RPIV_ASK_ANSWER_EVENT, {
          toolCallId,
          requestId: toolCallId,
          cancel: true,
        });
        return;
      }
      if (outcome.kind !== "answered") return;

      const answers = buildAskUserAnswerEntries(
        questions,
        answerKeys,
        outcome.answers,
        outcome.answerDetails,
      );
      if (!answers) return;
      emitEvent(RPIV_ASK_ANSWER_EVENT, {
        toolCallId,
        requestId: toolCallId,
        answers,
      });
    } finally {
      pendingAskBridges.delete(toolCallId);
      endAsk(sid);
    }
  }

  /** Drops the island's card for a questionnaire that closed elsewhere. */
  function cancelAskBridge(toolCallId: unknown): void {
    if (typeof toolCallId !== "string") return;
    pendingAskBridges.get(toolCallId)?.cancel();
  }

  const subscribeAskEvent = (
    channel: string,
    handler: (data: unknown) => void,
  ): void => {
    const unsubscribe = eventBus?.on?.(channel, handler);
    if (typeof unsubscribe === "function") unsubscribeAskEvents.push(unsubscribe);
  };

  subscribeAskEvent(RPIV_ASK_PROMPT_EVENT, (event) => {
    void bridgeRpivAskUserQuestion(event).catch(() => {
      // A malformed payload or a dead bridge leaves the terminal dialog in charge.
    });
  });
  // Answered, cancelled, or failed on the terminal side: the card goes.
  subscribeAskEvent(RPIV_ASK_BLOCKED_EVENT, (event) => {
    if (!isRecord(event) || event.active !== false) return;
    cancelAskBridge(event.toolCallId);
  });
  // A verdict follows an answer, and ours is sent once our card has gone: a
  // refusal while the card is still up was another bridge's attempt on this
  // bus. Only an RPC host's own dialogs (`unsupported_host`) mean the card
  // can never be answered here; a malformed or misplaced answer leaves the
  // questionnaire open, and the card with it.
  subscribeAskEvent(RPIV_ASK_ANSWER_RESULT_EVENT, (event) => {
    if (!isRecord(event) || event.ok !== false || event.code !== "unsupported_host") return;
    cancelAskBridge(event.toolCallId);
  });

  // ── Session lifecycle ──────────────────────────────────────────────────────

  pi.on("session_start", async (_event, ctx) => {
    rememberContext(ctx);
    // A child is announced with its first prompt (before_agent_start), once
    // pi-subagents has named it and its agent is known.
    if (parentSessionId) return;
    const sessionId = ctx.sessionManager.getSessionId();
    await ensureSessionStarted(sessionId, ctx.cwd);
  });

  pi.on("session_shutdown", async (_event, ctx) => {
    const sessionId = ctx.sessionManager.getSessionId();
    const sid = `pi-${sessionId}`;
    for (const [toolCallId, bridge] of pendingAskBridges) {
      if (bridge.sessionId === sid) cancelAskBridge(toolCallId);
    }
    for (const unsubscribe of unsubscribeAskEvents.splice(0)) unsubscribe();
    await sendToSocket(
      payload(sessionId, ctx.cwd, { hook_event_name: "SessionEnd" }),
    );
    startedSessions.delete(sid);
    unsettledTurns.delete(sid);
    pendingAskSessions.delete(sid);
  });

  // ── Agent lifecycle ────────────────────────────────────────────────────────

  pi.on("before_agent_start", async (event, ctx) => {
    rememberContext(ctx);
    const sessionId = ctx.sessionManager.getSessionId();
    const sid = `pi-${sessionId}`;
    if (parentSessionId) {
      subagentType = subagentAgentName(event.systemPrompt) ?? subagentType;
    }
    await ensureSessionStarted(sessionId, ctx.cwd);

    if (waitingOnHuman(sid)) return;

    const prompt = event.prompt ?? "";
    await sendToSocket(
      payload(sessionId, ctx.cwd, {
        hook_event_name: "UserPromptSubmit",
        prompt,
      }),
    );
  });

  pi.on("agent_end", async (event, ctx) => {
    const sessionId = ctx.sessionManager.getSessionId();
    const sid = `pi-${sessionId}`;
    const reply = extractLastAssistantText(event.messages);
    const aborted = lastAssistant(event.messages)?.stopReason === "aborted";
    // The turn's last run says whether it failed; sendStop reads it.
    const failure = runFailure(event.messages);
    if (failure === undefined) failedRuns.delete(sid);
    else failedRuns.set(sid, failure);

    if (settles) {
      // One run of the turn; agent_settled ends it. A run without a reply (a
      // retried error, a parent yielding to its subagent) keeps the last one.
      unsettledTurns.set(sid, {
        reply: reply || unsettledTurns.get(sid)?.reply || "",
        aborted,
      });
      return;
    }

    await ensureSessionStarted(sessionId, ctx.cwd);

    if (waitingOnHuman(sid)) return;

    await sendStop(sessionId, ctx.cwd, reply, aborted);
  });

  pi.on("agent_settled", async (event, ctx) => {
    const sessionId = ctx.sessionManager.getSessionId();
    const sid = `pi-${sessionId}`;
    const turn = unsettledTurns.get(sid);
    unsettledTurns.delete(sid);
    if (!settles) {
      // This turn's agent_end already ended it; from now on, this does.
      settles = true;
      return;
    }

    await ensureSessionStarted(sessionId, ctx.cwd);

    if (waitingOnHuman(sid)) return;

    // `aborted` arrived in pi 1.1.0; before it, the turn's last run tells.
    const aborted = typeof event.aborted === "boolean" ? event.aborted : turn?.aborted === true;
    await sendStop(sessionId, ctx.cwd, turn?.reply ?? "", aborted);
  });

  // ── Tool calls ─────────────────────────────────────────────────────────────

  pi.on("tool_call", async (event, ctx) => {
    rememberContext(ctx);
    const sessionId = ctx.sessionManager.getSessionId();
    const sid = `pi-${sessionId}`;
    await ensureSessionStarted(sessionId, ctx.cwd);
    const toolName = displayToolName(event.toolName);

    // Build a tool_input object appropriate for the tool type.
    const toolInput: Record<string, unknown> = { ...event.input };
    if (event.toolName === "bash") {
      const command = event.input.command as string | undefined;
      if (command) toolInput.patterns = [command];
    }
    if (event.toolName === "edit" || event.toolName === "write") {
      const path = event.input.path as string | undefined;
      if (path) toolInput.file_path = path;
    }

    // `ask` tool → mirror the question into CodeIsland's question UI (#244).
    // tool_call fires BEFORE the TUI dialog opens and OMP awaits this handler,
    // so we can hold the tool, let the user answer on the island (or watch/
    // phone), and feed the answers back by blocking the tool with a result
    // message. Skip/deny or an unreachable CodeIsland falls through to OMP's
    // own TUI dialog — graceful degradation, never a lost question.
    if (event.toolName === "ask") {
      const answered = await forwardAskToCodeIsland(event, ctx, sessionId, sid);
      if (answered) return answered;
      return undefined;
    }

    // Dangerous bash → send blocking PermissionRequest via bridge.
    if (
      event.toolName === "bash" &&
      typeof event.input.command === "string" &&
      isDangerous(event.input.command)
    ) {
      pendingPermissionSessions.add(sid);

      const request = payload(sessionId, ctx.cwd, {
        hook_event_name: "PermissionRequest",
        tool_name: toolName,
        tool_input: toolInput,
        _pi_tool_call_id: event.toolCallId,
      });

      let response: Record<string, unknown> | null = null;
      try {
        response = await sendAndWaitResponse(request);
      } finally {
        pendingPermissionSessions.delete(sid);
      }

      const behavior = (
        response?.hookSpecificOutput as Record<string, unknown> | undefined
      )?.decision as Record<string, unknown> | undefined;

      if (behavior?.behavior === "deny") {
        return { block: true, reason: "Blocked by CodeIsland" };
      }

      // Island allow: mark this tool call so permission-gate skips the TUI prompt.
      // Only mark explicit allow — timeout / null must still fall through to the gate.
      if (behavior?.behavior === "allow" && event.toolCallId) {
        const g = globalThis as typeof globalThis & {
          __codeislandAllowedToolCalls?: Set<string>;
        };
        if (!g.__codeislandAllowedToolCalls) {
          g.__codeislandAllowedToolCalls = new Set();
        }
        g.__codeislandAllowedToolCalls.add(event.toolCallId);
      }

      // Approved or unreachable — fall through to PreToolUse / permission-gate.
    }

    // Non-blocking PreToolUse for all other tool calls.
    if (!waitingOnHuman(sid)) {
      await sendToSocket(
        payload(sessionId, ctx.cwd, {
          hook_event_name: "PreToolUse",
          tool_name: toolName,
          tool_input: toolInput,
        }),
      );
    }

    return undefined;
  });

  pi.on("tool_result", async (_event, ctx) => {
    const sessionId = ctx.sessionManager.getSessionId();
    const sid = `pi-${sessionId}`;
    await ensureSessionStarted(sessionId, ctx.cwd);

    if (waitingOnHuman(sid)) return;

    await sendToSocket(
      payload(sessionId, ctx.cwd, { hook_event_name: "PostToolUse" }),
    );
  });

  // ── Compaction ─────────────────────────────────────────────────────────────

  pi.on("session_before_compact", async (_event, ctx) => {
    const sessionId = ctx.sessionManager.getSessionId();
    await ensureSessionStarted(sessionId, ctx.cwd);
    await sendToSocket(
      payload(sessionId, ctx.cwd, { hook_event_name: "PreCompact" }),
    );
  });

  pi.on("session_compact", async (_event, ctx) => {
    const sessionId = ctx.sessionManager.getSessionId();
    await ensureSessionStarted(sessionId, ctx.cwd);
    await sendToSocket(
      payload(sessionId, ctx.cwd, { hook_event_name: "PostCompact" }),
    );
  });
}
