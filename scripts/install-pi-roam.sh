#!/bin/sh
# Downloads, verifies (size + SHA-256), and unpacks an official Pi Roam release
# from dl.earendil.com into INSTALL_DIR using the layout expected by pi-roam's
# launcher (apps/roam/docs/install.md "On disk").
set -eu

CHANNEL="${1:-stable}"
TARGET_ARCH="${2:-amd64}"
INSTALL_DIR="${3:-/opt/pi-roam}"
EXPECTED_BUILD="${4:-}"
ALL_PI_ENV="${5:-false}"
DL_BASE="${PI_INSTALLER_DL_BASE:-https://dl.earendil.com}"

case "$CHANNEL" in
	stable|nightly) ;;
	*)
		echo "install-pi-roam: invalid channel '$CHANNEL' (expected 'stable' or 'nightly')" >&2
		exit 1
		;;
esac

case "$TARGET_ARCH" in
	amd64|x86_64|x64) arch="x64" ;;
	arm64|aarch64) arch="arm64" ;;
	*)
		echo "install-pi-roam: unsupported target architecture '$TARGET_ARCH'" >&2
		exit 1
		;;
esac

platform="linux-${arch}"
channel_url="${DL_BASE}/pi-roam/${CHANNEL}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

verify_file() {
	file="$1"
	expected_size="$2"
	expected_sha256="$3"
	actual_size="$(wc -c < "$file" | tr -d '[:space:]')"
	if [ "$actual_size" != "$expected_size" ]; then
		echo "install-pi-roam: size mismatch for $file (expected $expected_size, got $actual_size)" >&2
		exit 1
	fi
	actual_sha256="$(sha256sum "$file" | cut -d' ' -f1)"
	if [ "$actual_sha256" != "$expected_sha256" ]; then
		echo "install-pi-roam: sha256 mismatch for $file (expected $expected_sha256, got $actual_sha256)" >&2
		exit 1
	fi
}

download_and_verify() {
	name="$1"
	sha256="$2"
	size="$3"
	dest="$4"
	echo "Downloading ${name} (${size} bytes)..."
	curl -fsSL --retry 3 --retry-delay 2 "${channel_url}/files/${name}" -o "$dest"
	verify_file "$dest" "$size" "$sha256"
}

echo "Fetching Pi Roam manifest from ${channel_url}/manifest.json..."
curl -fsSL --retry 3 --retry-delay 2 "${channel_url}/manifest.json" -o "${work}/manifest.json"

format="$(jq -r '.format' "${work}/manifest.json")"
if [ "$format" != "2" ]; then
	echo "install-pi-roam: unsupported manifest format '${format}' (expected 2)" >&2
	exit 1
fi

build="$(jq -r '.build' "${work}/manifest.json")"
node_version="$(jq -r '.node' "${work}/manifest.json")"
pi_env_version="$(jq -r '.piEnv' "${work}/manifest.json")"
commit_sha="$(jq -r '.sha' "${work}/manifest.json")"

if [ -n "$EXPECTED_BUILD" ] && [ "$build" != "$EXPECTED_BUILD" ]; then
	echo "install-pi-roam: manifest build '${build}' does not match requested PI_ROAM_BUILD '${EXPECTED_BUILD}'" >&2
	exit 1
fi

roam_file="$(jq -r '.pieces["pi-roam"].file' "${work}/manifest.json")"
roam_sha256="$(jq -r '.pieces["pi-roam"].sha256' "${work}/manifest.json")"
roam_size="$(jq -r '.pieces["pi-roam"].size' "${work}/manifest.json")"

node_file="$(jq -r --arg p "$platform" '.pieces.node[$p].file // empty' "${work}/manifest.json")"
node_sha256="$(jq -r --arg p "$platform" '.pieces.node[$p].sha256 // empty' "${work}/manifest.json")"
node_size="$(jq -r --arg p "$platform" '.pieces.node[$p].size // empty' "${work}/manifest.json")"

if [ -z "$node_file" ]; then
	echo "install-pi-roam: no Node piece in manifest for platform '${platform}'" >&2
	exit 1
fi

node_name="${node_file%.tar.gz}"

mkdir -p "${INSTALL_DIR}/node/${node_name}" \
         "${INSTALL_DIR}/pi-env/${pi_env_version}" \
         "${INSTALL_DIR}/pi-roam/${build}"

download_and_verify "$roam_file" "$roam_sha256" "$roam_size" "${work}/${roam_file}"
download_and_verify "$node_file" "$node_sha256" "$node_size" "${work}/${node_file}"

tar -xzf "${work}/${node_file}" -C "${INSTALL_DIR}/node/${node_name}"
tar -xzf "${work}/${roam_file}" -C "${INSTALL_DIR}/pi-roam/${build}"

if [ "$ALL_PI_ENV" = "true" ]; then
	pi_env_keys="$(jq -r '.pieces.piEnv | keys[]' "${work}/manifest.json")"
else
	pi_env_keys="$platform"
fi

for key in $pi_env_keys; do
	env_file="$(jq -r --arg p "$key" '.pieces.piEnv[$p].file // empty' "${work}/manifest.json")"
	env_sha256="$(jq -r --arg p "$key" '.pieces.piEnv[$p].sha256 // empty' "${work}/manifest.json")"
	env_size="$(jq -r --arg p "$key" '.pieces.piEnv[$p].size // empty' "${work}/manifest.json")"
	if [ -z "$env_file" ]; then
		echo "install-pi-roam: no pi-env piece in manifest for platform '${key}'" >&2
		exit 1
	fi
	download_and_verify "$env_file" "$env_sha256" "$env_size" "${work}/${env_file}"
	tar -xzf "${work}/${env_file}" -C "${INSTALL_DIR}/pi-env/${pi_env_version}"
done

# Create the relative symlinks expected by bin/pi-roam and Pi Roam's runtime lookup.
ln -s "../../node/${node_name}" "${INSTALL_DIR}/pi-roam/${build}/node"
ln -s "../../pi-env/${pi_env_version}" "${INSTALL_DIR}/pi-roam/${build}/pi-env"
ln -s "pi-roam/${build}" "${INSTALL_DIR}/current"

# Verify the bundled Node binary works with this container's glibc.
"${INSTALL_DIR}/node/${node_name}/bin/node" --version >/dev/null

# Record installed release metadata for reference.
cat > "${INSTALL_DIR}/release.json" <<EOF
{
  "channel": "${CHANNEL}",
  "build": "${build}",
  "sha": "${commit_sha}",
  "node": "${node_version}",
  "piEnv": "${pi_env_version}",
  "platform": "${platform}"
}
EOF

echo "Installed Pi Roam build ${build} (node ${node_version}, pi-env ${pi_env_version}, ${platform}) into ${INSTALL_DIR}"
