# Debian Repository and Packaging Notes

This document collects the considerations for publishing `.deb` packages of
this MPD fork in a signed Debian/apt repository.

## Source State

- Base: upstream MPD 0.25.3.
- Patch: a single modified file, `src/output/plugins/AlsaOutputPlugin.cxx`.
  It adds the `integer_upsampling` and `integer_upsampling_allowed` ALSA
  output options. Both default to disabled, so the patched binary remains
  backward compatible with upstream configurations.
- Because the patch only affects the ALSA output plugin, a single patched
  `mpd` binary is sufficient; shipping both `mpd` and `mpd-ups` is optional.
- Upstream MPD leaves Debian packaging to Debian. A `debian/` directory must
  therefore be created or adapted from Debian's existing `mpd` packaging.

## Target Architectures

| Docker/platform name | Debian architecture | Notes |
| --- | --- | --- |
| `linux/amd64` | `amd64` | Native build. |
| `linux/arm64/v8` | `arm64` | Native ARM64 runner or cross/emulated build. |
| `linux/arm/v7` | `armhf` | ARM32 hard-float; QEMU emulation is slow, native ARMv7 builder preferred. |

## Target Debian Releases

### Guiding rule

**Build separately for every Debian release.** Do not reuse binaries between
suites:

- Built binaries are dynamically linked against roughly 60 libraries.
- Trixie binaries, for example, link against `libfmt.so.10`, ICU 76, ffmpeg
  61, and a newer glibc; bookworm has glibc 2.36, fmt 9, ffmpeg 5.1, ICU 72,
  and different sonames.
- A package must also have `Depends` matching the target release, which is
  best generated with `dpkg-shlibdeps` inside a build container of that
  release.
- The upstream precompiled binaries in the Docker images are built on Debian
  trixie and are not suitable for bookworm or older distributions.

### Trixie (current stable)

- Primary target.
- Existing `mpd-compiler-docker` build approach (Debian trixie container,
  meson/ninja from source) works and produces binaries linked against trixie.
- Requested architectures: `amd64`, `arm64`, `armhf`.

### Bookworm (oldstable)

- Supportable, but requires its own build and repository suite.
- Bookworm ships `meson 1.0.1`, while MPD 0.25.3 requires `meson >= 1.2`.
  Use `meson` from `bookworm-backports` (1.7.0) in the build container only;
  the resulting package does not depend on meson.
- Bookworm ships GCC 12.2. Upstream MPD documents GCC 12 as the minimum
  supported compiler, so C++23 support is expected to work.
- Older runtime/build dependencies (fmt 9.1, ffmpeg 5.1, ICU 72, liburing 2.3,
  libopenmpt 0.6.9, etc.) are the main unknown. A test build is needed; small
  compatibility patches or disabling an incompatible optional plugin may be
  required.
- Official bookworm `mpd` is 0.23.12, so a `0.25.3+ups1-1` package sorts
  higher and is selected by apt when the repository is enabled.

### Sid (unstable) and Testing

Supporting sid is technically possible, but it is **not recommended as a
first-class target** for a small third-party repository:

- Sid is a rolling development suite with no stable library ABI baseline.
  Transitions (e.g. fmt, ICU, ffmpeg, Boost soname bumps) can make an
  already-built `.deb` uninstallable within weeks because its `Depends` no
  longer resolve.
- Debian handles this with archive-wide transition rebuilds; a standalone
  repository does not have that machinery. Packages would need periodic
  rebuilds triggered by dependency transitions, not only MPD releases.
- Sid has no release-style security/support guarantee.
- Current reference point: sid carries `mpd 0.24.20`, GCC 16, meson 1.12.
  The fork's `0.25.3+ups1-1` would build and sort higher, but its runtime
  dependencies would still drift.

Recommended approach for sid, if desired at all:

- Offer it as an explicitly **experimental / best-effort** suite, clearly
  documented as possibly outdated or uninstallable.
- Rebuild it on a schedule (e.g. weekly CI cron) or on demand via
  `workflow_dispatch`, rather than only on MPD releases.
- Alternatively publish sid `.deb` artifacts as CI/release artifacts instead
  of a maintained apt suite.
- Testing generally follows sid; the same caveats apply.

**Recommendation:** fully support **bookworm + trixie** first. Add sid only
as an optional experimental suite with scheduled rebuilds, or skip it.

## Packaging Approach

### Package form

Use a proper Debian source package built with `dpkg-buildpackage` inside a
container/rootfs of the target Debian release, rather than ad-hoc repackaging
of prebuilt binaries:

