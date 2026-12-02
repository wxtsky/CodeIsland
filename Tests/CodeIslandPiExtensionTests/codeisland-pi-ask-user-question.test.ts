import { afterAll, describe, expect, test } from "bun:test";
import { chmodSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "fs";
import { createServer } from "net";
import { tmpdir } from "os";
import { join } from "path";

// A stand-in for CodeIsland's socket and bridge: the extension spawns the
// bridge script for blocking requests, which forwards one JSON payload here
// and prints the answer back. HOME and the socket path are read while the
// module loads, so both are set before the import.
const dir = mkdtempSync(join(tmpdir(), "codeisland-pi-ask-"));
const socketPath = join(dir, "island.sock");
const bridgePath = join(dir, ".codeisland", "codeisland-bridge");
mkdirSync(join(dir, ".codeisland"), { recursive: true });

writeFileSync(
  bridgePath,
  `#!/usr/bin/env bun
import { connect } from "node:net";
let body = "";
process.stdin.setEncoding("utf8");
process.stdin.on("data", (chunk) => (body += chunk));
process.stdin.on("end", () => {
  const socket = connect(process.env.CODEISLAND_SOCKET_PATH);
  let printed = false;
  const print = (text) => {
    if (printed) return;
    printed = true;
    process.stdout.write(text);
  };
  socket.on("connect", () => socket.write(body));
  socket.setEncoding("utf8");
  let response = "";
  socket.on("data", (chunk) => (response += chunk));
  socket.on("end", () => print(response));
  socket.on("close", () => print(response));
  socket.on("error", () => process.exit(0));
});
`,
);
chmodSync(bridgePath, 0o755);

type IslandRequest = Record<string, unknown>;
const received: IslandRequest[] = [];
const socketClosed: IslandRequest[] = [];
/** How the stand-in island answers the next AskUserQuestion; "hold" keeps it open. */
let askAnswer: ((request: IslandRequest) => IslandRequest | "hold") | undefined;

// The request is read as soon as it parses, not at the client's half-close:
// Bun's sockets don't keep a half-closed one readable, so the stand-in bridge
// writes its request and simply waits, and a held card stays open until its
// bridge goes.
const island = createServer((socket) => {
  let body = "";
  let handled = false;
  socket.setEncoding("utf8");
  socket.on("data", (chunk) => {
    body += chunk;
    if (handled) return;
    let request: IslandRequest;
    try {
      request = JSON.parse(body);
    } catch {
      return; // not all of it yet
    }
    handled = true;
    received.push(request);
    if (
      request.hook_event_name !== "PermissionRequest"
      || request.tool_name !== "AskUserQuestion"
      || askAnswer === undefined
    ) {
      socket.end();
      return;
    }
    const answer = askAnswer(request);
    if (answer === "hold") {
      socket.on("close", () => socketClosed.push(request));
      return;
    }
    socket.end(JSON.stringify(answer));
  });
  socket.on("end", () => {
    if (!handled) socket.end();
  });
});
await new Promise<void>((resolve) => island.listen(socketPath, resolve));

const saved = {
  CODEISLAND_SOCKET_PATH: process.env.CODEISLAND_SOCKET_PATH,
  HOME: process.env.HOME,
};
process.env.HOME = dir;
process.env.CODEISLAND_SOCKET_PATH = socketPath;

const {
  default: codeislandExtension,
  rpivAskQuestions,
  askUserQuestionAnswerKeys,
  mapAskQuestionsToCodeIsland,
  classifyCodeIslandAskResponse,
  buildAskUserAnswerEntries,
} = await import("../../Sources/CodeIsland/Resources/codeisland-pi?pi-ask-user-question-tests");

afterAll(async () => {
  for (const [key, value] of Object.entries(saved)) {
    if (value === undefined) delete process.env[key];
    else process.env[key] = value;
  }
  await new Promise<void>((resolve) => island.close(() => resolve()));
  rmSync(dir, { recursive: true, force: true });
});

// ── Fakes ─────────────────────────────────────────────────────────────────────

type Handler = (event: unknown, ctx: unknown) => unknown;

function createBus() {
  const handlers = new Map<string, Set<(data: unknown) => void>>();
  return {
    on(channel: string, handler: (data: unknown) => void) {
      const set = handlers.get(channel) ?? new Set();
      set.add(handler);
      handlers.set(channel, set);
      return () => set.delete(handler);
    },
    emit(channel: string, data: unknown) {
      for (const handler of handlers.get(channel) ?? []) handler(data);
    },
  };
}

/** Loads the extension against a fake pi and returns what the test drives it with. */
function loadExtension(sessionId: string, mode = "tui") {
  const handlers = new Map<string, Handler>();
  const bus = createBus();
  const answerEvents: Record<string, unknown>[] = [];
  bus.on("rpiv:ask-user:answer", (data) => answerEvents.push(data as Record<string, unknown>));
  codeislandExtension({
    on: (name: string, handler: Handler) => {
      handlers.set(name, handler);
      return () => handlers.delete(name);
    },
    events: bus,
    getSessionName: () => undefined,
    registerEntryRenderer: () => undefined,
  } as never);
  const ctx = {
    cwd: "/repo",
    mode,
    sessionManager: { getSessionId: () => sessionId },
  };
  const fire = async (name: string, event: Record<string, unknown> = {}) => {
    await handlers.get(name)?.({ type: name, ...event }, ctx);
  };
  return { fire, bus, answerEvents };
}

async function waitFor<T>(
  read: () => T | undefined,
  label: string,
  timeoutMs = 3_000,
): Promise<T> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    const value = read();
    if (value !== undefined) return value;
    await new Promise((resolve) => setTimeout(resolve, 10));
  }
  throw new Error(`timed out waiting for ${label}`);
}

