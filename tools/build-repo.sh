#!/usr/bin/env bash
# build-repo.sh — regenerate APT indexes and (owner-run) sign Release files.
# Usage: tools/build-repo.sh [--no-sign] [--dist CODENAME]...
# Signing requires APT_SIGNING_KEY set to the owner's GPG key id/fingerprint.
# Signing is interactive when the key has a passphrase: run in a terminal with
# GPG_TTY exported so pinentry can prompt.
set -u

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PUBLIC="$REPO/public"
POOL="$PUBLIC/pool"
DISTS_CONF="$REPO/tools/dists.conf"
COMPONENT="main"
ARCH="amd64"
SIGN=1
declare -a DISTS=()

fail() { echo "ERROR: $*" >&2; exit 1; }

while [ "$#" -gt 0 ]; do
    case "$1" in
        --no-sign) SIGN=0; shift ;;
        --dist)
            [ "$#" -ge 2 ] || fail "--dist requires a codename"
            DISTS+=("$2"); shift 2 ;;
        --dist=*) DISTS+=("${1#--dist=}"); shift ;;
        -h|--help)
            echo "usage: $0 [--no-sign] [--dist CODENAME]..."
            exit 0 ;;
        *) fail "unknown argument: $1" ;;
    esac
done

[ -d "$PUBLIC" ] || fail "missing $PUBLIC"
if [ ! -d "$POOL" ]; then
    mkdir -p "$POOL" || fail "cannot create $POOL"
fi

if [ "${#DISTS[@]}" -eq 0 ]; then
    [ -f "$DISTS_CONF" ] || fail "missing $DISTS_CONF"
    while IFS= read -r line; do
        line="${line%%#*}"
        line="$(printf '%s' "$line" | tr -d '[:space:]')"
        if [ -n "$line" ]; then
            DISTS+=("$line")
        fi
    done < "$DISTS_CONF"
fi
[ "${#DISTS[@]}" -gt 0 ] || fail "no dist codenames configured"

command -v apt-ftparchive >/dev/null 2>&1 || fail "apt-ftparchive not found"
if [ "$SIGN" -eq 1 ]; then
    [ -n "${APT_SIGNING_KEY:-}" ] || fail "APT_SIGNING_KEY (GPG key id/fingerprint) is required for signing; owner-run. Use --no-sign only for local testing."
    command -v gpg >/dev/null 2>&1 || fail "gpg not found"
fi

TMP="$(mktemp -d)" || fail "mktemp -d"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

NEW_DISTS="$TMP/dists"
mkdir -p "$NEW_DISTS" || fail "mkdir $NEW_DISTS"

if ! ( cd "$PUBLIC" && apt-ftparchive packages pool > "$TMP/Packages" ); then
    fail "apt-ftparchive packages failed"
fi

for dist in "${DISTS[@]}"; do
    case "$dist" in
        *[!a-z0-9]*) fail "invalid dist codename: $dist" ;;
    esac
    distdir="$NEW_DISTS/$dist"
    archdir="$distdir/$COMPONENT/binary-$ARCH"
    mkdir -p "$archdir" || fail "mkdir $archdir"
    cp "$TMP/Packages" "$archdir/Packages" || fail "copy Packages"
    gzip -9 -n -c "$archdir/Packages" > "$archdir/Packages.gz" || fail "gzip Packages"

    if ! ( cd "$NEW_DISTS" && apt-ftparchive \
        -o APT::FTPArchive::Release::Origin=kpiq-apt \
        -o APT::FTPArchive::Release::Label=kpiq-apt \
        -o "APT::FTPArchive::Release::Suite=$dist" \
        -o "APT::FTPArchive::Release::Codename=$dist" \
        -o "APT::FTPArchive::Release::Architectures=$ARCH" \
        -o "APT::FTPArchive::Release::Components=$COMPONENT" \
        -o "APT::FTPArchive::Release::Description=kpiq APT repository ($dist)" \
        release "$dist" > "$TMP/Release" ); then
        fail "apt-ftparchive release failed for $dist"
    fi
    cp "$TMP/Release" "$distdir/Release" || fail "copy Release"

    if [ "$SIGN" -eq 1 ]; then
        # No --batch here: a passphrase-protected key needs pinentry to prompt.
        if ! gpg --yes --local-user "$APT_SIGNING_KEY" --clearsign \
            --output "$distdir/InRelease" "$distdir/Release"; then
            fail "gpg clearsign failed for $dist (is GPG_TTY exported and pinentry available?)"
        fi
        if ! gpg --yes --local-user "$APT_SIGNING_KEY" --armor --detach-sign \
            --output "$distdir/Release.gpg" "$distdir/Release"; then
            fail "gpg detach-sign failed for $dist (is GPG_TTY exported and pinentry available?)"
        fi
    else
        echo "WARNING: unsigned indexes generated for $dist (--no-sign; do not publish)"
    fi
    echo "Built dist: $dist ($archdir)"
done

# Replace public/dists only after every dist built and signed successfully.
rm -rf "$PUBLIC/dists.new" || fail "clean dists.new"
cp -a "$NEW_DISTS" "$PUBLIC/dists.new" || fail "stage dists.new"
rm -rf "$PUBLIC/dists" || fail "remove old dists"
mv "$PUBLIC/dists.new" "$PUBLIC/dists" || fail "install dists"
echo "Done. Indexes under $PUBLIC/dists/"
