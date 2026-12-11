import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import * as crypto from "node:crypto";
import * as fs from "node:fs";
import * as net from "node:net";
import * as path from "node:path";

type JsonObject = Record<string, unknown>;
type OpenPrompt = { toolCallId: string; questions: unknown[] };

function isPlainObject(value: unknown): value is JsonObject {
  return typeof value === "object" && value !== null
    && (Object.getPrototypeOf(value) === Object.prototype || Object.getPrototypeOf(value) === null);
}

export default function (pi: ExtensionAPI) {
  if (process.env.REXIAN_CHILD !== "1") return;
  const sockPath = process.env.REXIAN_BRIDGE_SOCK || (process.env.REXIAN_JOB_ID
    ? `/tmp/rexian-${process.getuid?.() ?? 0}/pi-${process.env.REXIAN_JOB_ID}.sock` : "");
  if (!sockPath) return;

  const openPrompts = new Map<string, OpenPrompt>();
  const pendingVerdicts = new Map<string, (verdict: JsonObject) => void>();
  const closeWaiters = new Map<string, Set<() => void>>();
  let ownsSocket = false;
  let stopped = false;
  let sessionId = "";
  let sessionFile = "";

  pi.on("session_start", (_event, ctx) => {
    sessionId = "";
    sessionFile = "";
    try {
      const value = ctx.sessionManager?.getSessionId?.();
      if (typeof value === "string") sessionId = value;
    } catch {}
    try {
      const value = ctx.sessionManager?.getSessionFile?.();
      if (typeof value === "string") sessionFile = value;
    } catch {}
  });

  function closePrompt(toolCallId: string) {
    openPrompts.delete(toolCallId);
    for (const finish of closeWaiters.get(toolCallId) ?? []) finish();
    closeWaiters.delete(toolCallId);
  }

  function clearPrompts() {
    for (const toolCallId of openPrompts.keys()) closePrompt(toolCallId);
  }

  function waitForClose(toolCallId: string): Promise<void> {
    return new Promise((resolve) => {
      const waiters = closeWaiters.get(toolCallId) ?? new Set<() => void>();
      const finish = () => {
        clearTimeout(timer);
        waiters.delete(finish);
        if (waiters.size === 0) closeWaiters.delete(toolCallId);
        resolve();
      };
      const timer = setTimeout(finish, 1500);
      timer.unref();
      waiters.add(finish);
      closeWaiters.set(toolCallId, waiters);
    });
  }

  pi.events.on("rpiv:ask-user:prompt", (data: unknown) => {
    if (isPlainObject(data) && typeof data.toolCallId === "string" && Array.isArray(data.questions)) {
      openPrompts.set(data.toolCallId, { toolCallId: data.toolCallId, questions: data.questions });
    }
  });
  pi.events.on("rpiv:ask-user:blocked", (data: unknown) => {
    if (isPlainObject(data) && data.active === false && typeof data.toolCallId === "string") {
      closePrompt(data.toolCallId);
    }
  });
  pi.events.on("rpiv:ask-user:answer-result", (data: unknown) => {
    if (isPlainObject(data) && typeof data.requestId === "string") {
      pendingVerdicts.get(data.requestId)?.(data);
    }
  });
  pi.on("agent_end", clearPrompts);

  async function handleRequest(request: unknown): Promise<JsonObject> {
    if (!isPlainObject(request)) return { ok: false, code: "invalid_payload", reason: "request must be an object" };
    if (request.op === "status") return {
      ok: true, openPrompts: Array.from(openPrompts.values()),
      ...(sessionId ? { sessionId } : {}), ...(sessionFile ? { sessionFile } : {}),
    };
    if (request.op !== "answer") return { ok: false, code: "invalid_payload", reason: "unknown operation" };
    const payload = request.payload;
    if (!isPlainObject(payload)) return { ok: false, code: "invalid_payload", reason: "payload must be an object" };

    let toolCallId = typeof payload.toolCallId === "string" && payload.toolCallId.trim() ? payload.toolCallId : "";
    if (!toolCallId) {
      if (openPrompts.size === 0) return { ok: false, code: "not_found", reason: "no open questionnaire" };
      if (openPrompts.size > 1) return {
        ok: false, code: "ambiguous", reason: "multiple open questionnaires; specify toolCallId",
        openToolCallIds: Array.from(openPrompts.keys()),
      };
      toolCallId = openPrompts.keys().next().value!;
    }
    const requestId = crypto.randomUUID();
    const verdict = await new Promise<JsonObject>((resolve) => {
      const finish = (result: JsonObject) => {
        clearTimeout(timer);
        pendingVerdicts.delete(requestId);
        resolve(result);
      };
      const timer = setTimeout(() => finish({ ok: false, code: "timeout", reason: "answer verdict timed out" }), 5000);
      timer.unref();
      // The answer channel can emit its verdict synchronously.
      pendingVerdicts.set(requestId, finish);
      try {
        pi.events.emit("rpiv:ask-user:answer", { ...payload, toolCallId, requestId });
      } catch {
        finish({ ok: false, code: "bridge_unavailable", reason: "answer event failed" });
      }
    });
    if (verdict.ok === true && openPrompts.has(toolCallId)) await waitForClose(toolCallId);
    return { ...verdict, toolCallId };
  }

  const server = net.createServer((connection) => {
    connection.on("error", () => {});
    connection.unref();
    connection.setTimeout(10000, () => connection.destroy());
    connection.setEncoding("utf8");
    let buffer = "";
    let handled = false;
    const reply = (value: JsonObject) => {
      if (!connection.destroyed) connection.end(JSON.stringify(value) + "\n");
    };
    connection.on("data", (chunk: string) => {
      if (handled) return;
      buffer += chunk;
      const newline = buffer.indexOf("\n");
      if (newline < 0 && buffer.length <= 1048576) return;
      handled = true;
      if (buffer.length > 1048576) {
        reply({ ok: false, code: "invalid_payload", reason: "request too large" });
        return;
      }
      let request: unknown;
      try {
        request = JSON.parse(buffer.slice(0, newline));
      } catch {
        reply({ ok: false, code: "invalid_payload", reason: "invalid JSON" });
        return;
      }
      void handleRequest(request).then(reply).catch(() => {
        reply({ ok: false, code: "bridge_unavailable", reason: "bridge request failed" });
      });
    });
  });
  server.on("error", () => {});

  function cleanup() {
    stopped = true;
    clearPrompts();
    for (const finish of pendingVerdicts.values()) {
      finish({ ok: false, code: "bridge_unavailable", reason: "session shut down" });
    }
    try { server.close(); } catch {}
    if (ownsSocket) {
      try { fs.unlinkSync(sockPath); } catch {}
      ownsSocket = false;
    }
    process.removeListener("exit", cleanup);
  }
  pi.on("session_shutdown", cleanup);
  process.once("exit", cleanup);

  try {
    fs.mkdirSync(path.dirname(sockPath), { recursive: true, mode: 0o700 });
    try { fs.unlinkSync(sockPath); } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "ENOENT") return;
    }
    server.listen(sockPath, () => {
      ownsSocket = true;
      if (stopped) { cleanup(); return; }
      try { fs.chmodSync(sockPath, 0o600); } catch { cleanup(); }
    });
    server.unref();
  } catch {
    cleanup();
  }
}
