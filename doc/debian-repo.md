# Debian Repository and Packaging Notes

This document collects the considerations for publishing `.deb` packages of
this MPD fork in a signed Debian/apt repository.

The implementation targets **Debian bookworm and trixie**, published on
**GitHub Pages** at `https://giof71.github.io/MPD/`.

## Source State

- Base: upstream MPD 0.25.3.
- Patch: a single modified file, `src/output/plugins/AlsaOutputPlugin.cxx`.
  It adds the `integer_upsampling` and `integer_upsampling_allowed` ALSA
  output options. Both default to disabled, so the patched binary remains
  backward compatible with upstream configurations.
- Because the patch only affects the ALSA output plugin, a single patched
  `mpd` binary is sufficient; shipping both `mpd` and `mpd-ups` is optional.
- Upstream MPD leaves Debian packaging to Debian. A `debian/` directory was
  adapted from Debian trixie's `mpd 0.24.4-1` packaging.

## Target Architectures

| Docker/platform name | Debian architecture | Notes |
| --- | --- | --- |
| `linux/amd64` | `amd64` | Native build. |
| `linux/arm64/v8` | `arm64` | Native ARM64 runner or cross/emulated build. |
| `linux/arm/v7` | `armhf` | ARM32 hard-float; QEMU emulation is slow, native ARMv7 builder preferred. |
| `linux/arm/v5` | `armel` | ARM32 EABI soft-float (ARMv5); QEMU emulation is slow, native ARMv5 builder preferred. |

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

- Supported target.
- Package builds and passes its unit tests inside a `debian:trixie-slim`
  container on amd64 (GCC 14, meson 1.7, glibc 2.41, fmt 10, ICU 76,
  ffmpeg 7.1).
- Published architectures: `amd64`, `arm64`, `armhf`, `armel`.

### Bookworm (oldstable)

- Supported target, built separately from trixie.
- Bookworm ships `meson 1.0.1`, while MPD 0.25.3 requires `meson >= 1.2`.
  The build container enables `bookworm-backports` and installs `meson`
  (1.7.0) from there only; the resulting package does not depend on meson.
- Bookworm ships GCC 12.2. It warns that GCC < 14 is old, and rejects a few
  C++23 `constexpr` constructs accepted by newer compilers. These are fixed
  for all suites by `debian/patches/bookworm-gcc12.patch` (remove
  `constexpr` from `GetSteadyPart()` / `ThisFrameSpan()`, and make the
  `bits_per_word` local in `ClearBitsAfter()` non-static).
- The amd64 package builds and passes all 33 unit tests with bookworm's
  GCC 12.2, meson 1.7.0, glibc 2.36, fmt 9.1, ffmpeg 5.1, ICU 72, liburing
  2.3, and libopenmpt 0.6.9.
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

Decision: package as **`mpd`** with the `+ups1` version suffix, replacing or
upgrading the distribution's `mpd` package.

### Licensing / source distribution

MPD is GPLv2. Publish the corresponding source package (`.dsc`, orig tarball,
Debian tarball) in the repository source section or provide an exact source
reference for each binary release.

## Implementation (Bookworm + Trixie on GitHub Pages)

- `debian/` contains the packaging for `mpd 0.25.3+ups1-1`.
- Builds are selected per suite by tag prefix:
  - `trixie/v*` -> trixie build and publish
  - `bookworm/v*` -> bookworm build and publish
  - legacy `v*-ups*` tags map to trixie
  - `workflow_dispatch` has a `suite` choice (`trixie` / `bookworm`)
  - pull requests build trixie only (publish skipped)
- `.github/scripts/build-deb.sh` builds a `.deb` in a
  `debian:trixie-slim` or `debian:bookworm-slim` container for the requested
  platform/architecture. For bookworm armel it uses
  `arm32v5/debian:bookworm-slim` because the official `debian:bookworm-slim`
  manifest has no `linux/arm/v5` entry. For bookworm it adds
  `bookworm-backports` and installs meson from there before installing
  `Build-Depends`.
- `.github/workflows/debian.yml` builds `amd64` (native), `arm64` (native
  `ubuntu-24.04-arm`), `armhf` (QEMU/ARMv7), and `armel` (QEMU/ARMv5), then
  generates the repository and deploys it to GitHub Pages.
