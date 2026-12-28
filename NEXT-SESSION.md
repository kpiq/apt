# NEXT-SESSION

Pending tasks for the `kpiq/apt` repository:

- [ ] Owner: create the dedicated GPG signing key and export the public key to
  `public/keyrings/kpiq-apt.gpg` (commands in `apt-setup-runbook.md`
  §Signing key).
- [ ] Owner: confirm GitHub Pages is configured with source "GitHub Actions".
- [ ] Publish the first sanitized package (`jjgenperms`) via
  `tools/add-package.sh` after the sanitization gate passes; owner signs with
  `tools/build-repo.sh`; commit and push.
- [ ] Publish the sanitized `ubfr` package after it is rebuilt with the
  `jjgenperms` dependency; verify dependency resolution from this repository.
- [ ] End-to-end client verification on a clean Ubuntu host (keyring +
  `signed-by=`, `apt update`, `apt install`).
- [ ] Record the repo URL, signing-key fingerprint, and client source lines in
  the owning infrastructure records.
