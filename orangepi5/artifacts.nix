{ pkgs, ... }:

# エージェントが作った HTML などを他の端末から見るための静的配信。
#
# - static-web-server が 127.0.0.1:8090 だけで待ち受け、/var/lib/artifacts を配る。
#   認証は持たないので LAN / tailnet には出さない。
# - 外部公開は既存の cloudflared-tunnel (configuration.nix) に相乗りする。
#   ingress `artifacts.comamoca.dev → http://127.0.0.1:8090` は Cloudflare 側
#   (config-src cloudflare) で管理しているので、このホストの設定には現れない。
# - 守りは Cloudflare Access アプリ "artifacts" (自分のメールだけ許可)。
# - アップロードは PC の `artifact-publish` (home.nix) が rsync で
#   /var/lib/artifacts/<slug>/ に置く。所有者は coma。
#
# 全ページが同じオリジンなので、ページの JS は他のページを fetch で読める。
# 見るのは Access を通った自分だけ、置くのも自分のエージェントの出力だけなので許容する。
#
# CSP の sandbox (オリジンを null にする) で隔離する案は試して捨てた (2026-11-18):
# ページ自身の css/js/画像へのリクエストが third-party 扱いになり、Firefox の
# Total Cookie Protection などで Access の Cookie (CF_Authorization) が付かず、
# ログインへ 302 されてサブリソースが全部読めなくなる。Access の SameSite=None
# でも直らない。ページ単位の隔離が要るならサブドメインを分ける必要がある。
let
  port = 8090;
  root = "/var/lib/artifacts";
in
{
  # artifact-publish の受け側 (rsync over ssh)。
  environment.systemPackages = [ pkgs.rsync ];

  systemd.tmpfiles.rules = [
    "d ${root} 0755 coma users -"
  ];

  services.static-web-server = {
    enable = true;
    listen = "127.0.0.1:${toString port}";
    inherit root;
    configuration = {
      general = {
        log-level = "warn";
        # トップページを目次として使う。新しい順に並べる。
        directory-listing = true;
        directory-listing-order = 3; # 更新日時の降順
        # ドットファイル (.git など) は配らない。
        ignore-hidden-files = true;
        # 最新版をすぐ見たいので、SWS 既定の長い Cache-Control を付けない。
        cache-control-headers = false;
      };
      advanced.headers = [
        {
          source = "**";
          headers = {
            Cache-Control = "no-cache";
            X-Robots-Tag = "noindex, nofollow";
          };
        }
      ];
    };
  };

  # 実機のメモリは余裕が少ない (hister.nix 参照)。静的配信なので小さく抑える。
  systemd.services.static-web-server.serviceConfig = {
    MemoryMax = "128M";
  };
}
