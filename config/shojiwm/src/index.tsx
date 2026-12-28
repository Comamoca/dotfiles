import {
  COMPOSITOR,
  backdropSource,
  compileEffect,
  compileLayerEffect,
  dualKawaseBlur,
  computed,
  shaderStage,
  loadShader,
  layerSource,
  type DisplayConfigDraft,
  compilePopupEffect,
  popupSource,
  DefaultComposition,
} from "shoji_wm";
import { createIpcServer } from "shoji_wm/ipc";
import {
  HybridWindowManager,
  WINDOW_STATE_MINIMIZED,
  WINDOW_STATE_MINIMIZE_VISUAL_IDLE,
  WINDOW_STATE_RECT,
} from "./window-manager";
import { createWindowGrid } from "./window-grid";
import { createFlip3D } from "./flip-3d";
import { createOverview } from "./overview";
import { installDragAndDrop } from "./drag-and-drop";
import { bindLidPolicy } from "./lid-policy";
import { createWindowComposition, windowStackOrder } from "./window-composition";
import { isHiddenWindow } from "./hidden-windows";
import {
  captionButtonAt,
  decorationPolicy,
  installFocusFade,
  naturalRootRect,
} from "./md3e/decoration";
import { currentScheme, schemeFrom, setTheme, type Scheme } from "./md3e/theme";
import { installNiriBinds } from "./niri-binds";

// ---------------------------------------------------------------------------
// Comamoca/dotfiles 向けの変更点 (上流の既定の設定 packages/config からの差分)
//   - systemd: 起動時に shojiwm-session.target を start する (shojiwm.nix /
//     home.nix 参照)。dms・emacs デーモン・wl-clip-persist などの
//     graphical-session.target 配下のユニットはこれで起動する。
//   - シェル: shoji-bar-4 ではなく DMS (dms.service)。cliphist の監視も外した
//     (クリップボード履歴は DMS が持つ)。
//   - 出力・入力・カーソルを niri の設定 (config/niri/config.kdl) に揃える。
//   - キーバインドは niri と同じ (./niri-binds.ts)。タイルは niri 風の横スクロール
//     で、カラムへの縦積み (consume / expel) を window-manager.ts に足した。
//   - グローバルな gsettings を書き換える "GTK-CSD-control-buttons" は外した
//     (niri セッションにも残るため)。
//   - fcitx5 は使わない (インストールもしていない)。起動と IM 用の環境変数
//     (QT_IM_MODULE / XMODIFIERS / SDL_IM_MODULE / GLFW_IM_MODULE) を外した。
// ---------------------------------------------------------------------------

COMPOSITOR.env.apply({
  QT_QPA_PLATFORM: "wayland;xcb",
  QT_QPA_PLATFORMTHEME: "qt6ct",
  ELECTRON_OZONE_PLATFORM_HINT: "wayland",
  // niri の environment { XCURSOR_* } と同じ。
  XCURSOR_THEME: "Morino Rinze",
  XCURSOR_SIZE: 75,
});
COMPOSITOR.env.publish();

// 入れ子 (niri の上でウィンドウとして動く winit バックエンド) かどうか。
// ShojiWM は入れ子のとき SHOJI_PUBLISH_ACTIVATION_ENV=off を自分の環境に入れて
// アクティベーション環境の publish を止める (activation_environment.rs の
// disable_by_default)。0 / off / false / 空 は無効の意味。入れ子でこの設定を
// 読み込んだときに、niri セッションの systemd 環境・graphical-session.target・
// org.freedesktop.Notifications (DMS) を横取りしないよう、セッション用の
// プロセスはすべてこれで止める。
const NESTED = (() => {
  const value = COMPOSITOR.env.get("SHOJI_PUBLISH_ACTIVATION_ENV");
  return value !== undefined && ["", "0", "off", "false"].includes(value.toLowerCase());
})();