- Adapt Debian's `debian/` packaging for `mpd` to upstream 0.25.3, or create a
  minimal `debian/` with meson build rules.
- Apply the fork patch as a quilt patch (or include it in the source).
- Use version `0.25.3+ups1-1` (or similar) across suites.
- Let `dh_shlibdeps` compute the long runtime dependency list automatically.
- Install the systemd unit/socket, default configuration, documentation, and
  man pages as appropriate.
- Validate with `lintian`.

### Package naming options

1. **`mpd` (replaces distribution package)** — apt picks it because
   `0.25.3+ups1-1` is newer than official bookworm/trixie/sid versions.
   Simplest for users; overrides the distribution's `mpd`.
2. **`mpd-ups` (coexists with distribution `mpd`)** — installs a separate
   binary path (e.g. `/usr/bin/mpd-ups`) and service. Avoids taking over the
   `mpd` package name, but requires separate service/configuration plumbing.

Decision still open; the default proposal is packaging as `mpd` with the
`+ups1` version suffix.

### Licensing / source distribution

MPD is GPLv2. Publish the corresponding source package (`.dsc`, orig tarball,
Debian tarball) in the repository source section or provide an exact source
reference for each binary release.

## Repository Structure and Signing

- Use `reprepro` or `apt-ftparchive` to generate repository metadata.
- Suites: `dists/bookworm` and `dists/trixie` (plus optional experimental
  `dists/sid`), component `main`, architectures `amd64`, `arm64`, `armhf`.
- Generate `Packages`, `Release`, and signed `InRelease` files.
- Sign with a dedicated GPG key; publish the public key and use
  `signed-by=` in apt source lines (do not rely on deprecated `apt-key`).
- Hosting can be static HTTPS: GitHub Pages, Cloudflare Pages/R2, or an
  existing server. Repository size is small (a few MB per architecture).
- Example user configuration:

  ```bash
  sudo install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://repo.example/mpd/key.gpg \
    | sudo tee /etc/apt/keyrings/mpd-ups.gpg >/dev/null
  echo "deb [signed-by=/etc/apt/keyrings/mpd-ups.gpg] https://repo.example/mpd bookworm main" \
    | sudo tee /etc/apt/sources.list.d/mpd-ups.list
  sudo apt update
  sudo apt install mpd
  ```

  Trixie users use `trixie` instead of `bookworm`. Never point a bookworm
  system at the trixie suite or vice versa.

## CI Build Matrix

Build as a matrix of **codename × architecture**:

- `bookworm` × `{amd64, arm64, armhf}`
- `trixie` × `{amd64, arm64, armhf}`
- Optional experimental: `sid` × `{amd64, arm64, armhf}`

Runner suggestions:

- `amd64`: native `ubuntu-latest` runner.
- `arm64`: native `ubuntu-24.04-arm` runner where available.
- `armhf`: QEMU (`docker/setup-qemu-action`) or a native ARMv7 builder.
  QEMU C++ builds are slow and should use caching.
- Containers: `debian:bookworm-slim` / `debian:trixie-slim`; for bookworm,
  enable `bookworm-backports` in the build container to obtain a recent meson.
- Local podman builds on the Manjaro host currently require installing
  `qemu-user-static` and registering binfmt handlers for ARM builds.

Suggested pipeline: build `.deb`s per matrix leg -> collect artifacts ->
generate/update apt repository -> sign -> publish static files. Keep ccache
and apt/build caches to reduce rebuild time. If sid is included, add a
scheduled rebuild job.

## Effort Estimates

| Task | One-time effort |
| --- | --- |
| Debian packaging (`debian/`, build deps, systemd, shlibdeps) | 4–8 hours |
| Multi-arch build setup (amd64/arm64/armhf) | 3–6 hours |
| Apt repo generation, GPG signing, hosting, install docs | 2–4 hours |
| Optional CI automation for releases | 2–4 hours |
| **Trixie-only MVP** | **~1 day (6–10 hours)** |
| **Clean, automated bookworm + trixie setup** | **2–3 days** |
| Adding bookworm if it compiles cleanly | +3–5 hours |
| Adding bookworm if patches/plugin disables are needed | +1–2 days |
| Adding experimental sid suite | +2–3 hours setup, plus ongoing rebuilds |
| Ongoing per MPD release with CI | ~10–20 minutes |
| Ongoing per MPD release manually | ~1–2 hours |

## Open Decisions

1. Target suites: bookworm + trixie, and whether to include experimental sid.
2. Package identity: `mpd` replacing the distribution package, or `mpd-ups`.
3. Repository hosting location and GPG key ownership/rotation.
4. Whether to ship both upstream and patched binaries in the packages.