const pause = (ms = 150) => new Promise((resolve) => setTimeout(resolve, ms));

function askRequestFor(toolCallId: string): IslandRequest | undefined {
  return received.find(
    (request) =>
      request.hook_event_name === "PermissionRequest"
      && request.tool_name === "AskUserQuestion"
      && request._pi_tool_call_id === toolCallId,
  );
}

const questions = () => [
  {
    question: "Pick one",
    header: "One",
    multiSelect: false,
    options: [
      { label: "Alpha", description: "First" },
      { label: "Beta", description: "Second", hasPreview: true },
    ],
  },
  {
    question: "Pick many",
    header: "Many",
    multiSelect: true,
    options: [
      { label: "X", description: "Ex" },
      { label: "Y", description: "Why" },
    ],
  },
];

const allowAnswer = (answers: Record<string, unknown>, details: Record<string, unknown>) => ({
  hookSpecificOutput: {
    hookEventName: "PermissionRequest",
    decision: {
      behavior: "allow",
      updatedInput: {
        answers,
        _codeislandAnswerDetails: details,
      },
    },
  },
});

// ── The questionnaire event contract ──────────────────────────────────────────

describe("ask_user_question payload", () => {
  test("keeps the questions, their headers and options; drops preview content", () => {
    const parsed = rpivAskQuestions({
      toolCallId: "call-1",
      questions: questions(),
    });
    expect(parsed).toHaveLength(2);
    expect(mapAskQuestionsToCodeIsland(parsed)).toEqual([
      {
        question: "Pick one",
        header: "One",
        multiSelect: false,
        options: [
          { label: "Alpha", description: "First" },
          { label: "Beta", description: "Second" },
        ],
      },
      {
        question: "Pick many",
        header: "Many",
        multiSelect: true,
        options: [
          { label: "X", description: "Ex" },
          { label: "Y", description: "Why" },
        ],
      },
    ]);
  });

  test("rejects payloads it cannot read rather than forwarding half a questionnaire", () => {
    expect(rpivAskQuestions(null)).toEqual([]);
    expect(rpivAskQuestions({})).toEqual([]);
    expect(rpivAskQuestions({ questions: [] })).toEqual([]);
    expect(rpivAskQuestions({ questions: [{ question: "No options", options: [] }] })).toEqual([]);
    expect(rpivAskQuestions({ questions: [{ question: "", options: [{ label: "A" }] }] })).toEqual([]);
    expect(rpivAskQuestions({ questions: [{ question: "Q", options: [{}] }] })).toEqual([]);
  });

  test("keys answers by question text, deduping repeats as the island does", () => {
    expect(
      askUserQuestionAnswerKeys([
        { question: "Same", options: [{ label: "A" }] },
        { question: "Same", options: [{ label: "B" }] },
        { question: "Same_2", options: [{ label: "C" }] },
        { question: "Same", options: [{ label: "D" }] },
      ]),
    ).toEqual(["Same", "Same_2", "Same_2_2", "Same_3"]);
  });
});

