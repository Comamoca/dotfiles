// dotfiles: niri の binds (config/niri/config.kdl) を ShojiWM で再現する。
//
// niri のアクション名ごとに HybridWindowManager の操作へ対応させている。
// カラム (縦積み) とその幅・高さの操作は window-manager.ts の "dotfiles: niri 風カラム"
// で実装した。niri に無い ShojiWM 側の操作 (Super+Tab の切り替え、Super+S の
// フローティングモード、オーバービュー) は、niri のキーと重ならない位置に残している。
//
// niri と違うところ:
//   - Mod+Shift+R (switch-preset-window-height) は ShojiWM 本体の設定リロードに
//     固定されていて上書きできない。Mod+Shift+Q (終了) も本体側。
//   - Mod+BracketLeft は niri の設定で jcode (Super+bracketleft) と
//     consume-or-expel-window-left の 2 つに割り当たっている。先に書かれた jcode を
//     採った。
//   - Mod+Shift+Slash (show-hotkey-overlay) に相当するものは無い。
//   - Print は DMS の screenshot UI (dms screenshot) を開く。Alt+Print は DMS の
//     window モードが Hyprland / Mango / niri 専用なので、niri の screenshot-window
//     相当を grim でフォーカス中の窓の矩形に対して行う。
//   - Mod+Shift+E / Ctrl+Alt+Delete は niri-logout.sh ではなく `shoji_wm --quit`
//     (セッションスクリプトが graphical-session.target を止める)。
//   - 一番上のワークスペースでの move-column-to-workspace-up (Mod+Shift+P など) は、
//     上に新しいワークスペースを足してそこへ移す (niri では何も起きない)。
//     移すカラムしか無いワークスペースでは何もしない。
import { COMPOSITOR, type WaylandWindow } from "shoji_wm";
import { type HybridWindowManager, WINDOW_STATE_RECT } from "./window-manager";

export interface NiriBindsContext {
  wm: HybridWindowManager;
  /** ワークスペースの並びが変わったことをバーへ知らせる。 */
  broadcast: () => void;
  openWindowSwitcher: (monitor: string) => void;
  toggleOverview: (monitor: string) => void;
}

const HOME = COMPOSITOR.env.get("HOME") ?? "/home/coma";