// graphical-session.target 配下のユーザーユニットを起動する。ShojiWM 自身も
// アクティベーション環境を publish するが、その完了と順序が保証されないので、
// ここで渡してから target を start する (未設定の変数は渡さない)。
// 停止はセッションスクリプト (shojiwm.nix の shojiwm-systemd-session) が行う。
//
// XDG_SESSION_ID / XDG_SESSION_PATH / XDG_SEAT / XDG_SEAT_PATH / XDG_VTNR /
// XDG_SESSION_CLASS も渡す。niri-session は `systemctl --user import-environment`
// でログインマネージャの環境を丸ごと取り込むので、user manager には前回の niri
// セッションの XDG_SESSION_ID が残っている。これを更新しないと DMS が
// loginctl.terminate で古いセッションを終了しに行き、ログアウトできない
// (DMS の loginctl マネージャは起動時に XDG_SESSION_ID からセッションを
// 解決する)。XDG_SESSION_PATH は SDDM が渡す DisplayManager のセッション ID。
if (!NESTED) {
  COMPOSITOR.process.once("systemd-session", {
    command: [
      "sh",
      "-c",
      [
        "vars=",
        "for v in WAYLAND_DISPLAY DISPLAY SHOJIWM_SOCKET XDG_CURRENT_DESKTOP XDG_SESSION_DESKTOP XDG_SESSION_TYPE XDG_SESSION_ID XDG_SESSION_PATH XDG_SEAT XDG_SEAT_PATH XDG_VTNR XDG_SESSION_CLASS; do",
        '  if [ -n "$(printenv "$v")" ]; then vars="$vars $v"; fi',
        "done",
        // DMS_FORCE_EXTWS=1: DMS に ext-workspace でワークスペースを表示させる。
        "dbus-update-activation-environment --systemd $vars DMS_FORCE_EXTWS=1",
        "exec systemctl --user start shojiwm-session.target",
      ].join("\n"),
    ],
    runPolicy: "once-per-session",
  });
}

COMPOSITOR.cursor.configure({
  // niri の cursor { xcursor-theme / xcursor-size } と同じ。
  theme: "Morino Rinze",
  size: 75,
});

// Closing the lid does what logind.conf says ("logind"); set onBattery or
// onExternalPower to "suspend", "hibernate", "ignore", ... to choose. While it
// is shut with another display on, the built-in panel stays dark. See
// ./lid-policy.ts for the callbacks and the guards against a stuck lid switch.
// niri セッションと同じ動作にするため、どちらも logind.conf (configuration.nix)
// に任せる。
bindLidPolicy({
  onBattery: "logind",
  onExternalPower: "logind",
  internalPanelOff: true,
});

// Material 3 Expressive frames (./md3e) for clients that want server-side
// decorations; the rest keep their own and get our corners and shadow.
COMPOSITOR.window.decoration.configure(decorationPolicy);
installFocusFade();

// GTK 3 applications (Thunar, ...) choose between their own title bar and
// ours once, at startup, from this default alone: "server" drops theirs.
// Firefox and GTK header bars still ask for CSD, and the policy above keeps
// honoring that. Forcing "server" on Firefox makes it re-request CSD over and
// over (ShojiWM stops answering after a few, but this loop once pinned
// Firefox's CPU) and leaves two title bars.
COMPOSITOR.window.decoration.kdeDefaultMode(() => "server");

// enable triple buffer mode for massive performance
COMPOSITOR.rendering.framePacing = "throughput";

// select your GPU
COMPOSITOR.gpu.selectRender(gpus => gpus.find(gpu => gpu.bootVga));

const HYBRID_WINDOW_MANAGER = new HybridWindowManager(naturalRootRect);

// Window switcher (Super+Tab): "flip-3d" stacks the windows in 3D
// (./flip-3d.tsx), "grid" lays them out side by side (./window-grid.tsx).
const WINDOW_SWITCHER_STYLE = "flip-3d" as "flip-3d" | "grid";
const WINDOW_SWITCHER = (
  WINDOW_SWITCHER_STYLE === "grid" ? createWindowGrid : createFlip3D
)({
  windowManager: HYBRID_WINDOW_MANAGER,
  stackOrder: (window) => windowStackOrder(HYBRID_WINDOW_MANAGER, window),
  // The grid's selected card: its title bar buttons work.
  titlebarButtonAt: captionButtonAt,
});

// Overview (Super+O or four fingers up): all workspaces of the monitor under
// the cursor from further away (./overview.tsx).
const OVERVIEW = createOverview({
  windowManager: HYBRID_WINDOW_MANAGER,
  stackOrder: (window) => windowStackOrder(HYBRID_WINDOW_MANAGER, window),
});

// dotfiles: niri のホットコーナーと同じく、カーソルを画面の左上の角に当てると
// 開き、もう一度当てると閉じる。
OVERVIEW.bindHotCorner();

// Drag and drop: the dragged image on a card with the action and the kind of
// data, flying back when a drop is refused (./drag-and-drop.tsx).
installDragAndDrop();
COMPOSITOR.rendering.composition = (output) =>
  OVERVIEW.compose(output) ?? WINDOW_SWITCHER.compose(output) ?? <DefaultComposition />;

