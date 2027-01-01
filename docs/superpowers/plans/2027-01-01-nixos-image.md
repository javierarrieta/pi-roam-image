# NixOS Pi Roam Workbench Image Implementation Plan

> **Status: SUPERSEDED.** The original approach (Dockerfile.nixos with nixos/nix base) was
> replaced by a `pkgs.dockerTools.buildImage` approach. See `flake.nix` and `image.nix`
> for the actual implementation. This plan is kept for historical reference.
>
> **Architecture note:** The implemented variant targets `linux/amd64` only. The `bun`
> binary and FHS loader wiring are x86_64-specific. ARM64 support is a future improvement
> requiring architecture-specific changes to `image.nix`.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a separately buildable NixOS-based Pi Roam coder-workbench image while preserving the Debian image.

**Architecture:** Use a pinned multi-architecture `nixos/nix` base, a pinned Nixpkgs channel for a focused tool profile, and explicit FHS library links before installing Pi Roam. Reuse the existing installer, entrypoint, XDG layout, and health check.

**Tech Stack:** Dockerfile, Nix 2.36.1, Nixpkgs commit `6774f7bc253789b113a4f39285dc0fa100abeacc`, POSIX shell, Docker/BuildKit, and the stable Pi Roam release probed during design.

**Spec:** `docs/superpowers/specs/2027-01-01-nixos-image-design.md`

## Global Constraints

- Base image: `nixos/nix@sha256:c6d705b3a31501522d4492c4c136d785618a593ea0f30a6be1cbf3e5d8e0fc90`, the multi-architecture manifest list containing AMD64 `0d27df6117ca4a3d8cf24ff931746dcaa0f3a3f1da7daab07e5599df34b30a6a` and ARM64 `12459c31b68a7ee23fd5bfc5495529db296bfacbb5f4d4c224355d19199e2e15`.
- Nixpkgs: commit `6774f7bc253789b113a4f39285dc0fa100abeacc`, fetched from the immutable GitHub archive URL in Task 2.
- Support `linux/amd64`. ARM64 was dropped in the implemented variant because the `bun` binary and FHS loader are x86_64-specific; adding ARM64 requires explicit architecture-specific changes.
- Preserve `/opt/pi-roam`, `/data`, `/workspace`, `PI_ROAM_*`, `PI_UID`/`PI_GID`, port `8799`, and the existing entrypoint behavior.
- Do not update to a mutable Nixpkgs branch and do not bypass installer checksum or runtime checks.
- Nix packages are installed at image build time. This plan does not promise runtime Nix package installation or a writable `/nix/store`.
- CI builds and tests images but does not publish them; publishing remains a separate release decision.

## Review Focus

- Missing `libstdc++` or another FHS library causes the bundled Node check or a coding tool to fail; Task 1 checks the library links and Task 2 executes Node.
- The wrong loader is installed for ARM64; Task 1 checks the architecture-specific loader and Task 4 runs the ARM64 matrix job.
- The non-root user cannot write `/data` or `/workspace`; Task 1 tests both persistence and workspace writes.
- A mutable Nixpkgs channel makes builds unreproducible; Task 2 uses the exact commit URL and Task 4 checks the pinned build in CI.
- Server startup exposes credentials or fails Pi Roam Host admission; Task 1 uses loopback host networking and never prints container logs.

## Task 1: Add the NixOS smoke test

**Files:**
- Create: `scripts/smoke-nios.sh`

**Interfaces:**
- Consumes: `IMAGE`, `PLATFORM`, `VARIANT`, `CONTAINER_CLI`, and `PORT` environment variables with the defaults shown below.
- Produces: a container image smoke-test exit status; no persistent files or credential output.

- [ ] **Step 1: Write the smoke test**

```sh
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

"$CLI" run --rm --platform "$PLATFORM" -e SMOKE_PLATFORM="$PLATFORM" \
  -e SMOKE_VARIANT="$VARIANT" --entrypoint sh "$IMAGE" -c '
    set -eu
    pi-roam --version
    /opt/pi-roam/current/node/bin/node --version
    case "$SMOKE_PLATFORM" in
      linux/amd64)
        pi_env=/opt/pi-roam/current/pi-env/pi-env-linux-x64/pi-env
        loader=/lib64/ld-linux-x86-64.so.2
        ;;
      linux/arm64)
        pi_env=/opt/pi-roam/current/pi-env/pi-env-linux-arm64/pi-env
        loader=/lib/ld-linux-aarch64.so.1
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
    if [ "$SMOKE_VARIANT" = nixos ]; then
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
      test -e "$loader"
    elif [ "$SMOKE_VARIANT" != debian ]; then
      echo "unsupported VARIANT=$SMOKE_VARIANT" >&2
      exit 1
    fi
    test "$(id -un)" = pi
    touch /workspace/.smoke
    test -f /workspace/.smoke
    rm /workspace/.smoke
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
```

