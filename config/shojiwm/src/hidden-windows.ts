/**
 * dotfiles: 画面に出さない窓 (上流に無い)。
 *
 * アプリが影などの飾りのために作る窓は、普通の窓として届くので、枠と影が付いて
 * 本体の後ろに余計な窓が見える。ここに当たる窓は描画せず、ウィンドウマネージャ
 * にも渡さない (オーバービュー、切り替え、フォーカス移動にも出ない)。
 */
import type { WaylandWindow } from "shoji_wm";

const HIDDEN_WINDOWS: readonly { appId: RegExp; title: RegExp }[] = [
  // honto (Wine): ダイアログの影だけを描く窓
  { appId: /^bookshelf\.exe$/i, title: /^ShadowDialog$/ },
];

/** 描画中に呼ぶと、app-id / title が後から届いたときに描画し直される。 */
export function isHiddenWindow(window: WaylandWindow): boolean {
  const appId = window.appId() ?? "";
  const title = window.title() ?? "";
  return HIDDEN_WINDOWS.some(
    (rule) => rule.appId.test(appId) && rule.title.test(title),
  );
}