// The switcher and the overview draw windows into textures of their own, where
// there is no backdrop to blur. Window backdrop effects end with this stage so
// they can fade back in afterwards.
const blurSuspended = computed(
  () => WINDOW_SWITCHER.blurSuspended() || OVERVIEW.blurSuspended(),
);
const backdropStrength = computed(() =>
  Math.min(WINDOW_SWITCHER.backdropStrength(), OVERVIEW.backdropStrength()),
);
const backdropFade = () =>
  shaderStage(loadShader("./src/effect/backdrop-fade.frag"), {
    uniforms: { strength: backdropStrength },
  });
const HOT_RELOAD_WINDOW_MANAGER_STATE = "config.hybrid-window-manager";
const HOT_RELOAD_THEME = "config.md3e-theme";

COMPOSITOR.onDisable((event) => {
  if (event.isReloading) {
    const snapshot = HYBRID_WINDOW_MANAGER.snapshot();
    event.persist(HOT_RELOAD_WINDOW_MANAGER_STATE, snapshot);
    event.persist(HOT_RELOAD_THEME, currentScheme.peek());
  }
  HYBRID_WINDOW_MANAGER.dispose();
});

COMPOSITOR.onEnable((event) => {
  if (event.isReloading) {
    const theme = event.restore<Scheme>(HOT_RELOAD_THEME);
    if (theme) {
      setTheme(theme);
    }
    const snapshot = event.restore<
      ReturnType<typeof HYBRID_WINDOW_MANAGER.snapshot>
    >(HOT_RELOAD_WINDOW_MANAGER_STATE);
    if (snapshot) {
      HYBRID_WINDOW_MANAGER.restore(snapshot);
    }
  }
});

// ---------------------------------------------------------------------------
// External IPC: expose the workspace layout to clients such as the bar.
//   workspaces.get           -> WorkspacesView                     (request/response)
//   workspaces.switch        { direction: -1 | 1 }                 (command)
//   workspaces.activate      { monitor: string, index: number }    (command)
//   workspaces.toggleTiling  { monitor?: string }                  (command)
//   workspaces.changed       -> WorkspacesView                     (broadcast)
//   windows.activate         { windowId: string }                  (command)
//   dock.proximity           { monitor: string, inside: bool }    (broadcast)
//   theme.set                { dark, primary, surface, ... }       (command)
// ---------------------------------------------------------------------------
const WORKSPACE_IPC = createIpcServer();

// dotfiles: 入れ子で試すときだけ、IPC から窓の配置を読み、WM の操作を呼べるように
// する (キー入力を送らずに niri-binds.ts の操作を検証するため)。
//   debug.windows                      -> [{ id, appId, title, focused, rect }]
//   debug.action { name, args? }       -> HybridWindowManager[name](...args)
//   debug.focus { appId }              -> その窓に focusOnRequest() (ユーザーが選んだ
//                                         扱いにして、以後の focus() を通す)
//   debug.summon { appId }             -> HybridWindowManager.summonWindow (scratchpad)
if (NESTED) {
  WORKSPACE_IPC.handle("debug.summon", (params) => {
    const { appId } = params as { appId: string };
    const window = HYBRID_WINDOW_MANAGER.listWindows().find(
      (current) => current.appId() === appId,
    );
    if (window) {
      HYBRID_WINDOW_MANAGER.summonWindow(window);
      scheduleWorkspaceBroadcast();
    }
    return window !== undefined;
  });
  WORKSPACE_IPC.handle("debug.focus", (params) => {
    const { appId } = params as { appId: string };
    const window = HYBRID_WINDOW_MANAGER.listWindows().find(
      (current) => current.appId() === appId,
    );
    window?.focusOnRequest();
    return window !== undefined;
  });
  WORKSPACE_IPC.handle("debug.windows", () =>
    HYBRID_WINDOW_MANAGER.listWindows().map((window) => ({
      id: window.id,
      appId: window.appId(),
      title: window.title(),
      focused: window.isFocused(),
      minimized: window.state[WINDOW_STATE_MINIMIZED](),
      z: HYBRID_WINDOW_MANAGER.getWindowZIndex(window)(),
      rect: window.state[WINDOW_STATE_RECT](),
    })),
  );
  WORKSPACE_IPC.handle("debug.action", (params) => {
    const { name, args = [] } = params as { name: string; args?: unknown[] };
    const target = HYBRID_WINDOW_MANAGER as unknown as Record<
      string,
      (...values: unknown[]) => unknown
    >;
    if (typeof target[name] !== "function") {
      throw new Error(`unknown action: ${name}`);
    }
    target[name].apply(HYBRID_WINDOW_MANAGER, args);
    scheduleWorkspaceBroadcast();
    return true;
  });
}
let lastWorkspacesJson = "";
let workspaceBroadcastQueued = false;