export function installNiriBinds(context: NiriBindsContext) {
  const { wm, broadcast } = context;

  const bind = (
    id: string,
    shortcut: string | string[],
    handler: () => void,
    options?: Parameters<typeof COMPOSITOR.key.bind>[3],
  ) => {
    const shortcuts = Array.isArray(shortcut) ? shortcut : [shortcut];
    shortcuts.forEach((key, index) => {
      COMPOSITOR.key.bind(
        shortcuts.length === 1 ? `niri.${id}` : `niri.${id}.${index}`,
        key,
        handler,
        options,
      );
    });
  };
  const after = (action: () => void) => () => {
    action();
    broadcast();
  };
  // niri の cooldown-ms=150 (ホイールの連続入力を間引く)。
  const cooldown = (ms: number, action: () => void) => {
    let last = 0;
    return () => {
      const now = Date.now();
      if (now - last < ms) {
        return;
      }
      last = now;
      action();
    };
  };
  const spawn = (command: string | string[]) => {
    COMPOSITOR.process.spawn({ command });
  };
  const focusedWindow = (): WaylandWindow | undefined =>
    wm.listWindows().find((window) => window.isFocused());

  // --- アプリ -------------------------------------------------------------
  // jcode (niri の Super+Apostrophe / Super+bracketleft は jcode が書き込んだもの)。
  const JCODE = `${HOME}/.local/bin/jcode`;
  bind("jcode-home", "Super+Apostrophe", () => {
    if (focusedWindow()?.appId() === "jcode-desktop") {
      spawn(["wtype", "-M", "ctrl", "-k", "t", "-m", "ctrl"]);
      return;
    }
    COMPOSITOR.process.spawn({
      command: ["kitty", JCODE, "--spawn-hotkey", "cmd+'"],
      cwd: HOME,
    });
  });
  bind("jcode-lython", "Super+BracketLeft", () => {
    COMPOSITOR.process.spawn({
      command: ["kitty", JCODE, "--spawn-hotkey", "cmd+["],
      cwd: `${HOME}/.ghq/github.com/t3tra-dev/lython`,
    });
  });
  bind("terminal", "Super+Return", () => spawn(["alacritty"]));
  bind("rofi-combi", "Super+D", () => spawn(["rofi", "-show", "combi"]));
  bind("rofi-drun", "Super+Space", () => spawn(["rofi", "-show", "drun"]));
  bind("emacs", "Super+E", () => spawn(["emacsclient", "-s", "main", "-c"]));

  // Mod+B: browser-focus-niri.sh と同じ。firefox があればそこへ、無ければ起動。
  bind("browser", "Super+B", () => {
    const browser = wm
      .listWindows()
      .find(
        (window) =>
          window.appId() === "firefox" &&
          !(window.title() ?? "").startsWith("ピクチャー"),
      );
    if (!browser) {
      spawn(["firefox"]);
      return;
    }
    if (!browser.isFocused()) {
      wm.activateWindowById(browser.id);
      broadcast();
    }
  });

  // Mod+W: niri-window-switch.sh と同じ。rofi -dmenu で窓を選んでフォーカス。
  bind("window-switch", "Super+W", () => {
    void (async () => {
      const windows = wm
        .listWindows()
        .filter((window) => !(window.title() ?? "").startsWith("ピクチャー"))
        .sort((a, b) =>
          `${a.appId() ?? ""}\u0000${a.title() ?? ""}`
            .toLowerCase()
            .localeCompare(`${b.appId() ?? ""}\u0000${b.title() ?? ""}`.toLowerCase()),
        );
      if (windows.length === 0) {
        return;
      }
      const result = await COMPOSITOR.process.run({
        command: ["rofi", "-dmenu", "-i", "-p", "Window", "-no-custom", "-format", "i"],
        stdin: windows
          .map((window) => `${window.appId() ?? ""} │ ${window.title() ?? ""}`)
          .join("\n"),
      });
      const index = Number.parseInt(result.stdout.trim(), 10);
      const target = result.success && Number.isInteger(index) ? windows[index] : undefined;
      if (target) {
        // await の後 (入力イベントの外) なので、focus() ではなくユーザーが選んだ
        // 窓として focusOnRequest() でフォーカスを渡す。
        wm.activateWindowById(target.id);
        target.focusOnRequest();
        broadcast();
      }
    })();
  });

  // Mod+T / Mod+O: niri-scratchpad と同じ。無ければ起動 (window-rule で
  // floating)、フォーカスがあれば隠し (最小化)、それ以外はフォーカスのある
  // ワークスペースへ呼び、画面内の一番前に出してフォーカスする (summonWindow)。
  // 一度見つけた窓は id で覚えておく (題名が後で変わっても同じ窓を使う)。
  // id が別の窓に使い回されたときに取り違えないよう、app-id も一緒に覚える。
  const scratchpadIds = new Map<string, { id: string; appId: string | undefined }>();
  const scratchpad = (
    matches: (window: WaylandWindow) => boolean,
    command: string | string[],
  ) => () => {
    const key = JSON.stringify(command);
    const windows = wm.listWindows();
    const remembered = scratchpadIds.get(key);
    const window =
      windows.find(
        (current) =>
          current.id === remembered?.id && current.appId() === remembered.appId,
      ) ?? windows.find(matches);
    if (window) {
      scratchpadIds.set(key, { id: window.id, appId: window.appId() });
    }
    if (!window) {
      spawn(command);
      return;
    }
    if (window.isFocused()) {
      window.minimize();
      return;
    }
    // フォーカスのあるワークスペースへ移し、画面内の一番前に出してフォーカスする。
    wm.summonWindow(window);
    broadcast();
  };
  bind(
    "scratchpad-terminal",
    "Super+T",
    scratchpad(
      (window) => window.appId() === "foot-scratch",
      ["alacritty", "--class", "foot-scratch"],
    ),
  );
  bind(
    "scratchpad-emacs",
    "Super+O",
    scratchpad(
      (window) => window.title() === "emacs-scratch",
      ["emacsclient", "-s", "main", "-c", "-F", '((name . "emacs-scratch"))'],
    ),
  );

  // --- メディアキー (allow-when-locked=true → locked) -----------------------
  // light はこのマシンに無いので brightnessctl にした。
  const media: Array<[string, string, string[], boolean]> = [
    ["volume-up", "XF86AudioRaiseVolume", ["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "0.1+"], true],
    ["volume-down", "XF86AudioLowerVolume", ["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "0.1-"], true],
    ["volume-mute", "XF86AudioMute", ["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"], false],
    ["mic-mute", "XF86AudioMicMute", ["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"], false],
    ["brightness-up", "XF86MonBrightnessUp", ["brightnessctl", "set", "10%+"], true],
    ["brightness-down", "XF86MonBrightnessDown", ["brightnessctl", "set", "10%-"], true],
    ["play", "XF86AudioPlay", ["playerctl", "play-pause"], false],
    ["next", "XF86AudioNext", ["playerctl", "next"], false],
    ["prev", "XF86AudioPrev", ["playerctl", "previous"], false],
  ];
  for (const [id, key, command, repeat] of media) {
    bind(id, key, () => spawn(command), { locked: true, repeat });
  }

  // --- 窓とカラム -------------------------------------------------------------
  bind("close-window", "Super+Q", () => wm.closeFocusedWindow());

  bind("focus-column-left", ["Super+Left", "Super+H"], after(() => wm.focusTile(-1)));
  bind("focus-column-right", ["Super+Right", "Super+L"], after(() => wm.focusTile(1)));
  bind("focus-window-up", ["Super+Up", "Super+K"], () => wm.focusWindowInColumn(-1));
  bind("focus-window-down", ["Super+Down", "Super+J"], () => wm.focusWindowInColumn(1));

  const moveColumnLeft = after(() => wm.moveFocusedTile(-1));
  const moveColumnRight = after(() => wm.moveFocusedTile(1));
  const moveWindowUp = () => wm.moveWindowInColumn(-1);
  const moveWindowDown = () => wm.moveWindowInColumn(1);
  for (const modifier of ["Super+Ctrl", "Super+Shift"]) {
    const name = modifier.replace("+", "-").toLowerCase();
    bind(`move-column-left.${name}`, [`${modifier}+Left`, `${modifier}+H`], moveColumnLeft);
    bind(`move-column-right.${name}`, [`${modifier}+Right`, `${modifier}+L`], moveColumnRight);
    bind(`move-window-up.${name}`, [`${modifier}+Up`, `${modifier}+K`], moveWindowUp);
    bind(`move-window-down.${name}`, [`${modifier}+Down`, `${modifier}+J`], moveWindowDown);
  }

  bind("focus-column-first", "Super+Home", () => wm.focusColumnEdge("first"));
  bind("focus-column-last", "Super+End", () => wm.focusColumnEdge("last"));
  bind("move-column-to-first", "Super+Ctrl+Home", after(() => wm.moveColumnToEdge("first")));
  bind("move-column-to-last", "Super+Ctrl+End", after(() => wm.moveColumnToEdge("last")));

  const monitorDirections: Array<["left" | "right" | "up" | "down", string, string]> = [
    ["left", "Left", "H"],
    ["right", "Right", "L"],
    ["up", "Up", "K"],
    ["down", "Down", "J"],
  ];
  for (const [direction, arrow, letter] of monitorDirections) {
    bind(
      `move-column-to-monitor-${direction}`,
      [`Super+Shift+Ctrl+${arrow}`, `Super+Shift+Ctrl+${letter}`],
      () => wm.moveFocusedColumnToMonitor(direction),
    );
  }

  bind("consume-window-into-column", "Super+Comma", after(() => wm.consumeIntoColumn()));
  bind("expel-window-from-column", "Super+Period", after(() => wm.expelFromColumn()));
  bind("consume-or-expel-window-right", "Super+BracketRight", after(() => wm.consumeOrExpel(1)));

  bind("switch-preset-column-width", "Super+R", () => wm.switchPresetColumnWidth());
  bind("reset-window-height", "Super+Ctrl+R", () => wm.resetWindowHeights());
  bind("maximize-column", "Super+F", () => wm.toggleFullColumn());
  bind("fullscreen-window", "Super+Shift+F", () => wm.toggleFocusedWindowFullscreen());
  bind("center-column", "Super+C", () => wm.centerFocusedColumn());
  bind("toggle-window-floating", "Super+Shift+Space", () => wm.toggleFocusedWindowFloating());
  bind("set-column-width-minus", "Super+Minus", () => wm.adjustColumnWidth(-0.1));
  bind("set-column-width-plus", "Super+Equal", () => wm.adjustColumnWidth(0.1));
  bind("set-window-height-minus", "Super+Shift+Minus", () => wm.adjustWindowHeight(-0.1));
  bind("set-window-height-plus", "Super+Shift+Equal", () => wm.adjustWindowHeight(0.1));

  // --- ワークスペース (niri は縦並び: up = 前、down = 次) ----------------------
  const focusWorkspaceUp = after(() => wm.switchWorkspace(-1));
  const focusWorkspaceDown = after(() => wm.switchWorkspace(1));
  bind("focus-workspace-up", ["Super+P", "Super+Page_Up", "Super+I"], focusWorkspaceUp);
  bind("focus-workspace-down", ["Super+N", "Super+Page_Down", "Super+U"], focusWorkspaceDown);
  bind("focus-workspace-up.wheel", "Super+WheelScrollUp", cooldown(150, focusWorkspaceUp));
  bind("focus-workspace-down.wheel", "Super+WheelScrollDown", cooldown(150, focusWorkspaceDown));

  const moveColumnToWorkspaceUp = () => wm.moveFocusedColumnToWorkspace(-1);
  const moveColumnToWorkspaceDown = () => wm.moveFocusedColumnToWorkspace(1);
  bind(
    "move-column-to-workspace-up",
    ["Super+Shift+P", "Super+Ctrl+Page_Up", "Super+Ctrl+I"],
    moveColumnToWorkspaceUp,
  );
  bind(
    "move-column-to-workspace-down",
    ["Super+Shift+N", "Super+Ctrl+Page_Down", "Super+Ctrl+U"],
    moveColumnToWorkspaceDown,
  );
  bind(
    "move-column-to-workspace-up.wheel",
    "Super+Ctrl+WheelScrollUp",
    cooldown(150, moveColumnToWorkspaceUp),
  );
  bind(
    "move-column-to-workspace-down.wheel",
    "Super+Ctrl+WheelScrollDown",
    cooldown(150, moveColumnToWorkspaceDown),
  );

  bind("move-workspace-up", ["Super+Shift+Page_Up", "Super+Shift+I"], () => wm.moveCurrentWorkspace(-1));
  bind("move-workspace-down", ["Super+Shift+Page_Down", "Super+Shift+U"], () => wm.moveCurrentWorkspace(1));

  // 横ホイールと Shift+縦ホイールでカラムを移る。
  bind("focus-column-right.wheel", ["Super+WheelScrollRight", "Super+Shift+WheelScrollDown"], after(() => wm.focusTile(1)));
  bind("focus-column-left.wheel", ["Super+WheelScrollLeft", "Super+Shift+WheelScrollUp"], after(() => wm.focusTile(-1)));
  bind("move-column-right.wheel", ["Super+Ctrl+WheelScrollRight", "Super+Ctrl+Shift+WheelScrollDown"], moveColumnRight);
  bind("move-column-left.wheel", ["Super+Ctrl+WheelScrollLeft", "Super+Ctrl+Shift+WheelScrollUp"], moveColumnLeft);

  for (let index = 1; index <= 9; index++) {
    bind(`focus-workspace-${index}`, `Super+${index}`, after(() => wm.focusWorkspaceIndex(index)));
    bind(`move-column-to-workspace-${index}`, `Super+Shift+${index}`, () =>
      wm.moveFocusedColumnToWorkspaceIndex(index),
    );
  }

  // --- スクリーンショット ---------------------------------------------------
  // niri の screenshot は保存先が ~/Pictures/Screenshots で、クリップボードにも入る。
  // Print は DMS の screenshot UI を開く (dms screenshot の既定 = region 選択)。
  // ShojiWM は wlr-screencopy と wlr-layer-shell を持つので動く (2026-12-30 実測)。
  // 保存先・クリップボード・通知は DMS の設定に従う。
  bind("screenshot", "Print", () => spawn(["dms", "screenshot"]));
  const screenshotPath =
    '"$HOME/Pictures/Screenshots/Screenshot from $(date +"%Y-%m-%d %H-%M-%S").png"';
  // Alt+Print (niri の screenshot-window)。DMS の window モードは ShojiWM では
  // "window capture requires Hyprland, Mango, or niri" で失敗するので grim で撮る。
  bind("screenshot-window", "Alt+Print", () => {
    const window = focusedWindow();
    if (!window) {
      return;
    }
    const rect = window.state[WINDOW_STATE_RECT]();
    const geometry = `${Math.round(rect.x)},${Math.round(rect.y)} ${Math.round(rect.width)}x${Math.round(rect.height)}`;
    spawn(
      `mkdir -p "$HOME/Pictures/Screenshots" && f=${screenshotPath} && grim -g '${geometry}' "$f" && wl-copy < "$f"`,
    );
  });
  bind("screenshot-region-clipboard", "Super+Shift+S", () =>
    spawn("slurp | grim -g - - | wl-copy"),
  );

  // --- セッション -------------------------------------------------------------
  bind("quit", ["Super+Shift+E", "Ctrl+Alt+Delete"], () => spawn(["shoji_wm", "--quit"]));

  // --- ShojiWM 側の機能 (niri のキーと重ならない位置) --------------------------
  bind("window-switcher", "Super+Tab", () =>
    context.openWindowSwitcher(wm.getCurrentMonitorName()),
  );
  // オーバービュー。中身は上流の既定の設定のもの (src/overview.tsx)。上流は
  // Super+O だが、niri の Mod+O に合わせて Super+O は emacs の scratchpad に
  // してあるので、こちらは Super+Shift+O。
  bind("overview", "Super+Shift+O", () => context.toggleOverview(wm.getCurrentMonitorName()));
  bind("toggle-tiling-mode", "Super+S", after(() => wm.toggleCurrentWorkspaceTiling()));
  bind("toggle-maximize", "Super+M", () => wm.toggleFocusedWindowMaximize());

  // DMS (niri の設定には DMS のキーが無いので、空いているキーに置く)。
  const dms = (...args: string[]) => spawn(["dms", "ipc", "call", ...args]);
  bind("dms-spotlight", "Super+A", () => dms("spotlight", "toggle"));
  bind("dms-clipboard", "Super+V", () => dms("clipboard", "toggle"));
  bind("dms-lock", "Super+Alt+L", () => dms("lock", "lock"));
}
