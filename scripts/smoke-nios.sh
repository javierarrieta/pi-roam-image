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
# For NixOS, Pi Roam is downloaded at runtime via the entrypoint, so we
# verify via the server health check below.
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
fi

# Start the server. For NixOS, the entrypoint downloads Pi Roam on first run.
"$CLI" run -d --name "$NAME" --platform "$PLATFORM" --network host \
  -e PI_ROAM_HOST=127.0.0.1 -e PI_ROAM_PORT="$PORT" \
  -v "$VOLUME:/data" "$IMAGE" >/dev/null

i=0
while [ "$i" -lt 120 ]; do
  if curl -fsS -o /dev/null "http://127.0.0.1:$PORT/"; then
    # Check the image's default PATH, not the initializer's temporary PATH.
    if [ "$VARIANT" = "nixos" ]; then
      "$CLI" exec "$NAME" pi-roam --version >/dev/null
    fi
    exit 0
  fi
  sleep 1
  i=$((i + 1))
done

echo "Pi Roam did not become ready on port $PORT" >&2
"$CLI" logs "$NAME" >&2 || true
exit 1
