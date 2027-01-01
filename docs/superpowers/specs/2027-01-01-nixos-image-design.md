# NixOS-based Pi Roam workbench image

Status: implemented. See `flake.nix` and `image.nix` for the actual implementation.

> **Note:** The original approach described below (Dockerfile.nixos with nixos/nix base) was
> replaced by a `pkgs.dockerTools.buildImage` approach following the `coder-workspaces` pattern.
> This avoids seccomp/store issues that occurred when running Nix inside Docker containers.
> The implementation builds the image with Nix on the host, then loads it into Docker.

## Context

`pi-roam-image` currently builds a Debian `bookworm-slim` container. It installs the official Pi Roam release with size and SHA-256 verification, runs as the non-root `pi` user, stores Pi state under `/data`, and uses `/workspace` as the default coding directory.

The desired follow-up is a separate NixOS-based image for use as a coder workbench. The approved approach is a pinned `nixos/nix` base with Nix-managed development tools and the FHS/library wiring used by `../coder-workspaces`.

A throwaway probe on NixOS 25.11 x86_64 established the following:

- The official installer downloaded and verified stable Pi Roam build `202612251826`.
- Without Nix's `libstdc++`, the installer's bundled Node check failed because `libstdc++.so.6` was unavailable.
- With Nix's GCC library path supplied, the installer completed and Pi Roam `1.12.0`, Node `v26.15.1`, `pi-env`, and esbuild `0.28.2` ran successfully.
- An isolated Pi Roam server returned HTTP `200`.
- The workspace's Podman runtime could not create its UID mapping, so a full `nixos/nix` container run remains outstanding. ARM64 support was intentionally deferred: the `bun` binary and FHS loader in the `dockerTools.buildImage` approach are x86_64-specific.

## Goals

- Add a NixOS-based variant without changing the existing Debian image's behavior.
- Preserve Pi Roam's release verification, XDG paths, `/data` persistence, `/workspace`, entrypoint behavior, and non-root execution.
- Make the coder tools and NixOS compatibility wiring explicit and reproducible.
- Prove that the bundled Pi Roam runtime works with NixOS libraries before publishing the variant.

## Non-goals

- Replacing or removing the Debian image.
- Changing Pi Roam's release format or download verification process.
- Publishing a NixOS image before the required smoke tests pass.
- Adding unrelated workspace tooling beyond what is needed for the coder-workbench variant.

## Approach

Use a new `Dockerfile.nixos` based on an immutable, architecture-appropriate `nixos/nix` image. Reuse the existing installer and entrypoint. Install the selected coding tools through a pinned Nixpkgs input, and add the NixOS FHS compatibility layer before running the installer's runtime checks.

The implementation must pin the base image and Nixpkgs revision rather than relying on mutable `latest` tags. The variant currently targets `linux/amd64` only: the `bun` binary and FHS loader wiring in `image.nix` are x86_64-specific. ARM64 support is a future improvement and must be added explicitly (new flake system, architecture-specific loader and bun paths) rather than assumed.

## Components and data flow

1. The NixOS image provides Nix, the pinned development tools, and the required shared-library paths.
2. The existing installer downloads the selected Pi Roam channel into `/opt/pi-roam`, verifies each piece, and checks the bundled Node runtime.
3. The existing entrypoint creates the XDG directories and starts `pi-roam server` with the existing `PI_ROAM_*` environment variables.
4. `/data` remains the persistent volume and `/workspace` remains the default working directory.
5. The existing health check and port `8799` behavior remain unchanged.

## NixOS compatibility requirements

Reuse the relevant `coder-workspaces/image.nix` patterns:

- Provide the Nix glibc loader and standard C runtime libraries through FHS paths.
- Provide `libstdc++.so.6`, `libgcc_s.so.1`, zlib, and OpenSSL libraries at paths required by the bundled binaries and coding tools.
- Set `LD_LIBRARY_PATH` to the Nix library directories needed by the image.
- Create `/etc/NIXOS` so tools that detect NixOS select the GNU-compatible runtime.
- Do not add a musl loader or otherwise change the runtime selection to musl.
- Keep the non-root `pi` user and UID/GID configurable through the existing build arguments.

Do not bypass the installer's runtime checks: a failed Node check must fail the image build.

## Error handling and security

- Preserve the installer's size and SHA-256 checks and its channel/build validation.
- Fail the build if Node, esbuild, `pi-env`, or the Pi Roam CLI cannot execute with the image's Nix libraries.
- Preserve restrictive permissions on Pi Roam's XDG directories and avoid mounting sensitive host paths by default.
- Do not print owner sign-in links or other credentials during automated smoke tests.

## Verification

The implementation plan must include these checks:

1. Build the NixOS variant for `linux/amd64` and inspect the resulting image.
2. Verify `pi-roam --version`, the bundled Node version, `pi-env`, and esbuild.
3. Start the server with isolated XDG directories and confirm an HTTP response without exposing sign-in credentials.
4. Confirm `/workspace` is writable by the non-root user and `/data` persists across container recreation.
5. Build and test `linux/amd64`. ARM64 is not currently supported; adding it requires architecture-specific loader and bun changes in `image.nix`.
6. Run the existing Debian image smoke checks to confirm no regression.
7. Add or update CI coverage for the NixOS variant once its build and runtime checks are reliable.

## Delivery

The specification will be reviewed before an implementation plan is written. No implementation, push, PR, or publish step is authorized by this specification.