function broadcastWorkspaces() {
  const view = HYBRID_WINDOW_MANAGER.viewForIpc();
  const json = JSON.stringify(view);
  if (json === lastWorkspacesJson) {
    return;
  }
  lastWorkspacesJson = json;
  WORKSPACE_IPC.broadcast("workspaces.changed", view);
}

function reconfigureProtocolWorkspaces() {
  COMPOSITOR.workspace.reconfigure();
}

// Coalesce many state mutations within one tick into a single diffed broadcast.
function scheduleWorkspaceBroadcast() {
  // Protocol state must be staged before the current runtime response is
  // written; otherwise key bindings/Waybar activations only reach external
  // bars on a later, unrelated runtime request.
  reconfigureProtocolWorkspaces();
  if (workspaceBroadcastQueued) {
    return;
  }
  workspaceBroadcastQueued = true;
  void Promise.resolve().then(() => {
    workspaceBroadcastQueued = false;
    broadcastWorkspaces();
  });
}

// Workspaces a bar asked to create (by number). The view lists only
// workspaces with windows plus the active one, so these are listed as well
// until they show up there on their own.
const requestedWorkspaces = new Map<string, Set<number>>();

COMPOSITOR.workspace.configure(() => {
  const view = HYBRID_WINDOW_MANAGER.viewForIpc();
  return {
    groups: view.monitors.map((monitor) => {
      const listed = new Set(monitor.workspaces.map((workspace) => workspace.index));
      const requested = requestedWorkspaces.get(monitor.name) ?? new Set();
      for (const index of requested) {
        if (listed.has(index)) {
          requested.delete(index);
        }
      }
      const workspaces = [
        ...monitor.workspaces,
        ...[...requested].map((index) => ({ index, active: false, windowCount: 0 })),
      ].sort((a, b) => a.index - b.index);
      return {
        id: monitor.name,
        outputs: [monitor.name],
        workspaces: workspaces.map((workspace) => ({
          id: `${monitor.name}:${workspace.index}`,
          name: String(workspace.index),
          coordinates: [Math.max(0, workspace.index - 1)],
          active: workspace.active,
          hidden:
            !workspace.active &&
            workspace.windowCount === 0 &&
            !requested.has(workspace.index),
        })),
      };
    }),
  };
});

// ext-workspace `create_workspace`: the name is the workspace number.
COMPOSITOR.workspace.event.onCreate((event) => {
  const index = Number(event.name);
  if (!event.groupId || !Number.isInteger(index) || index < 1) {
    return;
  }
  const requested = requestedWorkspaces.get(event.groupId) ?? new Set<number>();
  requested.add(index);
  requestedWorkspaces.set(event.groupId, requested);
  scheduleWorkspaceBroadcast();
});

COMPOSITOR.workspace.event.onActivate((event) => {
  const [monitor, rawIndex] = event.workspaceId.split(":");
  const index = Number(rawIndex);
  if (!monitor || !Number.isInteger(index) || index < 1) {
    return;
  }
  HYBRID_WINDOW_MANAGER.activate(monitor, index);
  scheduleWorkspaceBroadcast();
});

// The color scheme of the frames, sent by shoji-bar-4 (./md3e/theme.ts).
WORKSPACE_IPC.handle("theme.set", (params) => {
  const scheme = schemeFrom(params);
  if (scheme) {
    setTheme(scheme);
  }
});

WORKSPACE_IPC.handle("workspaces.get", () =>
  HYBRID_WINDOW_MANAGER.viewForIpc(),
);
WORKSPACE_IPC.handle("workspaces.switch", (params) => {
  const direction = (params as { direction?: number } | undefined)?.direction;
  HYBRID_WINDOW_MANAGER.switchWorkspace(direction === -1 ? -1 : 1);
  scheduleWorkspaceBroadcast();
});
WORKSPACE_IPC.handle("workspaces.activate", (params) => {
  const request = params as { monitor?: string; index?: number } | undefined;
  if (request?.monitor && typeof request.index === "number") {
    HYBRID_WINDOW_MANAGER.activate(request.monitor, request.index);
    scheduleWorkspaceBroadcast();
  }
});
WORKSPACE_IPC.handle("workspaces.toggleTiling", (params) => {
  const monitor = (params as { monitor?: string } | undefined)?.monitor;
  if (monitor) {
    HYBRID_WINDOW_MANAGER.toggleWorkspaceTilingForMonitor(monitor);
  } else {
    HYBRID_WINDOW_MANAGER.toggleCurrentWorkspaceTiling();
  }
  scheduleWorkspaceBroadcast();
});
WORKSPACE_IPC.handle("windows.activate", (params) => {
  const windowId = (params as { windowId?: string } | undefined)?.windowId;
  if (typeof windowId === "string") {
    HYBRID_WINDOW_MANAGER.activateWindowById(windowId);
    scheduleWorkspaceBroadcast();
  }
});