- [ ] **Step 2: Check the script syntax and make it executable**

```bash
chmod +x scripts/smoke-nios.sh
sh -n scripts/smoke-nios.sh
```

Expected: PASS with no output.

- [ ] **Step 3: Run the test before the image exists**

```bash
IMAGE=pi-roam:nixos scripts/smoke-nios.sh
```

Expected: FAIL because `pi-roam:nixos` does not yet exist. This is the failing test for Task 2.

- [ ] **Step 4: Commit the test**

```bash
git add scripts/smoke-nios.sh
git commit -m "test: add NixOS image smoke test"
```

## Task 2: Implement the NixOS image

**Files:**
- Create: `nixos/packages.nix`
- Create: `Dockerfile.nixos`
- Use unchanged: `scripts/install-pi-roam.sh`, `docker-entrypoint.sh`

**Interfaces:**
- Consumes: the existing installer arguments `PI_ROAM_CHANNEL`, `PI_ROAM_BUILD`, `PI_ROAM_ALL_PI_ENV`, `TARGETARCH`, `PI_UID`, and `PI_GID`.
- Produces: image `pi-roam:nixos` with `pi-roam`, Node, `pi-env`, esbuild, and the focused coder tools on `PATH`.

- [ ] **Step 1: Write the pinned package manifest**

```nix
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
```

- [ ] **Step 2: Write the NixOS Dockerfile**

