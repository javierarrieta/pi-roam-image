#!/bin/sh
set -eu

IMAGE="${IMAGE:-pi-roam:nixos}"
PLATFORM="${PLATFORM:-linux/amd64}"
VARIANT="${VARIANT:-nixos}"
CLI="${CONTAINER_CLI:-docker}"
PORT="${PORT:-18799}"
NAME="pi-roam-nios-smoke-$$"
VOLUME="pi-roam-nios-smoke-$$"

cleanup() {
  "$CLI" rm -f "$NAME" >/dev/null 2>&1 || true
  "$CLI" volume rm "$VOLUME" >/dev/null 2>&1 || true
}
trap cleanup EXIT INT TERM

"$CLI" volume create "$VOLUME" >/dev/null

"$CLI" run --rm --platform "$PLATFORM" -v "$VOLUME:/data" \
  --entrypoint sh "$IMAGE" -c 'touch /data/pi-roam-smoke'
"$CLI" run --rm --platform "$PLATFORM" -v "$VOLUME:/data" \
  --entrypoint sh "$IMAGE" -c 'test -f /data/pi-roam-smoke'

# For Debian, Pi Roam is baked into the image; run version checks directly.
# For NixOS, Pi Roam is downloaded at runtime via the entrypoint. We verify
# NixOS-specific properties (FHS libraries, user, workspace) before starting
# the server, then verify server health below.
if [ "$VARIANT" = "debian" ]; then
  "$CLI" run --rm --platform "$PLATFORM" -e SMOKE_PLATFORM="$PLATFORM" \
    -e SMOKE_VARIANT="$VARIANT" --entrypoint sh "$IMAGE" -c '
      set -eu
      export PATH="/opt/pi-roam/current/node/bin:$PATH"
      pi-roam --version
      node --version
      case "$SMOKE_PLATFORM" in
        linux/amd64)
          pi_env=/opt/pi-roam/current/pi-env/pi-env-linux-x64/pi-env
          ;;
        linux/arm64)
          pi_env=/opt/pi-roam/current/pi-env/pi-env-linux-arm64/pi-env
          ;;
        *)
          echo "unsupported PLATFORM=$SMOKE_PLATFORM" >&2
          exit 1
          ;;
      esac
      test -x "$pi_env"
      "$pi_env" --version
      for binary in /opt/pi-roam/current/node_modules/esbuild/bin/esbuild; do
        "$binary" --version
      done
      test "$(id -un)" = pi
      touch /workspace/.smoke
      test -f /workspace/.smoke
      rm /workspace/.smoke
    '
elif [ "$VARIANT" = "nixos" ]; then
  "$CLI" run --rm --platform "$PLATFORM" --entrypoint sh "$IMAGE" -c '
    set -eu
    # NixOS-specific FHS library checks
    test -e /etc/NIXOS
    test -e /usr/lib/libstdc++.so.6
    test -e /usr/lib/libgcc_s.so.1
    test -e /usr/lib/libz.so.1
    test -e /usr/lib/libssl.so.3
    test -e /usr/lib/libcrypto.so.3
    test -e /lib64/libc.so.6
    test -e /lib64/libm.so.6
    test -e /usr/bin/env
    test -e /usr/bin/ldd
    test -e /sbin/ldconfig
    test -e /lib64/ld-linux-x86-64.so.2
    # User and workspace checks
    test "$(id -un)" = pi
    touch /workspace/.smoke
    test -f /workspace/.smoke
    rm /workspace/.smoke
    # Verify dev tools are present
    for cmd in git curl jq node npm neovim rustc cargo go podman nix; do
      command -v "$cmd" >/dev/null
    done
  '
fi

# Start the server. For NixOS, the entrypoint downloads Pi Roam on first run.
"$CLI" run -d --name "$NAME" --platform "$PLATFORM" --network host \
  -e PI_ROAM_HOST=127.0.0.1 -e PI_ROAM_PORT="$PORT" \
  -v "$VOLUME:/data" "$IMAGE" >/dev/null

i=0
while [ "$i" -lt 120 ]; do
  if curl -fsS -o /dev/null "http://127.0.0.1:$PORT/"; then
    exit 0
  fi
  sleep 1
  i=$((i + 1))
done

echo "Pi Roam did not become ready on port $PORT" >&2
"$CLI" logs "$NAME" >&2 || true
exit 1
