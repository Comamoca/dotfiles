---
name: emacsclient-driven-elisp
description: Use when evaluating or applying Emacs Lisp changes in this dotfiles repository. Emacs runs as a daemon, so all elisp evaluation must go through emacsclient.
---

# Emacs Lisp Evaluation via emacsclient

## Context

This dotfiles setup runs multiple Emacs daemons as systemd units
(`emacs@<name>.service`). When modifying Emacs configuration (`init.el`, files
under `emacs.d/lisp/`, etc.), configuration changes must be applied through the
running daemon.

## Architecture: Named Emacs Daemons

This dotfiles runs multiple independent Emacs daemons via systemd template units
(`emacs@<name>.service`). Each daemon is a fully isolated Emacs process with its
own socket, init directory, and lifecycle.

### Why Multiple Daemons?

- `main` — your daily driver. Manual editing, `M-x` everything.
- `graphical/session` — bound to the Wayland graphical session lifecycle.
  Started/stopped with the desktop session.
- `coding` — sandbox for AI coding agents (OpenCode, etc.) to evaluate elisp,
  reload configs, test snippets — without touching `main`.

Separating `coding` from `main` means agents can freely experiment without
corrupting buffers, breaking undo history, or crashing your primary session.

### How It Works

Each daemon starts via a shared wrapper script (`emacs-daemon <name>`):

```
emacs-daemon main       → --fg-daemon=main       → /run/user/1000/emacs/main       → /tmp/emacsd-main
emacs-daemon coding     → --fg-daemon=coding     → /run/user/1000/emacs/coding     → /tmp/emacsd-coding
emacs-daemon graphical/session → ...              → /run/user/1000/emacs/graphical/session → /tmp/emacsd-graphical/session
```

| Component                             | What it is                                                                                                                           |
| ------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------ |
| `--fg-daemon=<name>`                  | Server name. Determines `$HOME/.emacs.d/server/<name>` socket path (symlinked to the actual socket file in `/run/user/<uid>/emacs/`) |
| `--init-directory=/tmp/emacsd-<name>` | Separate user-emacs-dir per daemon. Prevents autosave / custom.el / elp-area conflicts between instances.                            |
| `--eval (load "...init-loader.el")`   | All daemons share the same `~/.emacs.d/init.el` config tree. Init state is independent per process.                                  |

The systemd template is defined in `home.nix`:

```nix
systemd.user.services."emacs@" = {
  Service = {
    ExecStart = "${emacs-daemon-script} %I";
  };
};
```

Instances are started via `systemctl --user start emacs@<name>` and follow
`graphical-session.target` lifecycle.

### Socket Layout

```
/run/user/1000/emacs/
├── coding              → coding daemon
├── graphical/
│   └── session         → graphical/session daemon
└── main                → main daemon
```

The `-s <name>` flag to `emacsclient` maps directly to these socket names.

## Daemon Targeting Policy (CRITICAL)

Currently running daemons:

| Systemd Unit                      | Socket Name         | Purpose                                   |
| --------------------------------- | ------------------- | ----------------------------------------- |
| `emacs@coding.service`            | `coding`            | **Coding agent use only**                 |
| `emacs@canary.service`            | `canary`            | Canary for config changes                 |
| `emacs-main.service`              | `main`              | User's primary session — **DO NOT TOUCH** |

- **Coding agents MUST target the `coding` daemon** using
  `emacsclient -s coding`.
- **Coding agents MUST NOT evaluate expressions against `main` or
  `graphical/session`**.
- If the `coding` daemon is not running, check with
  `systemctl --user status emacs@coding` — do not fall back to `main`.
- The `main` daemon is **`emacs-main.service`**, a hand-placed unit outside
  home-manager (see the comment above `emacs@coding` in `home.nix`). It is
  deliberately _not_ an `emacs@` instance, so `sd-switch` does not restart it
  together with `emacs@coding` / `emacs@canary` on `home-manager switch`.
  **Never tell anyone to `systemctl --user start|restart emacs@main`.** The
  `emacs@` template instantiates it anyway, and the two units then fight over
  the `main` socket: the loser exits with `Emacs server named "main" already
  running`, and `Restart=on-failure` reloads the whole init every ~15 s forever
  (2026-12-17〜24: ~8 s CPU per attempt, and every attempt rewrote the shared
  `/tmp/emacsd-main/transient/history.el`). To restart main after a switch, the
  user runs `systemctl --user restart emacs-main`.

