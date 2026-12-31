#!/usr/bin/env node
// jcode-acp-shared <jcode> <socket>: TUI の共有サーバーを Paseo から安全に使うための ACP の中継。
//
// 既存の jcode セッションは、それを開いているサーバーに繋いで続けないと、
// 片方の発言が保存時に消える。そのため Paseo も共有サーバーに繋ぐが、
// `jcode acp` を直接使うと次の問題がある (2026-12-31 実測)。
//
// - jcode は session/close を受けると、そのセッションの応答を中断する。TUI が
//   始めた応答も止まる。中継は、自分が送った prompt の実行中だけ close を渡す。
// - Paseo の import 画面は、一覧に出す全セッションを load して close する。
//   中継は、session/list を使った接続の load を断る。Paseo は題名だけで一覧を出す。
// - 別のサーバーが開いているセッションを load すると、二重書き込みになる。
//   中継は ~/.jcode/active_pids を見て断る。
//
// 仕様と使い方は docs/paseo.md。
import { spawn } from "node:child_process";
import { readFileSync, realpathSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { fileURLToPath } from "node:url";

const failure = (id, message) => ({ reply: { jsonrpc: "2.0", id, error: { code: -32000, message } } });

export function createRelay({ foreignOwner }) {
  let listed = false;
  const prompts = new Map(); // 実行中の prompt の要求 id → セッション id

  return {
    fromClient({ id, method, params }) {
      const sessionId = params?.sessionId;
      switch (method) {
        case "session/list":
          listed = true;
          break;
        case "session/prompt":
          prompts.set(id, sessionId);
          break;
        case "session/close":
          if (![...prompts.values()].includes(sessionId)) {
            return { reply: { jsonrpc: "2.0", id, result: {} } };
          }
          break;
        case "session/load":
        case "session/resume": {
          if (listed) return failure(id, "一覧用の接続では、セッションの履歴を読み込みません");
          const owner = foreignOwner(sessionId);
          if (owner !== null) {
            return failure(
              id,
              `セッション ${sessionId} は別の jcode サーバー (PID ${owner}) が開いています。閉じてから開き直してください`,
            );
          }
        }
      }
      return { forward: true };
    },
    fromAgent({ id, method }) {
      if (method === undefined) prompts.delete(id);
    },
  };
}

const readText = (path) => {
  try {
    return readFileSync(path, "utf8");
  } catch {
    return null;
  }
};

const isJcodeProcess = (pid) => readText(`/proc/${pid}/cmdline`)?.includes("jcode") ?? false;

/** SESSION を開いている、SOCKET 以外の jcode プロセスの PID。無ければ null。 */
export function findForeignOwner({ home, socket, isJcode = isJcodeProcess }) {
  return (sessionId) => {
    const owner = Number(readText(join(home, "active_pids", String(sessionId))));
    if (!owner || !isJcode(owner)) return null;
    const servers = Object.values(parse(readText(join(home, "servers.json"))));
    return servers.some((s) => s.socket === socket && s.pid === owner) ? null : owner;
  };
}

const parse = (line) => {
  try {
    return JSON.parse(line) ?? {};
  } catch {
    return {}; // 不正な行のエラー応答は jcode に任せる
  }
};

function main([jcode, socket]) {
  if (!jcode || !socket) {
    console.error("使い方: jcode-acp-shared <jcode> <socket>");
    process.exit(2);
  }
  const home = process.env.JCODE_HOME || join(homedir(), ".jcode");
  const relay = createRelay({ foreignOwner: findForeignOwner({ home, socket }) });
  const child = spawn(jcode, ["--socket", socket, "--no-update", "acp"], { stdio: ["pipe", "pipe", "inherit"] });

  createInterface({ input: process.stdin })
    .on("line", (line) => {
      const { forward, reply } = relay.fromClient(parse(line));
      if (forward) child.stdin.write(line + "\n");
      else process.stdout.write(JSON.stringify(reply) + "\n");
    })
    .on("close", () => child.stdin.end());
  createInterface({ input: child.stdout }).on("line", (line) => {
    relay.fromAgent(parse(line));
    process.stdout.write(line + "\n");
  });

  child.stdin.on("error", () => {}); // jcode が先に終わった場合。終了は close で扱う
  for (const signal of ["SIGTERM", "SIGINT", "SIGHUP"]) process.on(signal, () => child.kill(signal));
  child.on("error", (error) => {
    console.error(`jcode を起動できません: ${error.message}`);
    process.exit(1);
  });
  child.on("close", (code) => {
    process.exitCode = code ?? 1;
    process.stdin.destroy();
  });
}

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) main(process.argv.slice(2));