// ---------------------------------------------------------------------------
// Dock proximity: watch the pointer and broadcast enter/leave for the bottom
// strip of each monitor. The bar uses this in place of a layer-shell trigger
// surface (which would otherwise capture clicks meant for the windows below).
// ---------------------------------------------------------------------------
// Two thresholds with hysteresis:
//   - SHOW: pointer must be in the bottom 10px to trigger reveal
//   - HIDE: once visible, pointer must leave the bottom 120px to dismiss
// This gives a precise "reach for the dock" trigger while keeping the dock
// stable once the user is interacting with it (so brushing the cursor a few
// dozen pixels above the dock body does not flicker it away).
const DOCK_SHOW_ZONE_PX = 10;
const DOCK_HIDE_ZONE_PX = 120;
const dockProximityByMonitor = new Map<string, boolean>();

function pointerInBottomStrip(
  monitor: string,
  pointerX: number,
  pointerY: number,
  stripPx: number,
): boolean {
  const output = COMPOSITOR.output.get(monitor);
  if (!output || !output.resolution) {
    return false;
  }
  const width = output.resolution.width / output.scale;
  const height = output.resolution.height / output.scale;
  const left = output.position.x;
  const top = output.position.y;
  const right = left + width;
  const bottom = top + height;
  return (
    pointerX >= left &&
    pointerX < right &&
    pointerY >= bottom - stripPx &&
    pointerY < bottom
  );
}

function nextDockProximity(
  monitor: string,
  pointerX: number,
  pointerY: number,
  onTrackedMonitor: boolean,
): boolean {
  if (!onTrackedMonitor) return false;
  const wasInside = dockProximityByMonitor.get(monitor) === true;
  // While outside, only the narrow show-zone counts (10px).
  // While inside, the wide hide-zone keeps it open (120px).
  return pointerInBottomStrip(
    monitor,
    pointerX,
    pointerY,
    wasInside ? DOCK_HIDE_ZONE_PX : DOCK_SHOW_ZONE_PX,
  );
}

function updateDockProximity(monitor: string, inside: boolean) {
  if (dockProximityByMonitor.get(monitor) === inside) {
    return;
  }
  dockProximityByMonitor.set(monitor, inside);
  WORKSPACE_IPC.broadcast("dock.proximity", { monitor, inside });
}

// Snap-zone preview: broadcast the active snap rect (floating edge zones, or the
// opened tiling slot) to the bar, which renders the rounded preview overlay.
//   snap.preview  { monitor, rect: {x,y,w,h} | null, kind: "floating"|"tiling" }
let lastSnapJson = "";
HYBRID_WINDOW_MANAGER.setSnapPreviewBroadcaster((preview) => {
  const json = JSON.stringify(preview);
  if (json === lastSnapJson) {
    return;
  }
  lastSnapJson = json;
  WORKSPACE_IPC.broadcast("snap.preview", preview);
});

HYBRID_WINDOW_MANAGER.setWorkspaceChangeBroadcaster(() => {
  scheduleWorkspaceBroadcast();
});

COMPOSITOR.onDisable(() => {
  WORKSPACE_IPC.close();
});

if (!NESTED) {
  // 夜間の色温度。niri の spawn-at-startup "wlsunset" "-t" "5500" と同じ。
  COMPOSITOR.process.service("wlsunset", {
    command: ["wlsunset", "-t", "5500"],
    restart: "on-failure",
  });
}

// シェルは DMS (DankMaterialShell)。niri と同じく systemd の dms.service で動かし、
// 起動は上の "systemd-session" が start する graphical-session.target に任せる
// (dms.service は WantedBy=graphical-session.target)。DMS は ShojiWM を
// コンポジタとして認識しないので、ワークスペース表示は DMS_FORCE_EXTWS=1 で
// ext-workspace (COMPOSITOR.workspace.configure) を使わせる。この変数も
// "systemd-session" が systemd の環境へ渡し、セッションスクリプトが終了時に消す。

