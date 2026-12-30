#!/usr/bin/env bash
#
# Generate and sign a single-suite Debian APT repository from built .deb
# artifacts.
#
# Required environment variables:
#   APT_GPG_PRIVATE_KEY  ASCII-armored GPG private key used to sign the repo
#
# Optional environment variables:
#   APT_GPG_PASSPHRASE   Passphrase for the signing key
#   APT_GPG_KEY_ID       Key ID/fingerprint to use for signing
#   DEBIAN_SUITE         Suite/codename to publish (default: trixie)
#   ARCHITECTURES        Space-separated Debian architectures
#                        (default: "amd64 arm64 armhf armel")
#   ARTIFACTS_DIR        Directory containing built .deb files
#                        (default: ./artifacts)
#   SITE_DIR             Output repository root (default: ./site)
#   REPO_URL             Public repository URL used in the index page
#                        (default: https://giof71.github.io/MPD)

set -euo pipefail

DEBIAN_SUITE="${DEBIAN_SUITE:-trixie}"
ARCHITECTURES="${ARCHITECTURES:-amd64 arm64 armhf armel}"
COMPONENT="main"
ARTIFACTS_DIR="${ARTIFACTS_DIR:-artifacts}"
SITE_DIR="${SITE_DIR:-site}"
REPO_URL="${REPO_URL:-https://giof71.github.io/MPD}"
REPO_URL="${REPO_URL%/}"
KEYRING_NAME="mpd-ups-archive-keyring.asc"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

if [[ -z "${APT_GPG_PRIVATE_KEY:-}" ]]; then
  echo "::error::APT_GPG_PRIVATE_KEY is not set (configure the repository signing key in GitHub secrets)" >&2
  exit 1
fi

if [[ ! -d "$ARTIFACTS_DIR" ]]; then
  echo "::error::Artifacts directory not found: $ARTIFACTS_DIR" >&2
  exit 1
fi

WORK="$(mktemp -d)"
export GNUPGHOME="$WORK/gnupg"
mkdir -p "$GNUPGHOME"
chmod 700 "$GNUPGHOME"
trap 'rm -rf "$WORK"' EXIT

printf '%s\n' "$APT_GPG_PRIVATE_KEY" | gpg --batch --import

KEY_ID="${APT_GPG_KEY_ID:-$(gpg --batch --list-secret-keys --with-colons \
  | awk -F: '$1 == "sec" { print $5; exit }')}"

if [[ -z "$KEY_ID" ]]; then
  echo "::error::No signing key found in APT_GPG_PRIVATE_KEY" >&2
  exit 1
fi

GPG_SIGN=(gpg --batch --yes --pinentry-mode loopback --local-user "$KEY_ID")
if [[ -n "${APT_GPG_PASSPHRASE:-}" ]]; then
  GPG_SIGN+=(--passphrase "$APT_GPG_PASSPHRASE")
fi

