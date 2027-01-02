{ pkgs }:
let
  # pkgs.clang's wrapper ships /bin/cc and /bin/c++ alongside clang, which
  # collide with gcc-wrapper's /bin/cc and /bin/c++ in the buildEnv below.
  # Expose only the clang driver names; the wrapper script still
  # resolves its store-absolute paths when invoked through these symlinks.
  clangBin = pkgs.runCommand "clang-bin" { } ''
    mkdir -p $out/bin
    ln -s ${pkgs.clang}/bin/clang $out/bin/clang
    ln -s ${pkgs.clang}/bin/clang++ $out/bin/clang++
  '';

  # Prefer the official prebuilt binary over rebuilding from source.
  bun = pkgs.stdenvNoCC.mkDerivation {
    name = "bun";
    dontUnpack = true;
    buildInputs = [ pkgs.unzip ];
    installPhase = ''
      mkdir -p $out/bin
      unzip -j "${pkgs.fetchurl {
        url = "https://github.com/oven-sh/bun/releases/download/bun-v1.4.0/bun-linux-x64.zip";
        hash = "sha256-LQP7X7g6yLVnrKCigbLOGhoZ1Ij1bClo2Iw/Jekv5FI=";
      }}" "bun-linux-x64/bun"
      chmod +x bun
      mv bun $out/bin/bun
    '';
  };

  # Pi Roam installer and entrypoint scripts
  piRoamInstaller = pkgs.writeScriptBin "install-pi-roam" (builtins.readFile ./scripts/install-pi-roam.sh);
  piRoamEntrypoint = pkgs.writeScriptBin "pi-roam-entrypoint" (builtins.readFile ./docker-entrypoint.sh);

  # Wrapper that downloads Pi Roam on first run if not already installed
  piRoamWrapper = pkgs.writeScriptBin "pi-roam-init" ''
    #!${pkgs.runtimeShell}
    set -eu

    if [ ! -f /opt/pi-roam/current/bin/pi-roam ]; then
      echo "Pi Roam not installed, downloading..."
      ${piRoamInstaller}/bin/install-pi-roam \
        "''${PI_ROAM_CHANNEL:-stable}" \
        "''${TARGETARCH:-amd64}" \
        "/opt/pi-roam" \
        "''${PI_ROAM_BUILD:-}" \
        "''${PI_ROAM_ALL_PI_ENV:-false}"
    fi

    export PATH="/opt/pi-roam/current/bin:$PATH"
    exec ${piRoamEntrypoint}/bin/pi-roam-entrypoint "$@"
  '';