// Screen sharing: the portal asks which screen or window to share in its own
// window (DMS has no picker for ShojiWM).
// How often a screencast captures. "auto" follows the app: OBS set to 60 fps
// costs 60 captures a second, not one per refresh. "max" captures every
// refresh. The next screencast to start picks up a change.
COMPOSITOR.portal.screencast = { maxFps: "auto" };

// niri と同じキーバインド (./niri-binds.ts)。
installNiriBinds({
  wm: HYBRID_WINDOW_MANAGER,
  broadcast: scheduleWorkspaceBroadcast,
  openWindowSwitcher: (monitor) => WINDOW_SWITCHER.open(monitor),
  toggleOverview: (monitor) => OVERVIEW.toggle(monitor),
});

let profileEnabled = false;
COMPOSITOR.key.bind("profile", "Super+Shift+T", () => {
  profileEnabled = !profileEnabled;
  COMPOSITOR.debug.enableProfile(profileEnabled);
});

let damageBlink = false;
COMPOSITOR.key.bind("damage-blink", "Super+Shift+D", () => {
  damageBlink = !damageBlink;
  COMPOSITOR.debug.damageBlink = damageBlink;
});

COMPOSITOR.output.configure((context) => {
  const display: DisplayConfigDraft = {};
  // bin/scripts/niri-display-layout.sh (wlr-randr) と同じ配置:
  // 内蔵パネル eDP-1 (1920x1080, scale 1.25 = 論理 1536x864) を左に置いて
  // 下端を揃え、外部ディスプレイ (2560x1440, scale 1) をその右に置く。
  // 外部の DP コネクタ名はドックによって DP-1 / DP-2 と変わるので名前で決めない。
  const INTERNAL = "eDP-1";
  const INTERNAL_LOGICAL = { width: 1536, height: 864 };
  const EXTERNAL_HEIGHT = 1440;
  const externals = context.connected
    .map((output) => output.name)
    .filter((name) => name !== INTERNAL);

  display[INTERNAL] = {
    mode: "extend",
    resolution: "best",
    position:
      externals.length > 0
        ? { x: 0, y: EXTERNAL_HEIGHT - INTERNAL_LOGICAL.height }
        : { x: 0, y: 0 },
    scale: 1.25,
  };
  externals.forEach((name, index) => {
    display[name] = {
      mode: "extend",
      resolution: "best",
      // 1 台目だけ内蔵パネルの右に固定し、2 台目以降は自動配置に任せる。
      position: index === 0 ? { x: INTERNAL_LOGICAL.width, y: 0 } : "auto",
      scale: 1,
    };
  });

  return display;
});

COMPOSITOR.input.configure((input, _context) => {
  // niri の input {} と同じ値 (jp 配列 + ctrl:nocaps、タップ、dwt、ナチュラル
  // スクロール、加速 0.4 / 0.5)。
  input.global = {
    touchpad: {
      tapToClick: true,
      naturalScroll: true,
      scrollMethod: "twoFinger",
      disableWhileTyping: true,
      pointerAccel: 0.4,
    },
    pointer: {
      pointerAccel: 0.5,
      accelProfile: "adaptive",
      motionSpace: "logical",
    },
    keyboard: {
      layout: "jp",
      options: "ctrl:nocaps",
    },
  };
});

HYBRID_WINDOW_MANAGER.configureWorkspaceGestureSpeed({
  workspaceScrollFactor: 1.5,
  workspaceScrollKineticFactor: 1,
  workspaceSwitchFactor: 1,
  workspaceSwitchVelocityFactor: 1,
  // At or below this scroll speed (logical px/s) the workspace scroll
  // catches on tile snap positions (fully-on-screen edges; center for
  // maximized tiles). 0 disables snapping.
  workspaceScrollSnapMaxVelocity: 600,
  // Finger travel (logical px) needed to break out of a caught position.
  workspaceScrollSnapBreakoutPx: 48,
});

