# Polish pass for the incremental build (contract for the sub-agent)

Scope: build-firmware.sh, tools/update-rootfs.sh, tools/lib.sh,
skills/build/SKILL.md, log/2026-12-17-incremental-rootfs/README.txt.
Rules: AGENTS.md iron rules, edit tool only, English, comments <= 2 lines,
no board names in shared code. Reuse helpers that already exist in lib.sh
(sdk_init, repo_index, repo_packages, inputs_hash, stamp_*, DEBOS_IMAGE).

## P1 pipefail regression (must)
update-rootfs.sh has `set -eo pipefail`; `printf "$listing" | grep -q` can
SIGPIPE printf and turn a hit into a miss. Use `grep -qxF ... <<<"$listing"`
(or `grep -c`) for every early-exit grep on a pipe. Audit every pipeline.

## P2 no network for the local repo (must)
The incremental path runs `apt-get update` on all sources twice (before and
after). Install step: update only the local source
(`-o Dir::Etc::sourcelist=<local .sources path> -o Dir::Etc::sourceparts=-
-o APT::Get::List-Cleanup=0`); if the pinned install then fails on a missing
dependency, fall back once to a full `apt-get update` and retry, saying so.
Final step: do not run a full network update; restore the lists so that the
removed local source leaves no stale list files (delete its
/var/lib/apt/lists/*apt-local-repo* / file:… entries).

## P3 one container variable (D4)
Use `DEBOS_IMAGE` from lib.sh (sdk_init) instead of a private ROOTFS_IMAGE;
keep ROOTFS_IMAGE as an override alias only if trivial.

## P4 rootfs identity for the images stamp (D5)
Both producers of rootfs.tar (debos path in build-firmware.sh and
update-rootfs.sh) write `$OUT/rootfs.tar.id` (e.g. sha256 of
`date +%s.%N` + pid, or a uuid) right after the tar is final. images_hash
uses that file's content instead of size+mtime; if the file is absent fall
back to the old size+mtime.

## P5 vendor deb path (D8)
Find the vendor deb from the repo index (repo_packages / Packages
`Filename:` for Package: $VENDOR_PKG) instead of rebuilding the name.

## P6 inputs_hash ignores editor junk (D7)
When hashing a directory skip `*.swp *~ *.orig *.rej .#*`.

## Not in scope
Behaviour of stamps otherwise, the debos recipe, kernel/kmod scripts.

## Acceptance (sub-agent runs, lead re-runs)
1. bash -n + shellcheck on the three scripts: no new findings.
2. STAMPS_ONLY=1: all fresh on a clean tree (after one real run).
3. Real run with no input change: all skipped.
4. Real run after adding boards/<b>/rootfs/etc/sdk-stamp-test: vendor rebuilt,
   rootfs incremental WITHOUT any deb.debian.org line in the apt output,
   images rebuilt (rootfs.tar.id changed), file present in rootfs.tar;
   delete the file, run again, file gone. Logs: polish-*.txt.
5. tar listing: no apt-local-repo source/list leftovers.