### Checking Running Daemons

```bash
# List active Emacs daemons
systemctl --user list-units 'emacs@*'

# Check a specific daemon status
systemctl --user status emacs@coding

# List server sockets (alternative check)
ls /run/user/$(id -u)/emacs/
```

## Rule

When asked to evaluate, apply, or test Emacs Lisp changes:

- **Always use `emacsclient`** to evaluate or load elisp.
- **Always specify the target daemon** with `-s <socket-name>` (default is
  `coding`).
- Do **not** start a standalone `emacs` process for evaluation.
- Do **not** leave application of changes to the user; apply them via
  `emacsclient` and verify the result.

## Troubleshooting: `Frames are not in use or not initialized`

The pgtk build (`emacs-git-pgtk`) raises this error from
`check_pgtk_display_info` (`src/pgtkfns.c`) whenever a request needs display
info while the daemon has **no live pgtk frame** — `x_display_list` is only
populated once a graphical frame exists. A systemd-started `coding` daemon that
nobody has opened a window on is exactly that state, so **every**
`emacsclient -s coding -e ...` fails, including `(+ 1 2)`. The form never runs
(verified: a side-effecting form left no trace).

The message is *not* a stale socket. `emacsclient -t` fails the same way (a TTY
frame is not a pgtk frame), and so does a pristine `emacs -Q --fg-daemon`.

Emacs 32 (pgtk) の `server.el` は要求のたびに `pgtk-backend-display-class` を
引数なしで呼ぶため、GUI フレームを 1 枚も持たないデーモンでは `emacsclient -e` が
必ず失敗する (2026-10-30 ビルドで実測)。`emacs.d/init.el` の
`my/pgtk-backend-display-class-safe` がこの経路を潰しているので、今この症状が出たら
**古い init のまま動いている**と判断し、まず `systemctl --user restart emacs@coding` で
デーモンを再起動する。

Fallback, when a restart does not help: give the daemon one hidden frame. After
this, plain `-e` works for the rest of the daemon's life.

```bash
# 1. create a frame and hide it in the same round trip
emacsclient -s coding -c -n --eval '(progn (set-frame-parameter nil (quote visibility) nil) :hidden)'

# 2. verify
emacsclient -s coding -e '(+ 1 2)'   # => 3
emacsclient -s coding -e '(mapcar (lambda (f) (list (framep f) (frame-parameter f (quote visibility)))) (frame-list))'
# => ((pgtk nil) ...)  ← the hidden frame
```

Notes:

