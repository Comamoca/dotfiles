function opencode --description 'OpenCode TUI (引数を素通しするだけのラッパー)'
    # opencode v2 (2.6.7 で確認) の CLI はサーバー共有を本体側で扱う。
    #  - 既定でバックグラウンドサーバー (`opencode service` 管理) に自動接続する
    #  - 別サーバーへ繋ぐときは `--server <url>` (認証が要るなら OPENCODE_PASSWORD)
    #  - 作業ディレクトリは位置引数 `opencode <directory>` で渡す
    #
    # v1 にあった `opencode attach <url>` サブコマンドと `--dir` フラグは
    # v2 で削除された。以前このラッパーは
    #   opencode attach http://127.0.0.1:14096 --dir "$PWD"
    # を組み立てていたが、v2 では
    #   ERROR  Unrecognized flag: --dir in command opencode
    # で即失敗し TUI が起動しなくなった (2027-01-01 の oc 障害)。
    #
    # 素通しで足りる: TUI は自前で `opencode service` のサーバーに繋がり、
    # セッションは ~/.local/share/opencode の DB を systemd 常駐の
    # opencode-server (127.0.0.1:14096, Web UI / tunnel 用) と共有する。
    # そのため 14096 へのアタッチやヘルスチェックはここでは行わない。
    # (v2 の `/global/health` は存在せず、未定義パスでも SPA の HTML を
    #  200 で返すので curl -sf のヘルスチェックは常に成功してしまう)
    command opencode $argv
end