- `.github/scripts/publish-apt-repo.sh` updates the persistent repository
  tree without removing other suites. It generates `pool/<suite>/main/m/mpd/`,
  `dists/<suite>/main/binary-{amd64,arm64,armhf,armel}/Packages*`, `Release`,
  `InRelease`, `Release.gpg`, the public key
  `mpd-ups-archive-keyring.asc`, and an `index.html` with install commands.
  It also generates a static `index.html` in every repository directory so
  the Pages site can be browsed directly from the root URL.
- The full repository tree is stored in the `apt-repo` branch; the publish job
  checks out that branch, updates only the selected suite, commits the result,
  and then deploys it via GitHub Pages Actions. Job-level concurrency
  `apt-repository-publish` serializes publishes from different suite runs.
- `.github/workflows/deploy-apt-pages.yml` is a manual workflow that redeploys
  the current `apt-repo` branch to GitHub Pages without rebuilding packages.
- The public key uses a dedicated GPG signing key; the private key and
  optional passphrase are supplied to CI via GitHub Actions secrets
  `APT_GPG_PRIVATE_KEY`, `APT_GPG_PASSPHRASE` (optional), and
  `APT_GPG_KEY_ID` (optional).
- GitHub Pages must be configured with **Source: GitHub Actions**
  (Settings -> Pages). The published URL defaults to
  `https://giof71.github.io/MPD/` and can be overridden with a repository
  variable `APT_REPO_URL`.
- The `github-pages` environment's deployment branch/tag rules must allow the
  branch `debian-packaging` and tag patterns `v*-ups*`, `trixie/v*`, and
  `bookworm/v*`.
- Generate the signing key once, for example:

  ```bash
  gpg --full-generate-key
  KEY_ID=$(gpg --list-secret-keys --with-colons \
    | awk -F: '$1 == "sec" { print $5; exit }')
  gpg --armor --export-secret-keys "$KEY_ID" > apt-signing-key.asc
  ```

  Add the contents of `apt-signing-key.asc` as the `APT_GPG_PRIVATE_KEY`
  secret, and delete the local export afterwards. If the key has a passphrase,
  also add it as `APT_GPG_PASSPHRASE`. The public key is exported by the
  workflow from the imported secret key.
- Repository layout:

  ```text
  https://giof71.github.io/MPD/
  ├── index.html
  ├── mpd-ups-archive-keyring.asc
  ├── pool/
  │   ├── bookworm/main/m/mpd/mpd_0.25.3+ups1-1_<arch>.deb
  │   └── trixie/main/m/mpd/mpd_0.25.3+ups1-1_<arch>.deb
  └── dists/
      ├── bookworm/
      │   ├── InRelease
      │   ├── Release
      │   ├── Release.gpg
      │   └── main/binary-<arch>/Packages{,.gz,.xz}
      └── trixie/
          ├── InRelease
          ├── Release
          ├── Release.gpg
          └── main/binary-<arch>/Packages{,.gz,.xz}
  ```

- User configuration for Debian trixie (use `bookworm` in place of `trixie`
  on Debian bookworm):

  ```bash
  sudo install -m 0755 -d /etc/apt/keyrings
  sudo curl -fsSL https://giof71.github.io/MPD/mpd-ups-archive-keyring.asc \
    -o /etc/apt/keyrings/mpd-ups.asc
  sudo chmod a+r /etc/apt/keyrings/mpd-ups.asc
  echo "deb [signed-by=/etc/apt/keyrings/mpd-ups.asc] https://giof71.github.io/MPD trixie main" \
    | sudo tee /etc/apt/sources.list.d/mpd-ups.list
  sudo apt update
  sudo apt install mpd
  ```

  Never point a bookworm system at the trixie suite or vice versa.

## CI Build Matrix

Each workflow run selects one Debian suite (from the tag prefix or dispatch
input), then builds the architecture matrix for that suite:

- `bookworm` × `{amd64, arm64, armhf, armel}`
- `trixie` × `{amd64, arm64, armhf, armel}`
- Optional experimental: `sid` × `{amd64, arm64, armhf, armel}`

Runner suggestions:

- `amd64`: native `ubuntu-latest` runner.
- `arm64`: native `ubuntu-24.04-arm` runner where available.
- `armhf` / `armel`: QEMU (`docker/setup-qemu-action`) or native ARMv7 /
  ARMv5 builders. QEMU C++ builds are slow and should use caching.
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
| Multi-arch build setup (amd64/arm64/armhf/armel) | 3–6 hours |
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

1. Whether to add an experimental sid suite.
2. Signing key ownership/rotation and whether to set a passphrase.
3. Whether to ship both upstream and patched binaries in the packages.
4. Whether to publish Debian source packages alongside the binary packages.
