// 実行: node --test bin/scripts/jcode-acp-shared/jcode-acp-shared.test.mjs
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { chmodSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { createRelay, findForeignOwner, readHistory } from "./jcode-acp-shared.mjs";

const req = (id, method, sessionId = "s1") => ({ jsonrpc: "2.0", id, method, params: { sessionId } });
const relay = (owner = () => null) => createRelay({ foreignOwner: owner });

test("普段の要求はそのまま jcode へ渡す", () => {
  const r = relay();
  for (const m of ["initialize", "session/new", "session/list", "session/prompt", "session/cancel"]) {
    assert.deepEqual(r.fromClient(req(1, m)), { forward: true });
  }
});

test("一覧していない接続の load と resume は jcode へ渡す", () => {
  const r = relay();
  assert.deepEqual(r.fromClient(req(1, "session/load")), { forward: true });
  assert.deepEqual(r.fromClient(req(2, "session/resume")), { forward: true });
});

test("一覧した接続の load は jcode へ渡さず、エラーを返す", () => {
  const r = relay();
  r.fromClient(req(1, "session/list"));
  const { reply, forward } = r.fromClient(req(2, "session/load"));
  assert.equal(forward, undefined);
  assert.equal(reply.id, 2);
  assert.equal(reply.error.code, -32000);
});

test("実行中の prompt が無い close は jcode へ渡さず、成功を返す", () => {
  const r = relay();
  assert.deepEqual(r.fromClient(req(7, "session/close")), { reply: { jsonrpc: "2.0", id: 7, result: {} } });
});

test("自分の prompt が実行中なら close を渡し、終わった後は渡さない", () => {
  const r = relay();
  r.fromClient(req(1, "session/prompt"));
  assert.deepEqual(r.fromClient(req(2, "session/close", "s2")).reply.result, {}, "別セッションの prompt は数えない");
  assert.deepEqual(r.fromClient(req(3, "session/close")), { forward: true });
  // jcode からの通知や、同じ id を使う jcode 発の要求は応答ではない。
  r.fromAgent({ jsonrpc: "2.0", method: "session/update", params: {} });
  r.fromAgent({ jsonrpc: "2.0", id: 1, method: "session/request_permission", params: {} });
  assert.deepEqual(r.fromClient(req(4, "session/close")), { forward: true });
  r.fromAgent({ jsonrpc: "2.0", id: 1, result: { stopReason: "end_turn" } });
  assert.deepEqual(r.fromClient(req(5, "session/close")).reply.result, {});
});

test("別のサーバーが開いているセッションの load と resume は拒否する", () => {
  const r = relay((id) => (id === "s1" ? 4242 : null));
  for (const m of ["session/load", "session/resume"]) {
    const { reply } = r.fromClient(req(3, m));
    assert.equal(reply.id, 3);
    assert.match(reply.error.message, /4242/);
  }
  assert.deepEqual(r.fromClient(req(4, "session/load", "s2")), { forward: true });
});

test("性質: close が jcode に届くのは、そのセッションの prompt が未完了のときだけ", () => {
  let seed = 20261231;
  const rand = (n) => (seed = (seed * 48271) % 2147483647) % n;
  for (let run = 0; run < 300; run++) {
    const r = relay();
    const open = new Map();
    for (let id = 1; id <= 40; id++) {
      const s = `s${rand(3)}`;
      const op = rand(3);
      if (op === 0) {
        r.fromClient(req(id, "session/prompt", s));
        open.set(id, s);
      } else if (op === 1 && open.size > 0) {
        const done = [...open.keys()][rand(open.size)];
        r.fromAgent({ jsonrpc: "2.0", id: done, ...(rand(2) ? { result: {} } : { error: { code: 1 } }) });
        open.delete(done);
      } else {
        const got = r.fromClient(req(id, "session/close", s)).forward === true;
        assert.equal(got, [...open.values()].includes(s));
      }
    }
  }
});

const tempHome = (t) => {
  const dir = mkdtempSync(join(tmpdir(), "jcode-acp-shared-"));
  t.after(() => rmSync(dir, { recursive: true }));
  mkdirSync(join(dir, "active_pids"));
  return dir;
};

test("所有者の判定: 自分のサーバー、終了済み、記録なし、不正な記録は null", (t) => {
  const home = tempHome(t);
  const own = (id, pid) => writeFileSync(join(home, "active_pids", id), String(pid));
  writeFileSync(join(home, "servers.json"), JSON.stringify({
    shared: { socket: "/run/shared.sock", pid: 100 },
    paseo: { socket: "/run/paseo.sock", pid: 200 },
  }));
  own("mine", 100);
  own("theirs", 200);
  own("dead", 300);
  own("broken", "x");
  const find = (id) => findForeignOwner({ home, socket: "/run/shared.sock", isJcode: (pid) => pid < 300 })(id);
  assert.equal(find("mine"), null);
  assert.equal(find("theirs"), 200);
  assert.equal(find("dead"), null);
  assert.equal(find("broken"), null);
  assert.equal(find("none"), null);
  assert.equal(find(undefined), null, "sessionId の無い要求で落ちない");
});

test("所有者の判定: servers.json に自分のサーバーが無ければ、生きている所有者は別のサーバー", (t) => {
  const home = tempHome(t);
  writeFileSync(join(home, "active_pids", "s"), "200");
  assert.equal(findForeignOwner({ home, socket: "/run/shared.sock", isJcode: () => true })("s"), 200);
});

test("所有者の判定: PID が jcode 以外に再利用されていれば null", (t) => {
  const home = tempHome(t);
  writeFileSync(join(home, "active_pids", "s"), "1");
  assert.equal(findForeignOwner({ home, socket: "/run/shared.sock" })("s"), null);
});

test("プロセスとして: 引数を渡し、行を中継し、close を止め、終了コードを引き継ぐ", async (t) => {
  const home = tempHome(t);
  mkdirSync(join(home, "sessions"));
  writeFileSync(join(home, "sessions", "s1.json"), JSON.stringify({ messages: [{ id: "m", role: "user", content: [{ type: "tool_result", tool_use_id: "t1", content: "出力" }] }] }));
  const fake = join(home, "fake-jcode");
  writeFileSync(fake, `#!${process.execPath}
const out = (o) => process.stdout.write(JSON.stringify(o) + "\\n");
out({ argv: process.argv.slice(2) });
const replay = { jsonrpc: "2.0", method: "session/update", params: { sessionId: "s1", update: { sessionUpdate: "agent_message_chunk", content: { type: "text", text: "出力" } } } };
require("node:readline").createInterface({ input: process.stdin })
  .on("line", (l) => { out({ got: l }); if (l.includes("session/load")) { out(replay); out({ jsonrpc: "2.0", id: 4, result: {} }); } if (l.includes("session/prompt")) out({ jsonrpc: "2.0", id: 3, result: { stopReason: "end_turn" } }); })
  .on("close", () => process.exit(7));
`);
  chmodSync(fake, 0o755);
  const script = fileURLToPath(new URL("./jcode-acp-shared.mjs", import.meta.url));
  const p = spawn(process.execPath, [script, fake, "/run/x.sock"], { env: { ...process.env, JCODE_HOME: home } });
  const lines = [];
  const prompted = Promise.withResolvers();
  createInterface({ input: p.stdout }).on("line", (l) => {
    lines.push(JSON.parse(l));
    if (lines.at(-1).id === 3) prompted.resolve();
  });
  const init = JSON.stringify(req(1, "initialize"));
  const load = JSON.stringify(req(4, "session/load"));
  const prompt = JSON.stringify(req(3, "session/prompt"));
  p.stdin.write(`${init}\n${load}\n${prompt}\n`);
  await prompted.promise;
  p.stdin.end([JSON.stringify(req(2, "session/close")), "not json"].join("\n") + "\n");
  const code = await new Promise((r) => p.on("close", r));
  assert.equal(code, 7);
  assert.deepEqual(lines.find((l) => l.argv).argv, ["--socket", "/run/x.sock", "--no-update", "acp"]);
  assert.deepEqual(lines.filter((l) => l.got).map((l) => l.got), [init, load, prompt, "not json"]);
  assert.deepEqual(lines.find((l) => l.id === 2).result, {});
  assert.equal(lines.find((l) => l.method === "session/update").params.update.toolCallId, "t1", "保存データを使って再生を直す");
});

const chunk = (text, sessionUpdate = "agent_message_chunk", sessionId = "s1") => ({
  jsonrpc: "2.0",
  method: "session/update",
  params: { sessionId, update: { sessionUpdate, content: { type: "text", text } } },
});
const replaying = (blocks) => {
  const r = createRelay({ foreignOwner: () => null, history: () => blocks });
  r.fromClient(req(1, "session/load"));
  return r;
};
const tool = (output, over = {}) => ({ text: output, tool: { id: "t1", name: "bash", input: { command: "ls" }, failed: false, ...over } });

test("再生: ツールの出力は、発言ではなく完了したツール呼び出しになる", () => {
  const r = replaying([{ text: "見ます" }, tool("# 出力\n---")]);
  assert.equal(r.fromAgent(chunk("見ます")).params.update.sessionUpdate, "agent_message_chunk");
  assert.deepEqual(r.fromAgent(chunk("# 出力\n---")), {
    jsonrpc: "2.0",
    method: "session/update",
    params: {
      sessionId: "s1",
      update: {
        sessionUpdate: "tool_call",
        toolCallId: "t1",
        title: "bash",
        kind: "execute",
        status: "completed",
        rawInput: { command: "ls" },
        content: [{ type: "content", content: { type: "text", text: "# 出力\n---" } }],
        rawOutput: { output: "# 出力\n---" },
      },
    },
  });
});

test("再生: ツールの種類、表題、ファイル、失敗を伝える", () => {
  const update = (over) => replaying([tool("x", over)]).fromAgent(chunk("x")).params.update;
  const read = update({ name: "read", input: { file_path: "/a.md", intent: "読む" } });
  assert.deepEqual([read.kind, read.title, read.locations], ["read", "読む", [{ path: "/a.md" }]]);
  assert.equal(update({ name: "agentgrep" }).kind, "search");
  const other = update({ name: "todo", input: undefined, failed: true });
  assert.deepEqual(["kind" in other, other.title, other.status], [false, "todo", "failed"]);
  assert.equal(other.rawOutput.error, "x");
});

test("再生: 発言ごとに違う messageId を付け、読み直しても同じになる", () => {
  const ids = () => {
    const r = replaying([]);
    return [chunk("a"), chunk("b"), chunk("c", "user_message_chunk")].map((m) => {
      const { update } = r.fromAgent(m).params;
      assert.deepEqual(update.content, m.params.update.content);
      assert.equal(update.sessionUpdate, m.params.update.sessionUpdate);
      return update.messageId;
    });
  };
  assert.equal(new Set(ids()).size, 3);
  assert.ok(ids().every((id) => typeof id === "string" && id !== ""));
  assert.deepEqual(ids(), ids());
});

test("再生: 同じ文字列の発言とツールの出力は、保存された順番で見分ける", () => {
  const r = replaying([{ text: "OK" }, tool("OK"), { text: "OK" }]);
  assert.deepEqual(
    [1, 2, 3].map(() => r.fromAgent(chunk("OK")).params.update.sessionUpdate),
    ["agent_message_chunk", "tool_call", "agent_message_chunk"],
  );
});

test("再生以外の本文は変えない: 読み込み前、完了後、別のセッション、本文以外、resume", () => {
  const r = createRelay({ foreignOwner: () => null, history: () => [tool("x")] });
  assert.equal(r.fromAgent(chunk("x")), undefined);
  r.fromClient(req(9, "session/resume"));
  assert.equal(r.fromAgent(chunk("x")), undefined);
  r.fromClient(req(1, "session/load"));
  assert.equal(r.fromAgent(chunk("x", "agent_message_chunk", "s2")), undefined);
  assert.equal(r.fromAgent(chunk("x", "agent_thought_chunk")), undefined);
  assert.equal(r.fromAgent({ method: "session/update", params: { sessionId: "s1", update: { sessionUpdate: "usage_update", used: 1 } } }), undefined);
  assert.equal(r.fromAgent({ jsonrpc: "2.0", id: 1, result: {} }), undefined);
  assert.equal(r.fromAgent(chunk("x")), undefined);
});

test("性質: 再生した本文は失われず、保存されたツールの出力だけがツール呼び出しになる", () => {
  let seed = 42;
  const rand = (n) => (seed = (seed * 48271) % 2147483647) % n;
  for (let run = 0; run < 300; run++) {
    const blocks = Array.from({ length: 1 + rand(20) }, (_, i) => (rand(2) ? tool(`x${rand(3)}`, { id: `t${i}` }) : { text: `x${rand(3)}` }));
    const r = replaying(blocks);
    const got = blocks.map((b) => r.fromAgent(chunk(b.text)).params.update);
    assert.deepEqual(got.map((u) => u.toolCallId), blocks.map((b) => b.tool?.id));
    assert.deepEqual(got.map((u) => u.rawOutput?.output ?? u.content.text), blocks.map((b) => b.text));
  }
});

test("保存データ: 本体とジャーナルを順につなぎ、重複、壊れた行、無いファイルを許す", (t) => {
  const home = tempHome(t);
  mkdirSync(join(home, "sessions"));
  const save = (name, text) => writeFileSync(join(home, "sessions", name), text);
  const ask = { id: "m1", role: "assistant", content: [{ type: "text", text: "見ます" }, { type: "tool_use", id: "t1", name: "bash", input: { command: "ls" } }] };
  const answer = { id: "m2", role: "user", content: [{ type: "tool_result", tool_use_id: "t1", content: "a", is_error: true }] };
  const orphan = { id: "m3", role: "user", content: [{ type: "tool_result", tool_use_id: "t9", content: "b" }] };
  save("s1.json", JSON.stringify({ messages: [ask] }));
  save("s1.journal.jsonl", [JSON.stringify({ append_messages: [ask, answer] }), "{壊れた行", JSON.stringify({ meta: {} }), JSON.stringify({ append_messages: [orphan] })].join("\n"));
  const read = readHistory({ home });
  assert.deepEqual(read("s1"), [
    { text: "見ます" },
    { text: "a", tool: { id: "t1", name: "bash", input: { command: "ls" }, failed: true } },
    { text: "b", tool: { id: "t9", name: "tool", input: undefined, failed: false } },
  ]);
  assert.deepEqual(read("none"), []);
  writeFileSync(join(home, "outside.json"), JSON.stringify({ messages: [ask] }));
  assert.deepEqual(read("../outside"), [], "sessions の外は読まない");
});
