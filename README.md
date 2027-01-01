# pi-roam-image

Container image for [Pi Roam](https://docs.earendil.com/pi/latest/roam) by Earendil Inc.

This image packages the official Pi Roam server release from `dl.earendil.com` (including its pinned Node.js, `esbuild`, and `pi-env` binaries) on `debian:bookworm-slim` (glibc), verified by byte size and SHA-256 against the release manifest. Supports `linux/amd64` and `linux/arm64`.

## Quick start

Build the image:

```bash
docker build -t pi-roam:latest .
```

Because Pi Roam enforces loopback-only admission on non-loopback interfaces (to prevent DNS rebinding), traffic arriving over Docker bridge port mapping (`-p 127.0.0.1:8799:8799`) arrives on `eth0` and **returns `403 Forbidden` for `Host: localhost:8799` or `Host: 127.0.0.1:8799`**. Pick one of the three supported access modes below:

### Option 1: Radius Roaming (no exposed ports)

```bash
docker run -d \
  --name pi-roam \
  -v pi-roam-data:/data \
  pi-roam:latest

docker exec -it pi-roam pi-roam login --radius
```

### Option 2: Behind a reverse proxy or tunnel (recommended for self-hosting)

1. Keep port `8799` bound to loopback or a private network / tunnel on the host (the hop between the reverse proxy and Pi Roam is clear-text HTTP, including tokens).
2. Pass `PI_ROAM_PUBLIC_HOST` (e.g. `pi.example.com`, or `pi.example.com:8443` if not on port 443; loopback names like `localhost` and `127.0.0.1` are rejected by `--public-host`):

```bash
docker run -d \
  --name pi-roam \
  -p 127.0.0.1:8799:8799 \
  -e PI_ROAM_PUBLIC_HOST=pi.example.com \
  -v pi-roam-data:/data \
  pi-roam:latest
```

3. Check the startup logs for the one-time owner sign-in link printed for `https://pi.example.com` (valid for 10 minutes):

```bash
docker logs pi-roam
```

4. Once signed in, add the hostname permanently under **Global → Settings → This Pi → Public address** so invite links open there too.

### Option 3: Local browser access on Linux (`--network host`)

```bash
docker run -d \
  --name pi-roam \
  --network host \
  -e PI_ROAM_HOST=127.0.0.1 \
  -v pi-roam-data:/data \
  pi-roam:latest
```

Then grab the owner link from `docker logs pi-roam` (or generate a fresh one at any time with `docker exec pi-roam pi-roam login --link`).

### Docker Compose

See [compose.yaml](compose.yaml) (remember to set `PI_ROAM_PUBLIC_HOST` for bridge networking, or switch to `network_mode: host` on Linux):

```bash
docker compose up -d
```

## NixOS workbench variant

Build the separately pinned NixOS image using Nix:

```bash
nix build .#pi-roam-nixos
docker load -i result
```

The image is tagged `pi-roam-nixos:pinned`. Pi Roam downloads on first container start (Nix builds have no network access), with the same size + SHA-256 verification as the Debian image.

Check the bundled runtime after first start:

```bash
docker run --rm pi-roam-nixos:pinned pi-roam --version
```

On Linux, run the server with host networking to preserve loopback Host admission:

```bash
docker run -d --name pi-roam-nixos --network host \
  -e PI_ROAM_HOST=127.0.0.1 \
  -v pi-roam-nixos-data:/data \
  pi-roam-nixos:pinned
```

The Nixpkgs commit is pinned in `flake.nix`. The image includes Nix and a full coder tool profile (compiled from `coder-workspaces`). Currently supports `x86_64-linux` only — the `bun` binary and FHS loader are x86_64-specific. ARM64 support is a future improvement.

## Persistence

The image keeps the Pi Roam installation in `/opt/pi-roam` (separate from user data) and configures all XDG directories under `/data`:

| Path | Purpose |
| --- | --- |
| `/data/config/pi/server/<name>` | Pi config (`pi.json`) and Pi-specific `plugins/` |
| `/data/config/pi/plugins` | Shared family `plugins/` folder |
| `/data/share/pi/pis/<name>` | Database stores, secrets, sign-ins, sockets |
| `/data/state/pi/pis/<name>` | State and logs |
| `/data/cache/pi/pis/<name>` | Caches (safe to recreate) |
| `/workspace` | Default working directory for coding sessions |

Because the container runs as non-root user `pi` (UID/GID `1000`), if you use a host bind mount instead of a named volume, make sure the host directory is owned by `1000:1000` with restrictive permissions (`0700`).

## Configuration

### Runtime environment variables

| Variable | Default | Description |
| --- | --- | --- |
| `PI_ROAM_PI` | `default` | Pi instance name |
| `PI_ROAM_HOST` | `0.0.0.0` | Listen address (`0.0.0.0` or `127.0.0.1`) |
| `PI_ROAM_PORT` | `8799` | Listen port |
| `PI_ROAM_PUBLIC_HOST` | *(unset)* | Optional extra `Host` header admitted for reverse proxy access |

### Build arguments

| Argument | Default | Description |
| --- | --- | --- |
| `PI_ROAM_CHANNEL` | `stable` | Release channel (`stable` or `nightly`) |
| `PI_ROAM_BUILD` | *(latest)* | Optional 12-digit build ID; fails build if channel manifest differs |
| `PI_ROAM_ALL_PI_ENV` | `false` | Set `true` to bundle `pi-env` daemons for all platforms (for SSH hosts) |
| `PI_UID` / `PI_GID` | `1000` | UID/GID for the container's `pi` user |

Example nightly build:

```bash
docker build --build-arg PI_ROAM_CHANNEL=nightly -t pi-roam:nightly .
```

## Useful commands

```bash
docker exec pi-roam pi-roam --version
docker exec pi-roam pi-roam status
docker exec pi-roam pi-roam paths
docker exec pi-roam pi-roam plugin list
docker exec pi-roam cat /opt/pi-roam/release.json
```

## Publishing

The GitHub Actions workflow in [.github/workflows/publish.yml](.github/workflows/publish.yml) builds and pushes the Debian image to `ghcr.io/javierarrieta/pi-roam-debian` (`linux/amd64`, `linux/arm64`) and the NixOS workbench image to `ghcr.io/javierarrieta/pi-roam-nixos` (`x86_64-linux`) whenever a release is published or a tag matching `v*` or `[0-9]*` is pushed:

- A leading `v` prefix is stripped from the Docker tag (e.g., `v1.12.0` → `1.12.0`, `v1.12.0-rc.1` → `1.12.0-rc.1`).
- `latest` is also updated unless the tag contains `-` or the GitHub release is marked as a prerelease.

The legacy `ghcr.io/javierarrieta/pi-roam-image` package is no longer updated by this workflow. Migrate to the corresponding image and tag:

- Debian: `ghcr.io/javierarrieta/pi-roam-image:<version>` and `latest` → `ghcr.io/javierarrieta/pi-roam-debian:<version>` and `latest`.
- NixOS: `ghcr.io/javierarrieta/pi-roam-image:<version>-nios` and `latest-nios` → `ghcr.io/javierarrieta/pi-roam-nixos:<version>` and `latest`.

Do not mechanically replace `pi-roam-image:latest` with `pi-roam-nixos:latest`: the former is the Debian image, while the latter is the NixOS workbench with different contents and platform support.

New GHCR packages can be created with private visibility on first publish. If anonymous pulls are intended, set both packages to Public in GitHub package settings before the first release.

## Security notes

Pi Roam is alpha software whose agents currently run shell commands with the permissions of the OS user running the server. Running it in this container isolates agents from your host filesystem as the non-root `pi` user. Avoid mounting sensitive host directories or exposing port `8799` directly to the public internet without an authenticating TLS reverse proxy or Radius Roaming.
