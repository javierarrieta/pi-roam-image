{ pkgs }:
let
  # tests fail in the container build env
  fish = pkgs.fish.overrideAttrs (old: {
    doCheck = false;
  });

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
      ln -sfn /opt/pi-roam/current/bin/pi-roam /usr/local/bin/pi-roam
    fi

    exec ${piRoamEntrypoint}/bin/pi-roam-entrypoint "$@"
  '';
in
pkgs.dockerTools.buildImage {
  name = "pi-roam-nixos";
  tag = "pinned";

  copyToRoot = pkgs.buildEnv {
    name = "pi-roam-root";
    paths = with pkgs; [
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
      fish
    ];
    pathsToLink = [ "/bin" "/etc" "/share" ];
  };

  runAsRoot = ''
    ${pkgs.dockerTools.shadowSetup}
    groupadd --gid 1000 pi
    useradd --uid 1000 --gid 1000 --create-home --home-dir /home/pi --shell /bin/bash pi

    # FHS library wiring for Pi Roam's bundled binaries
    mkdir -p /lib /lib64 /usr/lib /usr/lib64 /usr/bin /sbin /etc

    # glibc loader
    ln -sfn ${pkgs.glibc}/lib/ld-linux-x86-64.so.2 /lib64/ld-linux-x86-64.so.2
    ln -sfn ${pkgs.glibc}/lib/ld-linux-x86-64.so.2 /lib/ld-linux-x86-64.so.2

    # glibc libraries
    for lib in libc.so.6 libm.so.6 libdl.so.2 libpthread.so.0 librt.so.1 libresolv.so.2 libnss_dns.so.2 libnss_files.so.2; do
      ln -sfn ${pkgs.glibc}/lib/$lib /lib64/$lib
      ln -sfn ${pkgs.glibc}/lib/$lib /usr/lib/$lib
      ln -sfn ${pkgs.glibc}/lib/$lib /usr/lib64/$lib
    done

    # GCC and support libraries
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

    # Essential tools
    ln -sfn ${pkgs.bash}/bin/bash /bin/bash
    ln -sfn ${pkgs.bash}/bin/bash /bin/sh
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
    chown -R 1000:1000 /data /workspace /home/pi
    chmod 0700 /data/config /data/share /data/state /data/cache
    chmod 0755 /workspace /home/pi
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
      "PATH=/usr/local/bin:/bin:/usr/bin"
      "HOME=/home/pi"
      "SHELL=/bin/bash"
      "LD_LIBRARY_PATH=/lib64:/usr/lib64:/usr/lib"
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

  # Health check
  healthCheck = {
    test = [ "CMD" "curl" "-fsS" "-H" "Host: 127.0.0.1:8799" "http://127.0.0.1:8799/" ];
    interval = 30;
    timeout = 5;
    retries = 3;
    startPeriod = 15;
  };
}
