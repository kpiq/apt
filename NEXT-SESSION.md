# NEXT-SESSION

Pending tasks for the `kpiq/apt` repository:

- [ ] Publish the first sanitized package (`jjgenperms`) via
  `tools/add-package.sh` after the sanitization gate passes; owner signs with
  `tools/build-repo.sh`; commit and push.
- [ ] Publish the sanitized `ubfr` package after it is rebuilt with the
  `jjgenperms` dependency; verify dependency resolution from this repository.
- [ ] End-to-end client verification with a real package install on a clean
  Ubuntu host (keyring + `signed-by=`, `apt update`, `apt install`).
