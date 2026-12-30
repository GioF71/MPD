#!/usr/bin/env bash
#
# Build a binary Debian package inside a container for the target Debian
# release and architecture.
#
# Environment variables:
#   DEBIAN_SUITE      Debian release codename (default: trixie)
#   PLATFORM          Docker platform (default: linux/amd64)
#   DEB_ARCH          Debian architecture (default: amd64)
#   IMAGE             Build container image (default: debian:<suite>-slim,
#                     or arm32v5/debian:bookworm-slim for bookworm armel)
#   CONTAINER_ENGINE  Container engine (default: docker)
#   JOBS              Parallel build jobs (default: nproc)
#   ARTIFACT_DIR      Output directory for .deb files (default: ./artifacts)

set -euo pipefail

DEBIAN_SUITE="${DEBIAN_SUITE:-trixie}"
PLATFORM="${PLATFORM:-linux/amd64}"
DEB_ARCH="${DEB_ARCH:-amd64}"
if [[ -z "${IMAGE:-}" ]]; then
  if [[ "$DEBIAN_SUITE" == bookworm && "$DEB_ARCH" == armel ]]; then
    # The official debian:bookworm-slim manifest has no linux/arm/v5 entry;
    # the architecture-specific Docker Hub image does.
    IMAGE="arm32v5/debian:bookworm-slim"
  else
    IMAGE="debian:${DEBIAN_SUITE}-slim"
  fi
fi
CONTAINER_ENGINE="${CONTAINER_ENGINE:-docker}"
JOBS="${JOBS:-$(nproc)}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT_DIR="${ARTIFACT_DIR:-$ROOT/artifacts}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/src" "$WORK/out" "$OUT_DIR"

# Copy the working tree without VCS data, build outputs, or previous Debian
# build artifacts.
tar -C "$ROOT" \
  --exclude=./.git \
  --exclude=./output \
  --exclude=./build \
  --exclude=./artifacts \
  --exclude=./debian/.debhelper \
  --exclude=./debian/files \
  --exclude=./debian/mpd \
  --exclude=./debian/mpd-dbgsym \
  --exclude=./debian/tmp \
  --exclude='./debian/*.debhelper' \
  --exclude='./debian/*.substvars' \
  --exclude='./obj-*' \
  -cf - . | tar -xf - -C "$WORK/src"

echo "Building Debian ${DEBIAN_SUITE} package for ${DEB_ARCH} (${PLATFORM})"
echo "Container image: ${IMAGE}, jobs: ${JOBS}"

# Keep the source mount read-only and perform the build inside the container
# filesystem. Only the resulting .deb is copied into the host-owned output
# directory; this avoids leaving root-owned build trees on the host (which
# cannot be removed by the unprivileged CI user).
"$CONTAINER_ENGINE" run --rm \
  --platform "$PLATFORM" \
  -v "$WORK/src:/src:ro" \
  -v "$WORK/out:/out" \
  -w / \
  -e DEBIAN_FRONTEND=noninteractive \
  -e DEBIAN_SUITE="$DEBIAN_SUITE" \
  -e DEB_ARCH="$DEB_ARCH" \
  -e JOBS="$JOBS" \
  "$IMAGE" \
  bash -c '
    set -euo pipefail

    mkdir -p /build/src
    cp -a /src/. /build/src/
    cd /build/src

    if [ "${DEBIAN_SUITE}" = bookworm ]; then
      echo "deb http://deb.debian.org/debian bookworm-backports main" \
        > /etc/apt/sources.list.d/backports.list
    fi

    apt-get update -qq
    apt-get install -y --no-install-recommends \
      build-essential fakeroot devscripts equivs ca-certificates

    if [ "${DEBIAN_SUITE}" = bookworm ]; then
      # MPD 0.25.x requires meson >= 1.2; bookworm main has 1.0.1.
      apt-get install -y --no-install-recommends -t bookworm-backports meson
    fi

    # Install all Build-Depends declared in debian/control.
    mk-build-deps --install --remove \
      --tool "apt-get -y --no-install-recommends" debian/control

    DEB_BUILD_OPTIONS=noautodbgsym \
      dpkg-buildpackage -b -us -uc -j"${JOBS}"

    deb="$(ls /build/mpd_*_"${DEB_ARCH}".deb | head -n1)"
    cp "$deb" /out/
  '

cp "$WORK"/out/*.deb "$OUT_DIR"/
ls -lh "$OUT_DIR"/*.deb