```dockerfile
# syntax=docker/dockerfile:1
ARG PI_ROAM_CHANNEL=stable
ARG PI_ROAM_BUILD=""
ARG PI_ROAM_ALL_PI_ENV=false

FROM nixos/nix@sha256:c6d705b3a31501522d4492c4c136d785618a593ea0f30a6be1cbf3e5d8e0fc90

ARG TARGETARCH=amd64
ARG PI_ROAM_CHANNEL
ARG PI_ROAM_BUILD
ARG PI_ROAM_ALL_PI_ENV
ARG PI_UID=1000
ARG PI_GID=1000

ENV PATH="/nix/var/nix/profiles/default/bin:/nix/var/nix/profiles/default/sbin:/usr/local/bin:/usr/bin:/bin" \
    LD_LIBRARY_PATH="/lib64:/usr/lib64:/usr/lib"

COPY nixos/packages.nix /tmp/pi-roam-packages.nix
RUN set -eu; \
    nix-channel --add 'https://github.com/NixOS/nixpkgs/archive/6774f7bc253789b113a4f39285dc0fa100abeacc.tar.gz' piroam; \
    nix-channel --update piroam; \
    nix-env --profile /nix/var/nix/profiles/default -f /tmp/pi-roam-packages.nix -i; \
    rm /tmp/pi-roam-packages.nix; \
    ln -sfn /nix/var/nix/profiles/default/bin/tini /usr/bin/tini

RUN set -eu; \
    GLIBC="$(nix-build '<piroam>' -A glibc --no-out-link)"; \
    GLIBC_BIN="$(nix-build '<piroam>' -A glibc.bin --no-out-link)"; \
    GCC_LIB="$(nix-build '<piroam>' -A stdenv.cc.cc.lib --no-out-link)"; \
    LIBGCC="$(nix-build '<piroam>' -A libgcc --no-out-link)"; \
    ZLIB="$(nix-build '<piroam>' -A zlib --no-out-link)"; \
    OPENSSL="$(nix-build '<piroam>' -A openssl.out --no-out-link)"; \
    COREUTILS="$(nix-build '<piroam>' -A coreutils --no-out-link)"; \
    BASH="$(nix-build '<piroam>' -A bashInteractive --no-out-link)"; \
    mkdir -p /lib /lib64 /usr/lib /usr/lib64 /usr/bin /sbin /etc; \
    link_lib() { \
      target="$1"; \
      name="$2"; \
      test -e "$target"; \
      ln -sfn "$target" "/lib64/$name"; \
      ln -sfn "$target" "/usr/lib/$name"; \
      ln -sfn "$target" "/usr/lib64/$name"; \
    }; \
    for name in libc.so.6 libm.so.6 libdl.so.2 libpthread.so.0 librt.so.1 libresolv.so.2 libnss_dns.so.2 libnss_files.so.2; do \
      link_lib "$GLIBC/lib/$name" "$name"; \
    done; \
    link_lib "$GCC_LIB/lib/libstdc++.so.6" libstdc++.so.6; \
    link_lib "$LIBGCC/lib/libgcc_s.so.1" libgcc_s.so.1; \
    link_lib "$ZLIB/lib/libz.so.1" libz.so.1; \
    link_lib "$OPENSSL/lib/libssl.so.3" libssl.so.3; \
    link_lib "$OPENSSL/lib/libcrypto.so.3" libcrypto.so.3; \
    case "$TARGETARCH" in \
      amd64) \
        loader="$GLIBC/lib/ld-linux-x86-64.so.2"; \
        loader_path="/lib64/ld-linux-x86-64.so.2"; \
        ;; \
      arm64) \
        loader="$GLIBC/lib/ld-linux-aarch64.so.1"; \
        loader_path="/lib/ld-linux-aarch64.so.1"; \
        ;; \
      *) \
        echo "unsupported TARGETARCH=$TARGETARCH" >&2; \
        exit 1; \
        ;; \
    esac; \
    test -e "$loader"; \
    ln -sfn "$loader" "$loader_path"; \
    ln -sfn "$BASH/bin/bash" /bin/bash; \
    ln -sfn "$BASH/bin/bash" /bin/sh; \
    ln -sfn "$COREUTILS/bin/env" /usr/bin/env; \
    ln -sfn "$GLIBC_BIN/bin/ldconfig" /sbin/ldconfig; \
    ln -sfn "$GLIBC_BIN/bin/ldd" /usr/bin/ldd; \
    touch /etc/NIXOS

RUN set -eu; \
    groupadd --gid "${PI_GID}" pi; \
    useradd --uid "${PI_UID}" --gid "${PI_GID}" --create-home --home-dir /home/pi --shell /bin/bash pi; \
    install -d -o pi -g pi -m 0700 \
      /data \
      /data/config \
      /data/config/pi \
      /data/config/pi/plugins \
      /data/config/pi/server \
      /data/config/pi/server/default \
      /data/config/pi/server/default/plugins \
      /data/share \
      /data/share/pi \
      /data/share/pi/pis \
      /data/share/pi/pis/default \
      /data/state \
      /data/state/pi \
      /data/state/pi/pis \
      /data/state/pi/pis/default \
      /data/cache \
      /data/cache/pi \
      /data/cache/pi/pis \
      /data/cache/pi/pis/default; \
    install -d -o pi -g pi -m 0755 /workspace

COPY scripts/install-pi-roam.sh /tmp/install-pi-roam.sh
RUN chmod +x /tmp/install-pi-roam.sh \
    && /tmp/install-pi-roam.sh \
      "${PI_ROAM_CHANNEL}" \
      "${TARGETARCH}" \
      "/opt/pi-roam" \
      "${PI_ROAM_BUILD}" \
      "${PI_ROAM_ALL_PI_ENV}" \
    && rm /tmp/install-pi-roam.sh \
    && ln -sfn /opt/pi-roam/current/bin/pi-roam /usr/local/bin/pi-roam

RUN set -eu; \
    /usr/local/bin/pi-roam --version; \
    /opt/pi-roam/current/node/bin/node --version; \
    case "$TARGETARCH" in \
      amd64) pi_env=/opt/pi-roam/current/pi-env/pi-env-linux-x64/pi-env ;; \
      arm64) pi_env=/opt/pi-roam/current/pi-env/pi-env-linux-arm64/pi-env ;; \
      *) echo "unsupported TARGETARCH=$TARGETARCH" >&2; exit 1 ;; \
    esac; \
    test -x "$pi_env"; \
    "$pi_env" --version; \
    for binary in /opt/pi-roam/current/node_modules/esbuild/bin/esbuild; do \
      "$binary" --version; \
    done

COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod +x /usr/local/bin/docker-entrypoint.sh

ENV HOME=/home/pi \
    XDG_CONFIG_HOME=/data/config \
    XDG_DATA_HOME=/data/share \
    XDG_STATE_HOME=/data/state \
    XDG_CACHE_HOME=/data/cache \
    PI_ROAM_PI=default \
    PI_ROAM_HOST=0.0.0.0 \
    PI_ROAM_PORT=8799

USER pi
WORKDIR /workspace

VOLUME ["/data"]
EXPOSE 8799

HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
    CMD curl -fsS -H "Host: 127.0.0.1:${PI_ROAM_PORT}" "http://127.0.0.1:${PI_ROAM_PORT}/" >/dev/null || exit 1

ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/docker-entrypoint.sh"]
CMD ["server"]
```