// Blur behind the regions clients ask for (ext-background-effect). Off while
// the window switcher or the overview is shown, then faded back in like the window backdrops.
const BACKGROUND_BLUR = compileEffect({
  input: backdropSource(),
  capturePadding: 24,
  invalidate: { kind: "on-source-damage-box", damagePadding: 8 },
  alpha: "preserve",
  // The shader after the blur reads its quarter-size result directly, instead
  // of one scaled back up to full resolution first. "auto" does so only while
  // the shader looks the same either way; true allows it for any shader.
  optimize: { lowResolutionInput: "auto" },
  pipeline: [dualKawaseBlur({ radius: 4, passes: 2, scale: 0.25 }), backdropFade()],
});
COMPOSITOR.effect.background_effect = computed(() =>
  blurSuspended() ? null : BACKGROUND_BLUR,
);

const LAYER_BLUR_MASK = compileLayerEffect({
  input: backdropSource(),
  capturePadding: 24,
  invalidate: { kind: "on-source-damage-box", damagePadding: 8 },
  // The mask stage intentionally outputs transparency (the blur is clipped
  // to the layer's own alpha), so the pipeline's alpha must survive the
  // finish/display passes instead of being forced opaque.
  alpha: "preserve",
  // As for BACKGROUND_BLUR; the mask itself stays at full resolution.
  optimize: { lowResolutionInput: "auto" },
  pipeline: [
    dualKawaseBlur({ radius: 4, passes: 2, scale: 0.25 }),
    shaderStage(loadShader("./src/effect/layer-blur-mask.frag"), {
      textures: {
        layer_mask: layerSource(),
      },
      uniforms: {
        opacity_threshold: 0.25,
        mask_feather: 0.04,
      },
    }),
  ],
});

COMPOSITOR.effect.layer = (layer) => {
  const namespace = layer.namespace();
  // Nothing is behind the wallpaper.
  // dotfiles: DMS の壁紙レイヤー (dms:wallpaper / dms:blurwallpaper) も除く。
  // ninix-kagari (伺か) のキャラクター・バルーンは出力全体を覆う透明な
  // レイヤーなので、背後をぼかすと全画面ぶんの blur が毎回走るうえ、
  // 半透明の縁がにじむ。SSP と同じく素のまま重ねる。
  if (
    namespace === "shoji-bar-4-wallpaper" ||
    namespace === "no_blur" ||
    namespace === "dms:wallpaper" ||
    namespace === "dms:blurwallpaper" ||
    namespace === "ninix-kagari"
  ) {
    return {};
  }

  return {
    behind: LAYER_BLUR_MASK,
  };
};

const POPUP_BLUR = compilePopupEffect({
  input: backdropSource(),
  capturePadding: 4 * 2 * 2 + 24 + 32,
  invalidate: { kind: "on-source-damage-box", damagePadding: 8 },
  // The mask stage intentionally outputs transparency (the blur is clipped
  // to the layer's own alpha), so the pipeline's alpha must survive the
  // finish/display passes instead of being forced opaque.
  alpha: "preserve",
  // As for BACKGROUND_BLUR; the mask itself stays at full resolution.
  optimize: { lowResolutionInput: "auto" },
  pipeline: [
    dualKawaseBlur({ radius: 4, passes: 2, scale: 0.25 }),
    shaderStage(loadShader("./src/effect/layer-blur-mask.frag"), {
      textures: {
        layer_mask: popupSource(),
      },
      uniforms: {
        opacity_threshold: 0.25,
        mask_feather: 0.04,
      },
    }),
  ],
});

COMPOSITOR.effect.popup = (popup) => {
  if (popup.parentKind === "window") {
    return {};
  }

  return {
    behind: POPUP_BLUR,
  };
};

// Chromium-family clients repaint their CSD shadow margins as transparent
// black — while still declaring the whole surface opaque — the moment they
// send set_minimized, assuming the surface will never be shown again. Honoring
// that declaration skips blending and paints the margins as a solid black
// ring during the minimize animation.
const isChromiumFamily = (appId: string): boolean => {
  const id = appId.toLowerCase();
  return (
    id.includes("chrome") || id.includes("chromium") || id.includes("electron")
  );
};

// GTK3 tooltips (waybar) declare their whole rect opaque despite transparent
// rounded corners, which paints the corners as a solid fill and culls the
// behind-blur. Ignore the declaration for layer-shell popups.
COMPOSITOR.rendering.surfacePolicy = (surface) => {
  if (surface.kind === "popup" && surface.parentKind === "layer") {
    return { opaqueRegion: "ignore" };
  }
  if (surface.kind === "toplevel") {
    const window = surface.window;
    // Minimized only: the restore animation fades in from opacity 0, so the
    // few frames where a stale black-margin buffer could still be on screen
    // after unminimize are effectively invisible.
    if (
      isChromiumFamily(window.appId() ?? "") &&
      (window.state[WINDOW_STATE_MINIMIZED]() ||
        window.state[WINDOW_STATE_MINIMIZE_VISUAL_IDLE]())
    ) {
      return { opaqueRegion: "ignore" };
    }
  }
  return null;
};

