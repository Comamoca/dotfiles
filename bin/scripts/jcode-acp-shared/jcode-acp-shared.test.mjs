// 実行: node --test bin/scripts/jcode-acp-shared/jcode-acp-shared.test.mjs
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { chmodSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { createRelay, findForeignOwner } from "./jcode-acp-shared.mjs";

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
  const fake = join(home, "fake-jcode");
  writeFileSync(fake, `#!${process.execPath}
const out = (o) => process.stdout.write(JSON.stringify(o) + "\\n");
out({ argv: process.argv.slice(2) });
require("node:readline").createInterface({ input: process.stdin })
  .on("line", (l) => { out({ got: l }); if (l.includes("session/prompt")) out({ jsonrpc: "2.0", id: 3, result: { stopReason: "end_turn" } }); })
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
  const prompt = JSON.stringify(req(3, "session/prompt"));
  p.stdin.write(`${init}\n${prompt}\n`);
  await prompted.promise;
  p.stdin.end([JSON.stringify(req(2, "session/close")), "not json"].join("\n") + "\n");
  const code = await new Promise((r) => p.on("close", r));
  assert.equal(code, 7);
  assert.deepEqual(lines.find((l) => l.argv).argv, ["--socket", "/run/x.sock", "--no-update", "acp"]);
  assert.deepEqual(lines.filter((l) => l.got).map((l) => l.got), [init, prompt, "not json"]);
  assert.deepEqual(lines.find((l) => l.id === 2).result, {});
});
