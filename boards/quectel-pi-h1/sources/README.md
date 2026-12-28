# Board source packages

Each `boards/<board>/sources/<name>/build.sh` builds one or more `.deb` files
for that board. `tools/build-source-debs.sh <board>` runs every script, passing
an output directory as `$1`, and publishes each produced `.deb` into
`out/<board>/local-repo/` with `repo_put`; the rootfs recipe then installs it
through `aptlocalrepo`.

Contract for `build.sh`:

- executable, standalone (may use `$SDK`, `$BOARD`, `$BOARD_DIR`, `$OUT`,
  `$REPO` when invoked from the SDK, but must also work when called directly);
- writes its `.deb`(s) into `$1` (or `$REPO` / `out/<board>/local-repo`);
- uses `dpkg-deb --root-owner-group` so package files are `root:root`;
- `KDEBVER`/`PKG_VERSION` may override its package version; the generic runner
  unsets the SDK kernel `KDEBVER` so a source package gets its own default
  version unless `PKG_VERSION` is explicitly exported.

Current packages:

- `atcid` -> `quectel-pi-h1-atci`: trimmed AT daemon, factory flag services,
  USB ACM adbd gadget wrapper and pwmfan fan control.
