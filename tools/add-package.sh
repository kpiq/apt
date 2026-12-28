#!/usr/bin/env bash
# add-package.sh — sanitization gate + copy a .deb into public/pool/main.
# Usage: tools/add-package.sh /path/to/package_version_arch.deb
set -u

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PUBLIC="$REPO/public"
POOL="$PUBLIC/pool/main"

fail() { echo "ERROR: $*" >&2; exit 1; }

[ "$#" -eq 1 ] || fail "usage: $0 /path/to/package.deb"
DEB="$1"
[ -f "$DEB" ] || fail "not a file: $DEB"
command -v dpkg-deb >/dev/null 2>&1 || fail "dpkg-deb not found"

if ! dpkg-deb --info "$DEB" >/dev/null 2>&1; then
    fail "not a valid .deb: $DEB"
fi

PKG="$(dpkg-deb -f "$DEB" Package)" || fail "cannot read Package field"
VERSION="$(dpkg-deb -f "$DEB" Version)" || fail "cannot read Version field"
ARCH="$(dpkg-deb -f "$DEB" Architecture)" || fail "cannot read Architecture field"
[ -n "$PKG" ] || fail "empty Package field"
[ -n "$VERSION" ] || fail "empty Version field"
case "$PKG" in
    *[!a-z0-9+.-]*) fail "invalid package name: $PKG" ;;
esac
case "$ARCH" in
    amd64|all) ;;
    *) fail "unsupported architecture: $ARCH (expected amd64 or all)" ;;
esac

FIRST="${PKG:0:1}"
DEST_DIR="$POOL/$FIRST/$PKG"
DEST="$DEST_DIR/$(basename "$DEB")"

if [ -e "$DEST" ]; then
    OLD_SHA="$(sha256sum "$DEST" | awk '{print $1}')" || fail "sha256sum $DEST"
    NEW_SHA="$(sha256sum "$DEB" | awk '{print $1}')" || fail "sha256sum $DEB"
    if [ "$OLD_SHA" = "$NEW_SHA" ]; then
        echo "Already present (identical sha256): $DEST"
        exit 0
    fi
    fail "immutability: $DEST exists with different sha256 (old=$OLD_SHA new=$NEW_SHA)"
fi

echo "Running sanitization gate on candidate: $DEB"
if ! python3 "$REPO/tools/audit_public.py" --deb "$DEB"; then
    fail "sanitization gate FAILED for $DEB — not added"
fi

install -d -m 0755 "$DEST_DIR" || fail "create $DEST_DIR"
install -m 0644 "$DEB" "$DEST" || fail "copy $DEB -> $DEST"

echo "Running repository-wide sanitization gate..."
if ! python3 "$REPO/tools/audit_public.py"; then
    rm -f "$DEST" || true
    rmdir "$DEST_DIR" 2>/dev/null || true
    fail "repository audit FAILED — copy rolled back"
fi

echo
echo "Added: $DEST"
echo "Next (owner-run):"
echo "  APT_SIGNING_KEY=<FINGERPRINT> tools/build-repo.sh"
echo "  tools/audit_public.py"
echo "  git add public/ && git commit && git push origin main"