- Requires `WAYLAND_DISPLAY` in the *client* environment (the frame is created
  on the client's display). Pass it explicitly when unsure:
  `WAYLAND_DISPLAY=wayland-1 emacsclient ...`.
- This must be redone after every daemon restart (`Restart=on-failure`,
  `sd-switch` on `home-manager switch`, `systemctl --user restart emacs@coding`).
- `visibility nil` keeps the window off screen, but `server-after-make-frame-hook`
  still runs once (dashboard, `exec-path-from-shell`, flycheck scratch tweak).
  That is the same path a normal client connection takes.
- If a `-e` call fails this way mid-task, prefer this over spawning a standalone
  `emacs --batch` process.

## Pre-Flight Syntax Check

Before loading a changed `init.el` or elisp file into a daemon, verify that the
file parses. A single missing parenthesis can prevent the daemon from loading
its configuration.

```bash
# Check parenthesis balance
emacsclient -s coding -e '(with-current-buffer (find-file-noselect "~/.emacs.d/init.el") (check-parens) t)'

# Or try loading the file on the coding daemon first
emacsclient -s coding -e '(load-file "~/.emacs.d/init.el")'
```

If `check-parens` reports an error, fix the imbalance before loading. If
`load-file` fails on the coding daemon, do not load it on `main`.

## Common Commands

```bash
# Reload init.el on the coding daemon
emacsclient -s coding -e '(load-file "~/.emacs.d/init.el")'

# Evaluate an arbitrary expression on the coding daemon
emacsclient -s coding -e '(progn (message "test") t)'

# Load a specific elisp file on the coding daemon
emacsclient -s coding -e '(load-file "~/.emacs.d/lisp/my-file.el")'

# Call a function on the coding daemon
emacsclient -s coding -e '(my-function)'
```

## Verification

After applying changes, verify the expected effect:

1. Check the return value of the `emacsclient` command (`t` indicates success).
2. Inspect variables with
   `emacsclient -s coding -e "(symbol-value '<variable>)"`.
3. Verify functions are defined with
   `emacsclient -s coding -e "(functionp '<function>)"`.
4. Check the `*Messages*` buffer with
   `emacsclient -s coding -e '(with-current-buffer "*Messages*" (buffer-string))'`.

## GUI vs TTY Frames

When modifying frame-related behavior (e.g., `server-after-make-frame-hook`,
dashboard, scratch buffer):

- GUI frames: `(display-graphic-p)` is non-nil.
- TTY frames: `(display-graphic-p)` is nil.
- Test with the actual frame type the user is using.

## Nix Rebuilds

After changing `emacs.nix` or Nix-related Emacs package definitions, the
daemon's package set must be rebuilt:

```bash
home-manager switch --flake .#Home --impure
```

Remind the user to run this (or the equivalent NixOS rebuild) after such a
change.

**switch を先に済ませてからデーモンを再起動する。** `~/.emacs.d/init.el` は
out-of-store symlink なので編集はその場で見えるが、パッケージの load-path は
世代の emacs ラッパに焼かれている。switch 前にデーモンを再起動すると
`Cannot open load file: ... , general` のような `require` の失敗で init が落ち、
`Restart=on-failure` で約 8 秒間隔の再起動ループになる (2027-01-01 実測)。
ループに入ったら `systemctl --user stop emacs@coding` で止めてから switch し、
新しい `emacs-daemon` を指すことを `systemctl --user show emacs@coding -p ExecStart`
で確かめてから start する。

`emacs-main.service` は `%h/.local/libexec/emacs-daemon` を経由するので、switch
後に `systemctl --user restart emacs-main` すれば新しい世代の emacs を拾う。

Then restart the Emacs daemon or reload its configuration as needed.

## Keymap layout (Evil + general.el + Puni)

`emacs.d/init.el` の "Evil のリーダーキー (general.el)" 節がすべての定義。

| 対象 | 結果 |
| ---- | ---- |
| `my/leader-keys` | `SPC` (normal / visual)。既存の `SPC` バインディングは残る |
| `my/global-leader-keys` | `M-SPC` (global map)。もと `cycle-spacing` だった |
| `SPC p s b S B u x t r w c` | Puni の各コマンド |
| Insert state | `M-]` slurp, `M-[` barf, `C-c (` wrap round, `C-c {` wrap curly |

- Puni は `puni-global-mode` で全バッファ有効 (`prog-mode-hook` 版と同じ狙い)。
- `which-key-mode` はこの Emacs (32.0.50) では既定 nil。`leaf which-key` の
  `:config` で明示的に有効にしている。`after-init-hook` に置くと init.el を
  `load-file` で読み直したときに有効にならないので使わない。
- `evil-want-C-u-scroll` は `leaf evil` の `:init` に置く (展開順は `:init` →
  `require` → `:config`)。evil を読み直すまで効かないので再起動が必要。

## ddskk の確定キー

- `skk-kakutei-key` は 1 キーしか持てない (`"\C-k"` にしてある)。別のキーも
  確定にしたいときは `skk-j-mode-map` に個別に `define-key` する。
  変換中 (▽/▼) の `C-j` は `(define-key skk-j-mode-map (kbd "C-j") #'skk-kakutei)`
  で確定のみ (改行しない)。
- evil の insert state map は `C-j` を束縛していないので、`skk-j-mode-map` の
  束縛がそのまま効く。束縛しないと `C-j` はモードの `newline-and-indent` に落ち、
  ddskk の advice が確定はするが改行も入る。
- `minibuffer-local-map` などでは `C-j` は `exit-minibuffer` なので触らない。