COMPOSITOR.event.onOpen((window) => {
  if (isHiddenWindow(window)) {
    return;
  }
  HYBRID_WINDOW_MANAGER.onOpen(window);
});

COMPOSITOR.event.onInitialConfigure((window) => {
  if (isHiddenWindow(window)) {
    return;
  }
  HYBRID_WINDOW_MANAGER.onInitialConfigure(window);
});

COMPOSITOR.event.onFirstCommit((window) => {
  if (isHiddenWindow(window)) {
    return;
  }
  HYBRID_WINDOW_MANAGER.onFirstCommit(window);
  scheduleWorkspaceBroadcast();
});

COMPOSITOR.event.onStartClose((window) => {
  HYBRID_WINDOW_MANAGER.onStartClose(window);
  scheduleWorkspaceBroadcast();
});

COMPOSITOR.event.onClose((window) => {
  HYBRID_WINDOW_MANAGER.onClose(window);
  scheduleWorkspaceBroadcast();
});

COMPOSITOR.event.onFocus((window, focused) => {
  if (isHiddenWindow(window)) {
    return;
  }
  HYBRID_WINDOW_MANAGER.onFocus(window, focused);
  if (focused) {
    HYBRID_WINDOW_MANAGER.recordFocus(window.id);
    scheduleWorkspaceBroadcast();
  }
});

COMPOSITOR.event.onPointerMove((event) => {
  HYBRID_WINDOW_MANAGER.onPointerMove(event);

  // Dock proximity: update only the monitor the pointer is currently on,
  // and emit "leave" for other monitors that were previously inside. The
  // narrow/wide threshold is hysteretic per current state.
  const pointerX = event.position.x;
  const pointerY = event.position.y;
  for (const monitor of COMPOSITOR.output.list) {
    const inside = nextDockProximity(
      monitor,
      pointerX,
      pointerY,
      monitor === event.outputName,
    );
    updateDockProximity(monitor, inside);
  }
});

COMPOSITOR.event.onGestureSwipe((event) => {
  if (OVERVIEW.onGestureSwipe(event)) {
    return;
  }
  HYBRID_WINDOW_MANAGER.onGestureSwipe(event);
  scheduleWorkspaceBroadcast();
});

COMPOSITOR.event.onOutputChange((event) => {
  HYBRID_WINDOW_MANAGER.onOutputChange(event);
  scheduleWorkspaceBroadcast();
});

COMPOSITOR.event.onCreateLayer(() => {
  HYBRID_WINDOW_MANAGER.refreshUsableAreaLayouts();
});

COMPOSITOR.event.onUpdateLayer(() => {
  HYBRID_WINDOW_MANAGER.refreshUsableAreaLayouts();
});

COMPOSITOR.event.onDestroyLayer(() => {
  HYBRID_WINDOW_MANAGER.refreshUsableAreaLayouts();
});

COMPOSITOR.event.onWindowResize((event) => {
  HYBRID_WINDOW_MANAGER.onWindowResize(event);
});

COMPOSITOR.pointer.bindWindowMoveModifier("Super");
COMPOSITOR.pointer.bindWindowResizeModifier("Super");
COMPOSITOR.cursor.bindAppLockIgnoreModifier("Super");

COMPOSITOR.event.onWindowMove((event) => {
  HYBRID_WINDOW_MANAGER.onWindowMove(event);
});

COMPOSITOR.event.onWindowMaximizeRequest((event) => {
  HYBRID_WINDOW_MANAGER.onWindowMaximizeRequest(event);
});

COMPOSITOR.event.onWindowMinimizeRequest((event) => {
  HYBRID_WINDOW_MANAGER.onWindowMinimizeRequest(event);
});

COMPOSITOR.event.onWindowFullscreenRequest((event) => {
  HYBRID_WINDOW_MANAGER.onWindowFullscreenRequest(event);
});

COMPOSITOR.event.onWindowActivateRequest((event) => {
  HYBRID_WINDOW_MANAGER.onWindowActivateRequest(event);
  scheduleWorkspaceBroadcast();
});

COMPOSITOR.window.composition = createWindowComposition(
  HYBRID_WINDOW_MANAGER,
  { blurSuspended, isSelected: WINDOW_SWITCHER.isSelected },
);

export default COMPOSITOR;