shopt -s nullglob
for arch in $ARCHITECTURES; do
  debs=("$ARTIFACTS_DIR"/mpd_*_"$arch".deb)
  if (( ${#debs[@]} == 0 )); then
    echo "::error::No .deb found for architecture ${arch} in ${ARTIFACTS_DIR}" >&2
    exit 1
  fi
done

# SITE_DIR is a persistent checkout and may contain other Debian suites.
# Replace only the current suite's pool directory and metadata.
SUITE_POOL="pool/$DEBIAN_SUITE/$COMPONENT/m/mpd"
rm -rf "$SITE_DIR/$SUITE_POOL" "$SITE_DIR/dists/$DEBIAN_SUITE"
mkdir -p "$SITE_DIR/$SUITE_POOL" "$SITE_DIR/dists/$DEBIAN_SUITE"

for arch in $ARCHITECTURES; do
  debs=("$ARTIFACTS_DIR"/mpd_*_"$arch".deb)
  cp "${debs[@]}" "$SITE_DIR/$SUITE_POOL/"
done

for arch in $ARCHITECTURES; do
  bin_dir="$SITE_DIR/dists/$DEBIAN_SUITE/$COMPONENT/binary-$arch"
  pool_dir="$WORK/$arch/$SUITE_POOL"
  mkdir -p "$bin_dir" "$pool_dir"

  # apt-ftparchive records paths relative to the current directory. Stage an
  # architecture-specific pool so that each Packages file lists only its own
  # architecture while retaining the canonical pool/trixie|bookworm path.
  cp "$SITE_DIR"/"$SUITE_POOL"/mpd_*_"$arch".deb "$pool_dir/"
  (cd "$WORK/$arch" && apt-ftparchive packages "$SUITE_POOL") \
    > "$bin_dir/Packages"
  gzip -9nc "$bin_dir/Packages" > "$bin_dir/Packages.gz"
  xz -9c "$bin_dir/Packages" > "$bin_dir/Packages.xz"
done

apt-ftparchive \
  -o APT::FTPArchive::Release::Origin="GioF71" \
  -o APT::FTPArchive::Release::Label="mpd-ups" \
  -o APT::FTPArchive::Release::Suite="$DEBIAN_SUITE" \
  -o APT::FTPArchive::Release::Codename="$DEBIAN_SUITE" \
  -o APT::FTPArchive::Release::Architectures="$ARCHITECTURES" \
  -o APT::FTPArchive::Release::Components="$COMPONENT" \
  -o APT::FTPArchive::Release::Description="MPD 0.25.3 with integer upsampling patch (${DEBIAN_SUITE})" \
  release "$SITE_DIR/dists/$DEBIAN_SUITE" \
  > "$WORK/Release"
mv "$WORK/Release" "$SITE_DIR/dists/$DEBIAN_SUITE/Release"

"${GPG_SIGN[@]}" --clearsign \
  --output "$SITE_DIR/dists/$DEBIAN_SUITE/InRelease" \
  "$SITE_DIR/dists/$DEBIAN_SUITE/Release"
"${GPG_SIGN[@]}" --armor --detach-sign \
  --output "$SITE_DIR/dists/$DEBIAN_SUITE/Release.gpg" \
  "$SITE_DIR/dists/$DEBIAN_SUITE/Release"

gpg --batch --armor --export "$KEY_ID" > "$SITE_DIR/$KEYRING_NAME"

cat > "$SITE_DIR/index.html" <<EOF
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>MPD UPS APT Repository</title>
</head>
<body>
  <h1>MPD UPS APT Repository</h1>
  <p>Signed packages for Debian trixie and bookworm (${ARCHITECTURES}).</p>

  <h2>Debian trixie</h2>
  <pre>
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL ${REPO_URL}/${KEYRING_NAME} -o /etc/apt/keyrings/mpd-ups.asc
sudo chmod a+r /etc/apt/keyrings/mpd-ups.asc
echo "deb [signed-by=/etc/apt/keyrings/mpd-ups.asc] ${REPO_URL} trixie main" | sudo tee /etc/apt/sources.list.d/mpd-ups.list
sudo apt update
sudo apt install mpd
  </pre>

  <h2>Debian bookworm</h2>
  <pre>
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL ${REPO_URL}/${KEYRING_NAME} -o /etc/apt/keyrings/mpd-ups.asc
sudo chmod a+r /etc/apt/keyrings/mpd-ups.asc
echo "deb [signed-by=/etc/apt/keyrings/mpd-ups.asc] ${REPO_URL} bookworm main" | sudo tee /etc/apt/sources.list.d/mpd-ups.list
sudo apt update
sudo apt install mpd
  </pre>

  <h2>Browse repository files</h2>
  <ul>
    <li><a href="${KEYRING_NAME}">${KEYRING_NAME}</a> (signing key)</li>
    <li><a href="dists/">dists/</a> (APT metadata)</li>
    <li><a href="pool/">pool/</a> (packages)</li>
  </ul>
</body>
</html>
EOF

generate_dir_index() {
  local abs_dir="$1"
  local rel="${abs_dir#"$SITE_DIR"}"
  rel="${rel#/}"
  local title="${rel%/}"

  {
    printf '<!doctype html>\n<html lang="en">\n<head>\n<meta charset="utf-8">\n<title>%s</title>\n</head>\n<body>\n' "$title"
    printf '<h1>%s</h1>\n' "$title"
    printf '<p><a href="../">..</a></p>\n'
    printf '<ul>\n'

    local entry name size
    while IFS= read -r -d '' entry; do
      name="$(basename "$entry")"
      printf '<li><a href="%s/">%s/</a></li>\n' "$name" "$name"
    done < <(find "$abs_dir" -mindepth 1 -maxdepth 1 -type d -print0 | sort -z)

    while IFS= read -r -d '' entry; do
      name="$(basename "$entry")"
      size="$(stat -c %s "$entry")"
      printf '<li><a href="%s">%s</a> (%s bytes)</li>\n' "$name" "$name" "$size"
    done < <(find "$abs_dir" -mindepth 1 -maxdepth 1 -type f ! -name index.html -print0 | sort -z)

    printf '</ul>\n</body>\n</html>\n'
  } > "$abs_dir/index.html"
}

while IFS= read -r dir; do
  generate_dir_index "$dir"
done < <(find "$SITE_DIR" -mindepth 1 -type d \
  ! -path "$SITE_DIR/.git" ! -path "$SITE_DIR/.git/*" | sort)

echo "Repository generated in ${SITE_DIR} for ${DEBIAN_SUITE}:"
find "$SITE_DIR" -maxdepth 7 -type f ! -path "$SITE_DIR/.git/*" | sort
