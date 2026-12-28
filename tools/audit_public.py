#!/usr/bin/env python3
"""Fail-closed sanitization gate for the public kpiq/apt repository.

Usage:
    tools/audit_public.py                 # audit the whole repository
    tools/audit_public.py --deb FILE.deb  # audit one candidate .deb

Private host/user/internal identifiers are NOT embedded in this public
script. Supply them via one of:
  * --private-pattern REGEX
  * environment variable APT_AUDIT_PRIVATE_PATTERN
  * gitignored local file tools/private-patterns.local
    (one regex per line; blank lines and '#' comments ignored; lines are
    OR-combined)

The gate fails closed (exit 2) when no private pattern is configured.

Exit codes: 0 = clean, 1 = findings, 2 = configuration/usage error.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
SELF = Path(__file__).resolve()
PRIVATE_FILE = REPO / "tools" / "private-patterns.local"

EMAIL_RE = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
ALLOWED_EMAIL_DOMAINS = ("example.com", "users.noreply.github.com")
SECRET_RE = re.compile(
    r"(?:-----BEGIN [A-Z ]*PRIVATE KEY|"
    r"ghp_[A-Za-z0-9]{20,}|gho_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|"
    r"hf_[A-Za-z0-9]{20,}|sk-[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|"
    r"xox[baprs]-[A-Za-z0-9-]{10,}|aws_secret)"
)

SKIP_SUFFIXES = (".gpg", ".asc", ".gz")


def load_private_pattern(arg_pattern):
    raw = arg_pattern or os.environ.get("APT_AUDIT_PRIVATE_PATTERN")
    if not raw and PRIVATE_FILE.is_file():
        lines = []
        for line in PRIVATE_FILE.read_text(encoding="utf-8").splitlines():
            s = line.strip()
            if s and not s.startswith("#"):
                lines.append(s)
        raw = "|".join(f"(?:{line})" for line in lines)
    if not raw:
        print(
            "AUDIT ERROR: no private host/user pattern configured; set "
            "--private-pattern, APT_AUDIT_PRIVATE_PATTERN, or create "
            f"{PRIVATE_FILE} (fail-closed)",
            file=sys.stderr,
        )
        sys.exit(2)
    try:
        return re.compile(raw, re.I)
    except re.error as exc:
        print(f"AUDIT ERROR: invalid private pattern regex: {exc}", file=sys.stderr)
        sys.exit(2)


def scan_text(label, text, pat_private, problems):
    emails = [
        e
        for e in EMAIL_RE.findall(text)
        if not e.lower().endswith(ALLOWED_EMAIL_DOMAINS)
    ]
    if emails:
        problems.append(f"{label}: email-like match {emails[:5]}")
    if SECRET_RE.search(text):
        problems.append(f"{label}: secret-like match {SECRET_RE.findall(text)[:5]}")
    if pat_private.search(text):
        hits = [m.group(0)[:40] for m in list(pat_private.finditer(text))[:5]]
        problems.append(f"{label}: private-pattern match {hits}")


def scan_bytes(label, data, pat_private, problems):
    if b"\x00" in data[:8192]:
        result = subprocess.run(
            ["strings", "-a", "-n", "6"],
            input=data,
            capture_output=True,
        )
        if result.returncode != 0:
            problems.append(f"{label}: strings failed rc={result.returncode}")
            return
        text = result.stdout.decode("latin-1", errors="replace")
        scan_text(f"{label} [strings]", text, pat_private, problems)
    else:
        text = data.decode("utf-8", errors="replace")
        scan_text(label, text, pat_private, problems)


def scan_deb(deb_path, pat_private, problems):
    tmp = tempfile.mkdtemp(prefix="apt-audit-")
    try:
        result = subprocess.run(
            ["dpkg-deb", "-R", str(deb_path), tmp],
            capture_output=True,
            text=True,
        )
        if result.returncode != 0:
            problems.append(
                f"{deb_path.name}: dpkg-deb -R failed: {result.stderr.strip()}"
            )
            return
        root = Path(tmp)
        for p in sorted(root.rglob("*")):
            rel = p.relative_to(root)
            scan_text(f"{deb_path.name}::path:{rel}", str(rel), pat_private, problems)
            if p.is_symlink() or not p.is_file():
                continue
            scan_bytes(
                f"{deb_path.name}::{rel}",
                p.read_bytes(),
                pat_private,
                problems,
            )
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def scan_repo(pat_private, problems):
    count = 0
    for p in sorted(REPO.rglob("*")):
        if ".git" in p.parts:
            continue
        if p.is_symlink() or not p.is_file():
            continue
        resolved = p.resolve()
        if resolved == SELF or resolved == PRIVATE_FILE.resolve():
            continue
        rel = p.relative_to(REPO)
        if p.suffix == ".deb":
            scan_deb(p, pat_private, problems)
            count += 1
            continue
        if rel.as_posix() == "public/keyrings/kpiq-apt.gpg":
            data = p.read_bytes()
            if not data.strip():
                problems.append(f"{rel}: public keyring file is empty")
            else:
                if b"PRIVATE KEY" in data:
                    problems.append(f"{rel}: private key material detected")
                if data.startswith(b"-----BEGIN PGP"):
                    problems.append(
                        f"{rel}: ASCII-armored key; export binary OpenPGP "
                        "(gpg --export, no --armor)"
                    )
                elif data[0] not in (0x98, 0x99, 0xC6):
                    problems.append(
                        f"{rel}: not a binary OpenPGP public key packet"
                    )
            count += 1
            continue
        if p.suffix in SKIP_SUFFIXES:
            continue
        scan_bytes(str(rel), p.read_bytes(), pat_private, problems)
        count += 1
    return count


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--deb", help="audit one candidate .deb instead of the repo")
    parser.add_argument("--private-pattern", help="private identifier regex")
    args = parser.parse_args()

    pat_private = load_private_pattern(args.private_pattern)
    problems = []

    if args.deb:
        deb = Path(args.deb)
        if not deb.is_file():
            print(f"AUDIT ERROR: not a file: {deb}", file=sys.stderr)
            sys.exit(2)
        scan_deb(deb, pat_private, problems)
        print(f"Candidate: {deb}")
        print(f"Files audited: 1 package")
    else:
        count = scan_repo(pat_private, problems)
        print(f"Repository: {REPO}")
        print(f"Files audited: {count}")

    if problems:
        print("\nPROBLEMS:")
        for item in problems:
            print(" -", item)
        sys.exit(1)
    print("\nAUDIT PASS: zero sensitive/PII hits")


if __name__ == "__main__":
    main()
