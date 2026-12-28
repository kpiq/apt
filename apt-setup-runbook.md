# kpiq/apt — setup and publishing runbook

This is the single source of truth for the public GitHub-hosted APT
repository. GitHub Pages serves the static repository tree from `public/`;
APT indexes are generated locally and signed with an owner-held GPG key.

- **Repository:** <https://github.com/kpiq/apt>
- **APT base URL:** <https://kpiq.github.io/apt/>
- **Public key:** `public/keyrings/kpiq-apt.gpg` (binary OpenPGP public key only)

## Layout

```
.
├── apt-setup-runbook.md          # this runbook (SSOT)
├── NEXT-SESSION.md               # pending tasks
├── tools/
│   ├── dists.conf                # Ubuntu codenames served (one per line)
│   ├── build-repo.sh             # generate indexes + sign Release files
│   ├── add-package.sh            # gate + copy a .deb into public/pool
│   └── audit_public.py           # sanitization gate (fail-closed)
├── public/                       # GitHub Pages site root
│   ├── index.html
│   ├── keyrings/kpiq-apt.gpg     # public signing key
│   ├── pool/main/<x>/<pkg>/*.deb # packages (shared across dists)
│   └── dists/<codename>/         # per-Ubuntu-codename indexes
└── .github/workflows/pages.yml   # static Actions Pages deploy
```

## Dists, components, architecture

Each supported Ubuntu codename gets its own `dists/<codename>/` tree over the
shared `public/pool/`. The configured codenames live in `tools/dists.conf`
(currently `noble` and `resolute`); add or remove a line and re-run
`tools/build-repo.sh`.

- Component: `main`
- Architecture index: `amd64` (an `Architecture: all` package is listed in
  the same index)
- Package pool path: `pool/main/<first-letter>/<package>/<file>.deb`

## Sanitization gate (mandatory)

Nothing may be published until the gate passes. The gate is
`tools/audit_public.py`:

```bash
# audit the whole repository (including every .deb under public/pool)
tools/audit_public.py

# audit one candidate .deb before adding it
tools/audit_public.py --deb /path/to/package.deb
```

It scans every tracked text file and every extracted `.deb` payload
(control metadata, maintainer scripts, docs, scripts, and `strings` of
binaries) for:

- email addresses other than the allowed public placeholders
  (`@example.com`, `@users.noreply.github.com`),
- secret-like material (`PRIVATE KEY` blocks, token prefixes),
- private hostnames, usernames, internal paths, and internal project names.

Private identifiers are **not embedded in this public script**. Supply the
local regex through one of:

1. `--private-pattern REGEX`
2. `APT_AUDIT_PRIVATE_PATTERN` in the environment
3. the gitignored local file `tools/private-patterns.local` (one regex per
   line; blank lines and `#` comments ignored)

The gate fails closed (exit 2) if no private pattern is configured. Exit 0
means clean; exit 1 lists findings. `tools/add-package.sh` refuses to add a
package unless the gate passes.

## Signing key (owner-run)

The signing key is created and held by the owner outside this repository.
Never commit a private key, passphrase, or key backup, and never add signing
secrets to GitHub Actions. Only the public key is published.

```bash
# 1. Create a dedicated signing key (owner terminal; local GPG keyring)
gpg --quick-generate-key \
  "kpiq APT repository signing key <kpiq@users.noreply.github.com>" \
  ed25519 sign 5y

# 2. Read its fingerprint
gpg --list-keys --with-colons "kpiq APT repository signing key" \
  | awk -F: '/^fpr:/ {print $10; exit}'

# 3. Export ONLY the public key into the repository (binary, NOT --armor:
#    APT signed-by= rejects ASCII-armored .gpg keyrings as unsupported filetype)
gpg --export <FINGERPRINT> > public/keyrings/kpiq-apt.gpg

# 4. Confirm non-empty binary key and no private material staged
test -s public/keyrings/kpiq-apt.gpg || echo "ERROR: empty export"
git status --short
```

`tools/build-repo.sh` signs with the key named by `APT_SIGNING_KEY`. For a
passphrase-protected key, run it in a terminal with `GPG_TTY` exported so
pinentry can prompt:

```bash
export GPG_TTY="$(tty)"
APT_SIGNING_KEY=<FINGERPRINT> tools/build-repo.sh
```

For each codename it regenerates `Packages` and `Packages.gz`, writes
`Release`, then creates `InRelease` (clearsign) and `Release.gpg` (detached
armored signature). The new `dists/` tree is built in a temporary directory
and replaces `public/dists/` only after every codename signs successfully, so
a failed signing run leaves no partial unsigned indexes behind. `--no-sign`
exists only for local testing; never publish unsigned indexes.

## Publishing workflow

Packages are built and sanitized in their own project repositories; this
repository only collects sanitized `.deb` files.

```bash
# 1. Sanitize/build the package in its owning project, then add it here:
tools/add-package.sh /path/to/package_version_arch.deb

# 2. Owner signs the indexes locally:
APT_SIGNING_KEY=<FINGERPRINT> tools/build-repo.sh

# 3. Run the gate again, review the diff, commit and push:
tools/audit_public.py
git add public/ && git commit -m "Publish <package> <version>"
git push origin main
```

`add-package.sh` enforces immutability: an existing file with the same name
and different SHA-256 is refused.

## GitHub Pages

`.github/workflows/pages.yml` deploys the `public/` directory on every push to
`main` using GitHub Actions Pages (static upload, no Jekyll build). The
workflow also fails if private key material is found in the tree.

## Client configuration

Use a keyring file under `/etc/apt/keyrings/` with `signed-by=`; never use
`apt-key` or `[trusted=yes]` in production.

```bash
# Fetch the public key and install it root-owned, world-readable
curl -fsSL https://kpiq.github.io/apt/keyrings/kpiq-apt.gpg -o /tmp/kpiq-apt.gpg
pkexec env PATH="$PATH" install -d -m 0755 /etc/apt/keyrings
pkexec env PATH="$PATH" install -o root -g root -m 0644 \
  /tmp/kpiq-apt.gpg /etc/apt/keyrings/kpiq-apt.gpg
rm -f /tmp/kpiq-apt.gpg

# Add the source (use the codename matching the host: noble or resolute)
echo 'deb [signed-by=/etc/apt/keyrings/kpiq-apt.gpg] https://kpiq.github.io/apt resolute main' \
  | pkexec env PATH="$PATH" tee /etc/apt/sources.list.d/kpiq-apt.list
pkexec env PATH="$PATH" chmod 0644 /etc/apt/sources.list.d/kpiq-apt.list

# Update and install
pkexec env PATH="$PATH" apt update
pkexec env PATH="$PATH" apt install jjgenperms
```

## Verification

```bash
apt policy jjgenperms
apt-cache show jjgenperms
apt-get download jjgenperms
sha256sum jjgenperms_*.deb
```

On the repository side, check that each `dists/<codename>/` contains
`InRelease`, `Release`, `Release.gpg`, `main/binary-amd64/Packages`, and
`main/binary-amd64/Packages.gz`.