describe("island answer → rpiv answer", () => {
  test("classifies unavailable, Skip and allow", () => {
    expect(classifyCodeIslandAskResponse(null)).toEqual({ kind: "unavailable" });
    expect(
      classifyCodeIslandAskResponse({
        hookSpecificOutput: { decision: { behavior: "deny" } },
      }),
    ).toEqual({ kind: "denied" });
    expect(
      classifyCodeIslandAskResponse({
        hookSpecificOutput: { decision: { behavior: "allow" } },
      }),
    ).toEqual({ kind: "unavailable" });
    expect(
      classifyCodeIslandAskResponse(
        { hookSpecificOutput: { decision: { behavior: "allow", updatedInput: { answers: { Q: "" } } } } },
        ["Q"],
      ),
    ).toEqual({ kind: "unavailable" });
    expect(
      classifyCodeIslandAskResponse(
        { hookSpecificOutput: { decision: { behavior: "allow", updatedInput: { answers: { Q: "A" } } } } },
        ["Q"],
      ),
    ).toEqual({ kind: "answered", answers: { Q: "A" }, answerDetails: {} });
  });

  test("maps option picks, custom text and multi-select onto indexes", () => {
    const parsed = rpivAskQuestions({ questions: questions() })!;
    const keys = askUserQuestionAnswerKeys(parsed);
    expect(
      buildAskUserAnswerEntries(
        parsed,
        keys,
        { "Pick one": "Beta", "Pick many": "X, custom" },
        {
          "Pick one": { selectedOptions: ["Beta"] },
          "Pick many": { selectedOptions: ["X"], customInput: "custom" },
        },
      ),
    ).toEqual([
      { questionIndex: 0, optionIndexes: [1] },
      { questionIndex: 1, optionIndexes: [0], text: "custom" },
    ]);

    expect(
      buildAskUserAnswerEntries(
        parsed,
        keys,
        { "Pick one": "Typed answer", "Pick many": ["X", "Y"] },
        { "Pick one": { customInput: "Typed answer" }, "Pick many": { selectedOptions: ["X", "Y"] } },
      ),
    ).toEqual([
      { questionIndex: 0, text: "Typed answer" },
      { questionIndex: 1, optionIndexes: [0, 1] },
    ]);
  });

  test("reads a legacy answer with no structured details", () => {
    const parsed = rpivAskQuestions({ questions: questions() })!;
    const keys = askUserQuestionAnswerKeys(parsed);
    expect(
      buildAskUserAnswerEntries(
        parsed,
        keys,
        { "Pick one": "Alpha", "Pick many": ["Y", "typed"] },
        {},
      ),
    ).toEqual([
      { questionIndex: 0, optionIndexes: [0] },
      { questionIndex: 1, optionIndexes: [1], text: "typed" },
    ]);
  });

  test("refuses an incomplete or contradictory answer set", () => {
    const parsed = rpivAskQuestions({ questions: questions() })!;
    const keys = askUserQuestionAnswerKeys(parsed);
    expect(
      buildAskUserAnswerEntries(parsed, keys, { "Pick one": "Beta" }, {}),
    ).toBeNull();
    expect(
      buildAskUserAnswerEntries(
        parsed,
        keys,
        { "Pick one": "Beta", "Pick many": ["X"] },
        { "Pick one": { selectedOptions: ["Not an option"] } },
      ),
    ).toBeNull();
    expect(
      buildAskUserAnswerEntries(
        parsed,
        keys,
        { "Pick one": "Beta", "Pick many": [] },
        { "Pick one": { selectedOptions: ["Beta"], customInput: "both" } },
      ),
    ).toBeNull();
  });
});

