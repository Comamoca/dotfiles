{ pkgs }:
# X (Twitter) の Web Push 通知を Mozilla AutoPush 経由で受け取り webhook に POST する CLI。
# https://github.com/sh1ma/Angelic-Angel (MIT)
pkgs.rustPlatform.buildRustPackage rec {
  pname = "angelic-angel";
  version = "0.1.0-unstable-2026-03-05";

  src = pkgs.fetchFromGitHub {
    owner = "sh1ma";
    repo = "Angelic-Angel";
    rev = "169a098e2025cc6e41a50fc8d521c483e21d9b6d";
    hash = "sha256-UFcrS1/nzVVycun4TmraMslABaltzz4xDaiUwel6iqI=";
  };

  cargoLock.lockFile = "${src}/Cargo.lock";

  # reqwest が native-tls (openssl-sys) を引くため。
  nativeBuildInputs = [ pkgs.pkg-config ];
  buildInputs = [ pkgs.openssl ];

  meta = {
    description = "Receive X/Twitter notifications via Mozilla Web Push and forward them to a webhook";
    homepage = "https://github.com/sh1ma/Angelic-Angel";
    license = pkgs.lib.licenses.mit;
    mainProgram = "angelic-angel";
  };
}
