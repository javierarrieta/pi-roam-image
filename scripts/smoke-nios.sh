#!/bin/sh
set -eu

IMAGE="${IMAGE:-pi-roam:nixos}"
PLATFORM="${PLATFORM:-linux/amd64}"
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

"$CLI" run --rm --platform "$PLATFORM" -e SMOKE_PLATFORM="$PLATFORM" \
  --entrypoint sh "$IMAGE" -c '
    set -eu
    pi-roam --version
    /opt/pi-roam/current/node/bin/node --version
    for binary in /opt/pi-roam/current/pi-env/*/pi-env; do
      "$binary" --version
    done
    for binary in /opt/pi-roam/current/node_modules/esbuild/bin/esbuild; do
      "$binary" --version
    done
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
    test -w /workspace
    case "$SMOKE_PLATFORM" in
      linux/amd64) test -e /lib64/ld-linux-x86-64.so.2 ;;
      linux/arm64) test -e /lib/ld-linux-aarch64.so.1 ;;
      *) echo "unsupported PLATFORM=$SMOKE_PLATFORM" >&2; exit 1 ;;
    esac
  '

"$CLI" run -d --name "$NAME" --platform "$PLATFORM" --network host \
  -e PI_ROAM_HOST=127.0.0.1 -e PI_ROAM_PORT="$PORT" \
  -v "$VOLUME:/data" "$IMAGE" >/dev/null

i=0
while [ "$i" -lt 30 ]; do
  if curl -fsS -o /dev/null "http://127.0.0.1:$PORT/"; then
    exit 0
  fi
  sleep 1
  i=$((i + 1))
done

echo "Pi Roam did not become ready on port $PORT" >&2
exit 1
