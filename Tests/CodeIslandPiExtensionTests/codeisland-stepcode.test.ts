import { afterAll, describe, expect, test } from "bun:test";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "fs";
import { createServer } from "net";
import { tmpdir } from "os";
import { join } from "path";

// Step Code (stepfun-ai/Step-Code) is built on pi and loads pi extensions from
// ~/.stepcode/agent/extensions, firing pi's events. CodeIsland installs
// codeisland-pi.ts there with its SOURCE line rewritten
// (ConfigInstaller.stepCodeExtensionSource), exactly as done here.
const SOURCE_MARKER = 'const SOURCE = "pi";';
const extensionPath = join(import.meta.dir, "../../Sources/CodeIsland/Resources/codeisland-pi.ts");

// A stand-in for CodeIsland's socket — never the real one — and a HOME with
// no bridge. The module reads both while loading, so they are set first.
const dir = mkdtempSync(join(tmpdir(), "codeisland-stepcode-"));
const socketPath = join(dir, "island.sock");
const received: Record<string, unknown>[] = [];
const island = createServer((sock) => {
  let buf = "";
  sock.on("data", (d) => {
    buf += d;
  });
  sock.on("end", () => {
    received.push(JSON.parse(buf));
  });
});
await new Promise<void>((resolve) => island.listen(socketPath, resolve));

const saved = {
  CODEISLAND_SOCKET_PATH: process.env.CODEISLAND_SOCKET_PATH,
  HOME: process.env.HOME,
  PI_SUBAGENT_PARENT_SESSION: process.env.PI_SUBAGENT_PARENT_SESSION,
};
process.env.CODEISLAND_SOCKET_PATH = socketPath;
process.env.HOME = dir;
delete process.env.PI_SUBAGENT_PARENT_SESSION;

const copyPath = join(dir, "codeisland.ts");
writeFileSync(
  copyPath,
  readFileSync(extensionPath, "utf8").replace(SOURCE_MARKER, 'const SOURCE = "stepfun";'),
);
const { default: stepCodeExtension } = await import(copyPath);

afterAll(async () => {
  for (const [key, value] of Object.entries(saved)) {
    if (value === undefined) delete process.env[key];
    else process.env[key] = value;
  }
  await new Promise<void>((resolve) => island.close(() => resolve()));
  rmSync(dir, { recursive: true, force: true });
});

type Handler = (event: unknown, ctx: unknown) => unknown;

/** Loads the copy against a fake Step Code: pi's API, which settles. */
function loadStepCode(sessionId: string) {
  const handlers = new Map<string, Handler>();
  stepCodeExtension({
    on: (name: string, handler: Handler) => {
      handlers.set(name, handler);
    },
    getSessionName: () => "Fix the build",
    registerEntryRenderer: () => undefined,
  } as never);
  const ctx = { cwd: "/repo", sessionManager: { getSessionId: () => sessionId } };
  return async (name: string, event: Record<string, unknown> = {}) => {
    await handlers.get(name)?.({ type: name, ...event }, ctx);
  };
}

async function payloadsFor(sessionId: string, count: number) {
  const mine = () => received.filter((p) => p.session_id === sessionId);
  for (let i = 0; i < 300 && mine().length < count; i++) {
    await new Promise((r) => setTimeout(r, 10));
  }
  await new Promise((r) => setTimeout(r, 50));
  return mine();
}

const reply = (text: string, stopReason = "stop") => ({
  role: "assistant",
  content: [{ type: "text", text }],
  stopReason,
});

describe("Step Code's copy of the extension", () => {
  test("the shipped extension carries the SOURCE line exactly once", () => {
    expect(readFileSync(extensionPath, "utf8").split(SOURCE_MARKER).length).toBe(2);
  });

  test("a session's events report stepfun", async () => {
    const fire = loadStepCode("step-1");
    await fire("session_start", { reason: "startup" });
    await fire("before_agent_start", { prompt: "list the files" });
    await fire("tool_call", { toolName: "bash", toolCallId: "call-1", input: { command: "ls" } });
    await fire("tool_result", { toolName: "bash", toolCallId: "call-1" });
    await fire("agent_end", { messages: [reply("Done.")] });
    // Step Code's agent_settled is `{ type, failure? }`, without `aborted`.
    await fire("agent_settled", {});
    await fire("session_shutdown", { reason: "quit" });

    const payloads = await payloadsFor("pi-step-1", 6);
    expect(payloads.map((p) => p.hook_event_name)).toEqual([
      "SessionStart",
      "UserPromptSubmit",
      "PreToolUse",
      "PostToolUse",
      "Stop",
      "SessionEnd",
    ]);
    for (const payload of payloads) {
      expect(payload).toMatchObject({ _source: "stepfun", _ppid: process.pid });
    }
    expect(payloads[4]).toMatchObject({ last_assistant_message: "Done.", session_title: "Fix the build" });
  });

  test("a turn stopped with Esc ends as interrupted without an aborted flag", async () => {
    const fire = loadStepCode("step-2");
    await fire("before_agent_start", { prompt: "refactor" });
    await fire("agent_end", { messages: [reply("Partial", "aborted")] });
    await fire("agent_settled", {});

    const payloads = await payloadsFor("pi-step-2", 3);
    expect(payloads.map((p) => p.hook_event_name)).toEqual(["SessionStart", "UserPromptSubmit", "Stop"]);
    expect(payloads[2]).toMatchObject({ _source: "stepfun", stop_reason: "interrupted" });
  });
});
