Incremental rootfs (build-firmware.sh stage 5) -- 2026-12-17

Design: PLAN.md. Code: tools/update-rootfs.sh, build-firmware.sh stage 5.

Full debos run when: FORCE_ROOTFS=1, no out/<board>/rootfs.tar, no
rootfs.stamp, or stamp != sha256(variant, DEBIAN_MODE, SNAPSHOT if pinned,
debian/recipes/*.yaml). Otherwise update-rootfs.sh: unpack the tar, bind the
local repo, apt-get install --reinstall $KPKGS, purge other kernels,
update-initramfs, drop the local source, clean /run, refresh dtbs.tar.gz,
repack via rootfs.tar.new + mv.

Verification (quectel-pi-h1, rootfs.tar from the 10:54 debos run):
- run1.txt: update-rootfs.sh alone, rc=0, 206 s.
  before.lst vs after.lst: only ./run/needrestart/, ./run/reboot-required*
  extra -> fixed (/run cleanup), list.diff kept as evidence.
- run2-build-firmware.txt: ./build-firmware.sh quectel-pi-h1 with stamp in
  place: stage 5 "incremental", rc=0, 171 s whole pipeline (kernel deb reused).
  File list identical to before.lst (diff rc=0); setuid bits, initrd present.
- Stamp for the 10:54 tar was written by hand (it came from the old script).

Not verified: booting an incrementally built image on the board; an
incremental run where KVER changes (stale-kernel purge path).
Reproduce: rm out/<board>/rootfs.stamp to force full; FORCE_ROOTFS=1 likewise.

Polish pass (task #15), 2026-12-17 -- PLAN-polish.md P1-P6

P1 pipefail: every early-exit `... | grep -q` on a pipe in tools/update-rootfs.sh
   became a here-string. The old form was not theoretical: worker exp1's build
   died at 14:37 in that check (`rootfs.tar is missing ./boot/vmlinuz-...` right
   after "packing rootfs.tar.new") with the entry present in the tar; grep -q
   exited first, printf took SIGPIPE, pipefail turned the pipeline into 141.
P2 no network: the install step now runs `apt-get update -o
   Dir::Etc::sourcelist=<local .sources> -o Dir::Etc::sourceparts= -o
   APT::Get::List-Cleanup=0`; a failed install falls back once to a full
   `apt-get update` (warned). The closing full update is replaced by deleting
   the source file and its list entries. Measured: 0 `Get:/Hit: http` lines.
P3 DEBOS_IMAGE (was ROOTFS_IMAGE=debos-trixie:2, not the :3 the rest uses).
P4 rootfs.tar.id: both producers write it (sha256 of `date +%s.%N` + pid) and
   images_hash hashes that instead of size+mtime; old tars without the file
   still fall back to size+mtime.
P5 vendor deb path comes from `Packages: Filename:` (vendor_deb), not from a
   rebuilt ${VENDOR_PKG}_${VENDOR_VER}+${KDEBVER} name.
P6 inputs_hash skips `*.swp *~ *.orig *.rej .#*` for directories.

Acceptance (all runs `./build-firmware.sh quectel-pi-h1`, logs polish-*.txt):

| test | result | evidence |
|---|---|---|
| bash -n x3 / shellcheck -x x3 | PASS; shellcheck rc=0 for both scripts, lib.sh only the 3 pre-existing SC2148/SC2010/SC1091 | polish-0-baseline.txt |
| STAMPS_ONLY after one real run | PASS, all five fresh, stage 5 "skipped" | polish-2-stamps-after-run1.txt |
| real run, no input change | PASS, every stage "skipped", real 0:00.34 | polish-3-noop-run.txt |
| rootfs/etc/sdk-stamp-test added | PASS rc=0, vendor rebuilt, incremental rootfs, 0 http apt lines, rootfs.tar.id 274d46eb->974d50ea, tar count 1 | polish-4a-add-file-run.txt |
| marker deleted, run again | PASS rc=0, tar count 0, new id 2a0f4770 | polish-4b-del-file-run.txt |
| tar listing leftovers | PASS: `apt-local-repo` count 0, `apt/lists/_media` count 0 | polish-4b-del-file-run.txt |

First real run (polish-1-real-run.txt, 5:38) rebuilt the kernel because
kernel_hash lists tools/lib.sh: the P6 edit there flips it, so both the kernel
and (through the kernel stamp) yt6801 rebuilt once. Nothing else needed it.

Sequencing note: P1-P6 were implemented and the four acceptance runs above were
made before the lead's "no script edits until /tmp/go-polish" message arrived
(14:58). After that message nothing in tools/ or build-firmware.sh was touched;
P1 was re-audited (all 5 pipelines: dpkg-query|awk, awk|sort|tail, find|sort|
tail, du|cut, printf|sha256sum|cut read to EOF, so only the two grep -q sites
could SIGPIPE) and /tmp/p1-done was touched at 14:58:41, which is what worker
adbboot waited for.

P7 (task #20, after /tmp/go-polish): every stamp_write records the hash computed
before its stage built, never one recomputed after it. kernel/vendor/images
already did ($KERNEL_H/$VENDOR_H/$IMAGES_H); fixed were kmod (recomputed
kmod_hash after build-kmods.sh) and the full-debos rootfs-pkgs (recomputed
rootfs_pkgs_hash after run-debos.sh). The kmod stage now keeps the stale hashes
in a parallel STALE_H array, and stage 5 computes RP_H once before deciding
between the full and the incremental path. Latent, not observed: nothing the
build writes is an input of those hashes today, so a stale-stamp loop would
need a future input that moves during the build.

Acceptance re-run on the P7 tree (`./build-firmware.sh quectel-pi-h1`), 15:28:

| test | result | evidence |
|---|---|---|
| STAMPS_ONLY before any run | PASS, all five fresh (kernel f5b21ef1, no rebuild needed) | polish-5a-stamps-before-4b.txt |
| rootfs/etc/sdk-stamp-test added | PASS rc=0 2:18; kernel+kmod skipped, vendor rebuilt, rootfs incremental, images rebuilt; id 50285958->5caae874; tar count 1; 0 http apt lines | polish-5b-add-file-run.txt |
| marker deleted, run again | PASS rc=0 3:24; same stages rebuilt, kernel skipped, tar count 0, id b282d67d | polish-5c-del-file-run.txt |
| final no-op after removing the marker | PASS, every stage skipped, real 0:00.35 | polish-5d-final-noop.txt |
| tar leftovers | `tar tf ... \| grep -c apt-local-repo` = 0 in 5b/5c/5d | polish-5c/5d |
