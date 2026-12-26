#!/bin/sh
set -eu

PI_NAME="${PI_ROAM_PI:-default}"
PI_HOST="${PI_ROAM_HOST:-0.0.0.0}"
PI_PORT="${PI_ROAM_PORT:-8799}"

CONFIG_BASE="${XDG_CONFIG_HOME:-/data/config}"
DATA_BASE="${XDG_DATA_HOME:-/data/share}"
STATE_BASE="${XDG_STATE_HOME:-/data/state}"
CACHE_BASE="${XDG_CACHE_HOME:-/data/cache}"

# Ensure Pi Roam's XDG directories exist with private permissions (0700).
# Pi Roam enforces private ownership/permissions on its config, data, state, and cache dirs.
ensure_dir() {
	dir="$1"
	if [ ! -d "$dir" ]; then
		mkdir -p "$dir"
		chmod 0700 "$dir"
	fi
}

ensure_dir "${CONFIG_BASE}/pi/plugins"
ensure_dir "${CONFIG_BASE}/pi/server/${PI_NAME}"
ensure_dir "${CONFIG_BASE}/pi/server/${PI_NAME}/plugins"
ensure_dir "${DATA_BASE}/pi/pis/${PI_NAME}"
ensure_dir "${STATE_BASE}/pi/pis/${PI_NAME}"
ensure_dir "${CACHE_BASE}/pi/pis/${PI_NAME}"

# Ensure parent folders are not group/world writable (Pi Roam rejects permissive plugin/config parents).
for parent in \
	"${CONFIG_BASE}" \
	"${CONFIG_BASE}/pi" \
	"${CONFIG_BASE}/pi/server" \
	"${DATA_BASE}" \
	"${DATA_BASE}/pi" \
	"${DATA_BASE}/pi/pis" \
	"${STATE_BASE}" \
	"${STATE_BASE}/pi" \
	"${STATE_BASE}/pi/pis" \
	"${CACHE_BASE}" \
	"${CACHE_BASE}/pi" \
	"${CACHE_BASE}/pi/pis"; do
	if [ -d "$parent" ] && [ -O "$parent" ]; then
		chmod go-w "$parent" 2>/dev/null || true
	fi
done

if [ "$#" -eq 0 ] || [ "$1" = "server" ]; then
	if [ "$#" -gt 0 ]; then
		shift
	fi
	set -- pi-roam server --pi "$PI_NAME" --host "$PI_HOST" --port "$PI_PORT" "$@"
	if [ -n "${PI_ROAM_PUBLIC_HOST:-}" ]; then
		set -- "$@" --public-host "$PI_ROAM_PUBLIC_HOST"
	fi
fi

exec "$@"