in
pkgs.dockerTools.buildImage {
  name = "pi-roam-nixos";
  tag = "pinned";

  copyToRoot = pkgs.buildEnv {
    name = "pi-roam-root";
    paths = with pkgs; [
      bash
      bashInteractive
      zsh
      coreutils
      git
      curl
      cacert
      gcc
      clangBin
      lld
      gnumake
      binutils
      findutils
      gnugrep
      gawk
      gnused
      diffutils
      which
      gnutar
      gzip
      iputils
      iproute2
      net-tools
      openssh
      rsync
      sudo
      python312
      ripgrep
      fd
      jq
      htop
      ncdu
      less
      strace
      wget
      unzip
      xz
      file
      tree
      nix
      home-manager
      fish
      rustc
      cargo
      rustfmt
      clippy
      uv
      bun
      gh
      git-lfs
      direnv
      zoxide
      fzf
      bat
      eza
      tmux
      herdr
      procps
      util-linux
      psmisc
      patch
      man-db
      bc
      ed
      neovim
      vim
      sops
      age
      scala
      sbt
      postgresql
      sqlite
      nixd
      nixfmt-tree
      nixfmt-rfc-style
      statix
      deadnix
      nix-output-monitor
      cachix
      nvd
      go
      skopeo
      kubectl
      podman
      shadow
      starship
      btop
      difftastic
      dyff
      fastfetch
      kubernetes-helm
      scala-cli
      kubectx
      k9s
      opentofu
      pipenv
      python312Packages.virtualenv
      python312Packages.pylint
      python312Packages.oci
      python312Packages.huggingface-hub
      nodejs_24
      codex
      lazygit
      delta
      atuin
      just
      watchexec
      entr
      xh
      httpie
      socat
      mtr
      duf
      dust
      procs
      yq
      fx
      hyperfine
      tokei
      tldr
      glab
      helix
      # Pi Roam specific
      tini
    ];
    pathsToLink = [ "/bin" "/etc" "/share" ];
  };

  runAsRoot = ''
    ${pkgs.dockerTools.shadowSetup}
    groupadd --gid 1000 pi
    useradd --uid 1000 --gid 1000 --create-home --home-dir /home/pi --shell /bin/bash pi

    ln -sfn ${pkgs.bash}/bin/bash /bin/sh
    echo /bin/bash >> /etc/shells
    echo /bin/fish >> /etc/shells

    # Hand off interactive TTY sessions to fish; non-interactive scripts
    # (entrypoint, installers, CI) stay on bash.
    cat > /etc/bashrc <<'EOF'
    if [[ $- == *i* ]] && [[ -t 0 ]] && command -v fish >/dev/null 2>&1; then
      exec fish
    fi
    EOF
    cat > /etc/profile <<'EOF'
    if [[ $- == *i* ]] && [[ -t 0 ]] && command -v fish >/dev/null 2>&1; then
      exec fish
    fi
    EOF

    mkdir -p /tmp /run /etc

    # FHS library wiring for Pi Roam's bundled binaries and dev tools
    mkdir -p /lib /lib64 /usr/lib /usr/lib64 /usr/bin /sbin
    ln -sfn ${pkgs.glibc}/lib/ld-linux-x86-64.so.2 /lib64/ld-linux-x86-64.so.2
    ln -sfn ${pkgs.glibc}/lib/ld-linux-x86-64.so.2 /lib/ld-linux-x86-64.so.2
    for lib in libc.so.6 libm.so.6 libdl.so.2 libpthread.so.0 librt.so.1 libresolv.so.2 libnss_dns.so.2 libnss_files.so.2; do
      ln -sfn ${pkgs.glibc}/lib/\$lib /lib64/\$lib
      ln -sfn ${pkgs.glibc}/lib/\$lib /usr/lib/\$lib
      ln -sfn ${pkgs.glibc}/lib/\$lib /usr/lib64/\$lib
    done
    ln -sfn ${pkgs.stdenv.cc.cc.lib}/lib/libstdc++.so.6 /lib64/libstdc++.so.6
    ln -sfn ${pkgs.stdenv.cc.cc.lib}/lib/libstdc++.so.6 /usr/lib/libstdc++.so.6
    ln -sfn ${pkgs.stdenv.cc.cc.lib}/lib/libstdc++.so.6 /usr/lib64/libstdc++.so.6
    ln -sfn ${pkgs.libgcc}/lib/libgcc_s.so.1 /lib64/libgcc_s.so.1
    ln -sfn ${pkgs.libgcc}/lib/libgcc_s.so.1 /usr/lib/libgcc_s.so.1
    ln -sfn ${pkgs.libgcc}/lib/libgcc_s.so.1 /usr/lib64/libgcc_s.so.1
    ln -sfn ${pkgs.zlib}/lib/libz.so.1 /lib64/libz.so.1
    ln -sfn ${pkgs.zlib}/lib/libz.so.1 /usr/lib/libz.so.1
    ln -sfn ${pkgs.zlib}/lib/libz.so.1 /usr/lib64/libz.so.1
    ln -sfn ${pkgs.openssl.out}/lib/libssl.so.3 /lib64/libssl.so.3
    ln -sfn ${pkgs.openssl.out}/lib/libssl.so.3 /usr/lib/libssl.so.3
    ln -sfn ${pkgs.openssl.out}/lib/libssl.so.3 /usr/lib64/libssl.so.3
    ln -sfn ${pkgs.openssl.out}/lib/libcrypto.so.3 /lib64/libcrypto.so.3
    ln -sfn ${pkgs.openssl.out}/lib/libcrypto.so.3 /usr/lib/libcrypto.so.3
    ln -sfn ${pkgs.openssl.out}/lib/libcrypto.so.3 /usr/lib64/libcrypto.so.3
    ln -sfn ${pkgs.coreutils}/bin/env /usr/bin/env
    ln -sfn ${pkgs.glibc.bin}/bin/ldconfig /sbin/ldconfig
    ln -sfn ${pkgs.glibc.bin}/bin/ldd /usr/bin/ldd
    ln -sfn ${pkgs.tini}/bin/tini /usr/bin/tini

    # NixOS detection
    touch /etc/NIXOS
    cat > /etc/os-release <<'EOF'
    NAME="NixOS"
    ID=nixos
    VERSION="25.11"
    VERSION_ID="25.11"
    PRETTY_NAME="NixOS 25.11"
    EOF

    chmod 1777 /tmp /run
    chmod 0755 /home/pi
    chown 1000:1000 /home/pi

    # Rootless podman support
    echo 'pi:100000:65536' >> /etc/subuid
    echo 'pi:100000:65536' >> /etc/subgid
    cp ${pkgs.shadow}/bin/newuidmap /usr/bin/newuidmap
    cp ${pkgs.shadow}/bin/newgidmap /usr/bin/newgidmap
    chmod 4755 /usr/bin/newuidmap
    chmod 4755 /usr/bin/newgidmap
    mkdir -p /run/user/1000
    chown 1000:1000 /run/user/1000
    chmod 0700 /run/user/1000

    # Container storage configuration
    mkdir -p /etc/containers
    cat > /etc/containers/storage.conf <<'EOF'
    [storage]
    driver = "vfs"
    EOF
    cat > /etc/containers/containers.conf <<'EOF'
    [engine]
    cgroup_manager = "cgroupfs"
    events_backend = "none"
    EOF

    # Nix configuration
    mkdir -p /etc/nix
    cat > /etc/nix/nix.conf <<'EOF'
    sandbox = false
    experimental-features = nix-command flakes
    EOF

    # SSL certificates
    ln -sfn /etc/ssl/certs/ca-bundle.crt /etc/ssl/certs/ca-certificates.crt

    # Pi Roam directories
    mkdir -p /opt/pi-roam
    mkdir -p /data/config/pi/plugins
    mkdir -p /data/config/pi/server/default/plugins
    mkdir -p /data/share/pi/pis/default
    mkdir -p /data/state/pi/pis/default
    mkdir -p /data/cache/pi/pis/default
    mkdir -p /workspace
    mkdir -p /home/pi

    # Set ownership and permissions
    chown -R 1000:1000 /opt/pi-roam /data /workspace /home/pi
    chmod 0700 /data/config /data/share /data/state /data/cache
    chmod 0755 /workspace /home/pi /opt/pi-roam
    chmod 1777 /tmp

    # Install scripts
    mkdir -p /usr/local/bin
    cp ${piRoamInstaller}/bin/install-pi-roam /usr/local/bin/install-pi-roam
    cp ${piRoamWrapper}/bin/pi-roam-init /usr/local/bin/pi-roam-init
    chmod +x /usr/local/bin/install-pi-roam /usr/local/bin/pi-roam-init
  '';

  config = {
    User = "1000:1000";
    WorkingDir = "/workspace";
    Env = [
      "PATH=/opt/pi-roam/current/bin:/usr/local/bin:/bin:/usr/bin:/home/pi/.cargo/bin:/home/pi/.local/bin:/home/pi/.bun/bin"
      "HOME=/home/pi"
      "SHELL=/bin/bash"
      "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt"
      "LD_LIBRARY_PATH=/lib64:/usr/lib64:/usr/lib"
      "XDG_RUNTIME_DIR=/run/user/1000"
      "XDG_CONFIG_HOME=/data/config"
      "XDG_DATA_HOME=/data/share"
      "XDG_STATE_HOME=/data/state"
      "XDG_CACHE_HOME=/data/cache"
      "PI_ROAM_PI=default"
      "PI_ROAM_HOST=0.0.0.0"
      "PI_ROAM_PORT=8799"
    ];
    Cmd = [ "/usr/local/bin/pi-roam-init" "server" ];
    ExposedPorts = { "8799/tcp" = { }; };
    Volumes = { "/data" = { }; };
  };
}
