let
  pkgs = import <piroam> { };
  fish = pkgs.fish.overrideAttrs (old: {
    doCheck = false;
  });
in
with pkgs;
[
  bashInteractive
  coreutils-full
  git
  curl
  cacert
  gnutar
  gzip
  gnugrep
  findutils
  which
  jq
  procps
  tini
  openssh
  shadow
  git-lfs
  gh
  python3
  nodejs_24
  gcc
  gnumake
  binutils
  ripgrep
  fd
  neovim
  direnv
] ++ [ fish ]