- [ ] **Step 3: Verify the pinned channel and build AMD64**

```bash
docker build -f Dockerfile.nixos -t pi-roam:nixos .
```

Expected: PASS. The build must not run `nix-channel --update` without the pinned `piroam` URL.

- [ ] **Step 4: Run the smoke test**

```bash
IMAGE=pi-roam:nixos scripts/smoke-nios.sh
```

Expected: PASS, including CLI versions, library links, workspace writes, persistence, and HTTP startup.

- [ ] **Step 5: Build and test ARM64 with BuildKit/QEMU**

```bash
docker buildx build --platform linux/arm64 --load -f Dockerfile.nixos -t pi-roam:nixos-arm64 .
PLATFORM=linux/arm64 IMAGE=pi-roam:nixos-arm64 scripts/smoke-nios.sh
```

Expected: PASS when QEMU is available. If it is unavailable, record the exact skipped check and do not claim ARM64 runtime verification.

- [ ] **Step 6: Commit the image**

```bash
git add nixos/packages.nix Dockerfile.nixos
git commit -m "feat: add NixOS Pi Roam image"
```

## Task 3: Document the NixOS workbench variant

**Files:**
- Modify: `README.md`

- [ ] **Step 1: Add build and run instructions**

Add this section after the existing Docker Quick start:

````markdown
## NixOS workbench variant

Build the separately pinned NixOS image:

```bash
docker build -f Dockerfile.nixos -t pi-roam:nixos .
```

Check the bundled runtime:

```bash
docker run --rm --entrypoint pi-roam pi-roam:nixos --version
```

On Linux, run the server with host networking to preserve loopback Host admission:

```bash
docker run -d --name pi-roam-nixos --network host \
  -e PI_ROAM_HOST=127.0.0.1 \
  -v pi-roam-nixos-data:/data \
  pi-roam:nixos
```

The base image and Nixpkgs commit are pinned in `Dockerfile.nixos`. The image includes Nix and a build-time coder tool profile; runtime Nix package installation is not enabled by this variant.
````

- [ ] **Step 2: Check documentation whitespace**

```bash
git diff --check
```

Expected: PASS.

- [ ] **Step 3: Commit the documentation**

```bash
git add README.md
git commit -m "docs: document NixOS workbench image"
```

## Task 4: Add CI verification

**Files:**
- Create: `.github/workflows/ci.yml`

- [ ] **Step 1: Write the workflow**

```yaml
name: CI

on:
  pull_request:
  push:
    branches: [main]

jobs:
  debian:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: docker build -t pi-roam:debian .
      - run: IMAGE=pi-roam:debian VARIANT=debian scripts/smoke-nios.sh

  nixos:
    runs-on: ubuntu-latest
    strategy:
      matrix:
        include:
          - platform: linux/amd64
            image: pi-roam:nixos-amd64
          - platform: linux/arm64
            image: pi-roam:nixos-arm64
    steps:
      - uses: actions/checkout@v4
      - uses: docker/setup-qemu-action@v3
      - uses: docker/setup-buildx-action@v3
      - run: docker buildx build --platform "${{ matrix.platform }}" --load -f Dockerfile.nixos -t "${{ matrix.image }}" .
      - run: IMAGE="${{ matrix.image }}" PLATFORM="${{ matrix.platform }}" scripts/smoke-nios.sh
```

- [ ] **Step 2: Check the workflow diff**

```bash
git diff --check
```

Expected: PASS. The workflow must not contain a registry login or push step.

- [ ] **Step 3: Commit CI**

```bash
git add .github/workflows/ci.yml
git commit -m "ci: verify Debian and NixOS images"
```

- [ ] **Step 4: Run CI after the separately approved branch update**

```bash
gh pr checks --watch
```

Expected: the Debian job and both NixOS matrix jobs pass. Do not merge or publish from this plan.