describe("questionnaires through CodeIsland", () => {
  test("an island answer reaches rpiv as the answer event", async () => {
    const { fire, bus, answerEvents } = loadExtension("ask-happy");
    await fire("before_agent_start", { prompt: "go" });
    askAnswer = () =>
      allowAnswer(
        { "Pick one": "Beta", "Pick many": "X, custom" },
        {
          "Pick one": { selectedOptions: ["Beta"] },
          "Pick many": { selectedOptions: ["X"], customInput: "custom" },
        },
      );

    bus.emit("rpiv:ask-user:prompt", { toolCallId: "call-happy", questions: questions() });

    const request = await waitFor(() => askRequestFor("call-happy"), "the island request");
    expect(request.tool_input).toEqual({
      questions: mapAskQuestionsToCodeIsland(rpivAskQuestions({ questions: questions() })!),
    });
    expect(request._source).toBe("pi");
    expect(request.cwd).toBe("/repo");
    // The questionnaire's own terminal dialog races the card.
    expect(request._codeisland_native_ask_racing).toBe(true);

    const answer = await waitFor(
      () => answerEvents.find((event) => event.toolCallId === "call-happy"),
      "the rpiv answer",
    );
    expect(answer).toEqual({
      toolCallId: "call-happy",
      requestId: "call-happy",
      answers: [
        { questionIndex: 0, optionIndexes: [1] },
        { questionIndex: 1, optionIndexes: [0], text: "custom" },
      ],
    });
  });

  test("Skip on the card declines the questionnaire", async () => {
    const { fire, bus, answerEvents } = loadExtension("ask-skip");
    await fire("before_agent_start", { prompt: "go" });
    askAnswer = () => ({
      hookSpecificOutput: {
        hookEventName: "PermissionRequest",
        decision: { behavior: "deny" },
      },
    });

    bus.emit("rpiv:ask-user:prompt", { toolCallId: "call-skip", questions: questions() });

    const answer = await waitFor(
      () => answerEvents.find((event) => event.toolCallId === "call-skip"),
      "the decline",
    );
    expect(answer).toEqual({
      toolCallId: "call-skip",
      requestId: "call-skip",
      cancel: true,
    });
  });

  test("answered in the terminal, the card is dropped and nothing is answered", async () => {
    const { fire, bus, answerEvents } = loadExtension("ask-tui");
    await fire("before_agent_start", { prompt: "go" });
    askAnswer = () => "hold";

    bus.emit("rpiv:ask-user:prompt", { toolCallId: "call-tui", questions: questions() });
    await waitFor(() => askRequestFor("call-tui"), "the island request");

    bus.emit("rpiv:ask-user:blocked", { active: true, toolCallId: "call-tui" });
    await pause(50);
    expect(answerEvents).toEqual([]);

    bus.emit("rpiv:ask-user:blocked", { active: false, toolCallId: "call-tui" });
    await waitFor(
      () => socketClosed.find((request) => request._pi_tool_call_id === "call-tui"),
      "the card's bridge to close",
    );
    await pause(100);
    expect(answerEvents).toEqual([]);
  });

  test("an answer rpiv refuses drops the card instead of leaving it up", async () => {
    const { fire, bus, answerEvents } = loadExtension("ask-refused");
    await fire("before_agent_start", { prompt: "go" });
    askAnswer = () => "hold";

    bus.emit("rpiv:ask-user:prompt", { toolCallId: "call-refused", questions: questions() });
    await waitFor(() => askRequestFor("call-refused"), "the island request");

    bus.emit("rpiv:ask-user:answer-result", {
      ok: false,
      code: "unsupported_host",
      toolCallId: "call-refused",
    });
    await waitFor(
      () => socketClosed.find((request) => request._pi_tool_call_id === "call-refused"),
      "the card's bridge to close",
    );
    await pause(100);
    expect(answerEvents).toEqual([]);
  });

  test("another bridge's refused answer leaves the card up", async () => {
    const { fire, bus, answerEvents } = loadExtension("ask-other-bridge");
    await fire("before_agent_start", { prompt: "go" });
    askAnswer = () => "hold";

    bus.emit("rpiv:ask-user:prompt", { toolCallId: "call-other", questions: questions() });
    await waitFor(() => askRequestFor("call-other"), "the island request");

    // A phone bridge's malformed attempt: the questionnaire stays open.
    bus.emit("rpiv:ask-user:answer-result", {
      ok: false,
      code: "invalid_answer",
      requestId: "phone-1",
      toolCallId: "call-other",
    });
    await pause(150);
    expect(socketClosed.find((request) => request._pi_tool_call_id === "call-other")).toBeUndefined();

    bus.emit("rpiv:ask-user:blocked", { active: false, toolCallId: "call-other" });
    await waitFor(
      () => socketClosed.find((request) => request._pi_tool_call_id === "call-other"),
      "the card's bridge to close",
    );
    expect(answerEvents).toEqual([]);
  });

  test("a session ending drops the card it was waiting on", async () => {
    const { fire, bus, answerEvents } = loadExtension("ask-shutdown");
    await fire("before_agent_start", { prompt: "go" });
    askAnswer = () => "hold";

    bus.emit("rpiv:ask-user:prompt", { toolCallId: "call-shutdown", questions: questions() });
    await waitFor(() => askRequestFor("call-shutdown"), "the island request");

    await fire("session_shutdown", { reason: "quit" });
    await waitFor(
      () => socketClosed.find((request) => request._pi_tool_call_id === "call-shutdown"),
      "the card's bridge to close",
    );
    await pause(100);
    expect(answerEvents).toEqual([]);
  });

  test("an RPC host's own dialogs are left alone", async () => {
    const { fire, bus } = loadExtension("ask-rpc", "rpc");
    await fire("before_agent_start", { prompt: "go" });

    bus.emit("rpiv:ask-user:prompt", { toolCallId: "call-rpc", questions: questions() });
    await pause(200);
    expect(askRequestFor("call-rpc")).toBeUndefined();
  });
});
