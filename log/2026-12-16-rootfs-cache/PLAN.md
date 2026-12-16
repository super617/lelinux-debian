# Incremental rootfs build: feasibility study (2026-12-16)

Status: **research only, nothing implemented.** No tracked file was edited. This
document answers, in order: (1) can our debos split a rootfs tar into a cached
base + a short final stage, (2) which action goes where and what does not move
cleanly, (3) where the current build's time actually goes, (4) the risks, (5) the
expected saving.

All numbers below come from logs on this machine; nothing is estimated unless it
says so.

---

## 0. Evidence base (reproduce with these commands)

| Fact | Command / file |
|---|---|
| debos version in the build container | `docker run --rm debos-trixie:3 dpkg -l debos` → `1.1.5-1+deb13u1` |
| debos CLI surface | `docker run --rm debos-trixie:3 debos --help` (no action list; `--print-recipe`, `--dry-run`) |
| debos source, tag v1.1.5 | `git clone --depth 1 -b v1.1.5 https://github.com/go-debos/debos.git /tmp/debos-src` |
| running build (rolling, gnome) | `log/2026-12-16-board-refactor/build/3-firmware.log` |
| last complete rootfs build (pinned, gnome) | `log/2026-12-15-gis-first-boot/build-uxc.log` |
| a real rootfs tar to measure on | `out/rootfs.tar`, 5.0 GB, 2026-12-16 11:19 |

The host `~/.local/bin/debos` is a `.deb` archive, not a binary
(`!<arch>`), so all debos facts were taken from the `debos-trixie:3` image.

---

## 1. Feasibility: does debos 1.1.5 support `unpack` / `pack`?

**Yes, both, and a recipe may start with `unpack` instead of `mmdebstrap`.**

Action registry — `actions/recipe.go` of v1.1.5:

```
125	case "mmdebstrap":
126		y.Action = NewMmdebstrapAction()
132	case "pack":
133		y.Action = NewPackAction()
134	case "unpack":
135		y.Action = &UnpackAction{}
```

The same strings are in the shipped binary (`debos-trixie:3`):
`grep -a unpack /usr/bin/debos` → 25 hits including
`go-debos/debos.(*ArchiveTar).Unpack` and `.../actions/unpack_action.go`.

What `unpack` does (`actions/unpack_action.go`, `archiver.go`):

- `file:` is resolved with `path.Join(origin, file)`; `origin` defaults to the
  **artifact directory** (`context.Artifactdir`, i.e. what `run-debos.sh` passes
  as `ART`/`--artifactdir`). `RestrictedPath()` (`filesystem.go:101`) then
  requires the result to stay under that prefix, so an absolute path outside the
  artifact dir is rejected.
- it creates the destination if needed (`unpack()` in `archiver.go` does
  `os.MkdirAll(destination, 0755)`) — so it works as the **first** action;
- `.tar` is treated as an uncompressed tar (no `-z/-j/-J` added unless
  `compression:` says so);
- the extraction itself is a plain GNU tar:

```
tar -C <rootdir> -x --xattrs --xattrs-include=*.* [-z|-j|-J] -f <file>
```

What `pack` does (`actions/pack_action.go`):

```
tar cf[z|j|J] <artifactdir>/<file> --xattrs --xattrs-include=*.* -C <rootdir> .
```

- **worth knowing:** `NewPackAction()` defaults to `compression: gz`. Our
  `rootfs.yaml` sets `compression: none`, and a base pack must too — `pigz` is
  *not* installed in `debos-trixie:3` (`which pigz` empty), so a gzip base would
  be single-threaded on 3.9 GiB.
- supported compressions are exactly `none|gz|bzip2|xz` (no zstd).

Precedent in this tree: `debian/qcom-deb-images/debos-recipes/qualcomm-linux-debian-image.yaml:91`
is a recipe whose **first** action is `- action: unpack, file: rootfs.tar`
(rootfs produced by the preceding rootfs recipe in the same artifact dir). That
is exactly the pattern we want, just with the tar coming from a cache.

No bootstrap dependency exists: `run`/`apt` actions go through
`NewChrootCommandForContext()` → `systemd-nspawn` (which provides /proc, /sys,
/dev) and debos swaps the host's `/etc/resolv.conf` into the chroot for the
duration of every command (`commands.go:120-215`). That last detail matters:
our packed rootfs has **no** `/etc/resolv.conf` at all (verified: not in
`out/rootfs.tar`), so apt inside a `chroot: true` step only ever has DNS because
debos writes the host's resolv.conf temporarily — which is true for the base
stage and the final stage alike.

**Verdict:** the split is implementable with the debos we already ship, no
version bump, no new container.

---

## 2. Action map: base vs final

Rendered for our invocation (`suite=trixie`, `variant=gnome`,
`aptlocalrepo` set, rolling → no `snapshot`, `overlays=none`,
`localdebs=none`, `extract_dbg_vmlinux=false`, no `kernelpackage`). Order is the
order debos ran them, taken from the log ("==== description ====" lines).

| # | action in rootfs.yaml (+variant.yaml) | today | proposed | note |
|---|---|---|---|---|
| 1 | run *Warn kernelpackage deprecated* | skipped | – | only if `$kernelpackage` set |
| 2 | run *Warn legacy variant vars* | skipped | – | |
| 3 | run *Validate snapshot timestamp* | skipped (rolling) | base | |
| 4 | mmdebstrap *Bootstrap initial filesystem* | 107 s | **base** | the expensive half |
| 5 | run *Drop mmdebstrap APT configuration* | skipped (rolling) | base | |
| 6 | run *Setup bind mount of local APT repository* | 0 s | **final** | see A1 |
| 7 | run *Setup APT sources for local APT repository* (+ `local-kernel.pref`) | 0 s | **split** | see A2 |
| 8 | run *Install apt-snapshot-toggle* | skipped (rolling) | base | file lands in image |
| 9 | run *Store build metadata in /etc/buildinfo* | 0 s | base | see A3 |
| 10 | run *Create APT sources for debian trixie* | 1 s | base | |
| 11 | run *Add Debian trixie-backports APT configuration* | 0 s | base | |
| 12 | run *Create Qualcomm Linux APT sources* | 0 s | base | |
| 13 | run *Add Qualcomm Linux APT preferences* | 0 s | base | |
| 14 | run *Derive snapshot_*.sources from live APT sources* | skipped | base | pinned only |
| 15 | run *Remove old APT sources and upgrade packages* (`full-upgrade --update`) | 53 s | base | see A4 |
| 16 | apt *Install foundational packages* | 166 s | base | |
| 17 | run *Set hostname* | 0 s | base | |
| 18 | run *No pre-created account* (groups, sudoers) | 0 s | base | see A5 |
| 19 | apt *Install useful packages* | 357 s | base | |
| 20 | apt *Install qcom-linux-testkit dependencies* | 39 s | base | |
| 21 | apt *Install fastrpc-tests from QLI overlay* | 42 s | base | |
| 22 | apt *Install userspace-resource-manager from QLI overlay* | 45 s | base | |
| 23 | run *Add default user to the fastrpc group* | 1 s | base | |
| 24 | apt *priority "important"* | 70 s | base | |
| 25 | apt *priority "standard"* | 176 s | base | |
| 26 | apt *comfortable package set* | 174 s | base | |
| 27 | run *Add default user to docker group* | 0 s | base | |
| 28 | run *Set default locale* | 24 s | base | |
| 29 | run *Disable initramfs generation* (dpkg-divert + `true`) | 1 s | **base** | pair with #44, see A6 |
| 30 | apt *Install kernel dependencies* (apparmor, initramfs-tools, kmod, linux-base) | 54 s | base | no local repo needed |
| 31 | apt *Install kernel and firmware packages* (`firmware-atheros`, `firmware-qcom-soc`, `$kernelpackages`) | 75 s | **final** | the only action that needs the local repo, see A7 |
| 32 | apt *Install DTB loader generation* (stubble, systemd-boot-efi) | skipped (`overlays=none`) | base | |
| 33 | apt *Support boards chainloading* (`qbootctl`) | 45 s | base | |
| 34 | recipe *Install variant packages* | 0 s | base | |
| 35 | variant.yaml: apt *Install GNOME desktop* | 1032 s (pinned run) | base | |
| 36 | variant.yaml: apt *Install common desktop packages* | 341 s (pinned run) | base | |
| 37 | run *Configure gnome-initial-setup …* | 0 s | base | |
| 38 | overlay+run *local debs* | skipped (`localdebs=none`) | base | uses an overlay, not the local repo |
| 39 | run *Extract unstripped vmlinux* + *Move vmlinux* | skipped | **final** | needs the kernel package installed |
| 40 | run *Purge systemd-tpm* | 1 s | **final** | must run after all package installs |
| 41 | run *Generate the initramfs for all installed kernels* | 44 s | **final** | needs the kernel package |
| 42 | run *Remove bind mount of local APT repository* | 0 s | **final** | |
| 43 | run *APT update without local APT repository* | 33 s | **final** | |
| 44 | run *Restore APT sources to live mirrors* (`apt-snapshot-toggle disable`) | skipped | **final** | rewrites files created in base, see A8 |
| 45 | run *Create DTBs tarball* | 2 s | **final** | reads `/usr/lib/linux-image-*` |
| 46 | pack *Create root filesystem tarball* (`rootfs.tar`) | 8 s | **final** | |
| – | **new:** pack *cache base tar* | – | **base** tail | `file: base-<key>.tar`, `compression: none` |
| – | **new:** unpack *cache base tar* | – | **final** head | `file: {{ $basearchive }}` |

Counts: 24 base actions today (+2 in variant), 8 final actions, 2 new
(pack-base, unpack-base). Every action of today's recipe appears exactly once.

### Actions that do not move cleanly

- **A1 — local repo bind mount (6, 42).** It must be created *and* destroyed in
  the same stage: `pack` runs `tar -C <rootdir> .`, so a still-mounted
  `/media/apt-local-repo` would be walked into the tar and its ~40 MB of `.deb`s
  (including a stale kernel) would become real files inside the base image. Today
  the umount (#42) is 4 actions before the pack, so the order is already correct;
  in the split the mount lives entirely in the final recipe.
- **A2 — `local-kernel.pref` shares an action with the sources file (7).**
  The `Pin-Priority: -1` file is what stops QLI from supplying a kernel. In the
  split the sources file belongs in final, but the pref should be written in
  **base** as its own `run` action, so no base `apt` step can ever consider a
  QLI `linux-image-*` candidate (with the local repo absent, base installs
  nothing that depends on a kernel — this is belt-and-braces, but it is one
  heredoc and it removes a whole class of "why is there a QLI kernel in my base"
  questions).
- **A3 — `/etc/buildinfo` is written in base (9), so it is frozen into the
  cache.** `BUILD_ID`/`VARIANT_ID`/`SNAPSHOT` are baked at base-build time. The
  cache key must therefore include `BUILD_ID` as well as suite/variant/mode/snapshot,
  or two builds distinguished only by `BUILD_ID` would ship identical metadata.
- **A4 — `full-upgrade --update` runs in base without the local repo (15).**
  Semantically safe (nothing in a fresh bootstrap depends on a repo package), and
  with A2 applied the kernel pin is still in force. What *does* change: the base
  is only as fresh as the day it was built, so a cache hit does not pick up new
  trixie packages. That is the rolling-staleness trade-off in §4.1.
- **A5 — users/groups are created in base (18, 23, 27).** `groupadd sudo/kvm`,
  the sudoers fragments, and the two `usermod` guards all run in base and are
  carried by the tar. Nothing in the final stage creates a user; if a future
  vendor/kmod deb grows a `postinst` that does, it still runs at install time in
  final, which is where it belongs. No blocker, but note that a cached base
  freezes the *set of system users* that exist before the kernel/vendor debs are
  installed.
- **A6 — the initramfs disable/enable pair straddles the split (29, 41).** The
  divert (`dpkg-divert /usr/sbin/update-initramfs` + `ln -s /usr/bin/true`) is
  set in base and is a filesystem state, so it survives pack/unpack. The final
  stage removes the divert and runs `update-initramfs -c -k all`. This is
  actually *better* than today: a cached base carries no initramfs at all, so a
  new kernel deb always produces a matching one in final. The one requirement is
  that nothing between pack-base and unpack-final runs a package install outside
  debos (it would find the diverted `true` and silently skip regeneration).
- **A7 — the kernel/firmware apt action (31) is the whole reason for the split,
  and it mixes two unrelated things.** `firmware-atheros` + `firmware-qcom-soc`
  are plain Debian/QLI packages (580 MiB in the image, measured: `usr/lib/firmware`
  = 580 MiB of the 4.72 GiB of regular files) and need no local repo;
  `$kernelpackages` (kernel + headers + board kmod + vendor deb) needs the local
  repo. Keeping the action whole puts ~75 s of firmware download into every
  incremental build. Splitting it into "firmware packages" (base) and "kernel
  packages" (final) is possible but changes install order relative to the
  desktop, so the plan keeps it whole for a behaviour-identical first cut and
  lists the split as an optional follow-up (§5).
- **A8 — `apt-snapshot-toggle disable` (44) is a state change on files that base
  created.** It must run after unpack, in final. It is idempotent, so re-running
  it on a cache hit is harmless. Note what it means for the *image*: a pinned
  build ships with the live mirrors enabled and the `snapshot_*` files present
  but `Enabled: no`, so on the board `apt upgrade` follows live trixie until
  someone runs `apt-snapshot-toggle enable`. That is upstream's behaviour, not
  something the split introduces — but it does mean the base tar's pinned source
  state and the image's final source state differ, and both must be keyed.
- **Nothing else cannot move.** `overlay`, `image-partition`, `filesystem-deploy`,
  `ostree-*` are not used by this recipe.

### Ordering changes the split introduces (complete list)

1. local-repo bind + sources move from position 6/7 to the head of the final
   stage (after all desktop installs). Nothing in base references those packages.
2. `Install kernel and firmware packages` (31) moves from before `qbootctl` (33)
   to after the desktop. No base action depends on the kernel being installed;
   `qbootctl`, the GIS configuration and the desktop postinsts are kernel-blind.
   The kernel postinst still runs with `update-initramfs` diverted, exactly as
   today, and the single regeneration in final covers it.
3. `Purge systemd-tpm` (40) moves after the kernel install (it used to be after
   the desktop too — no change in effect).

Everything else keeps its relative order; the base stage is today's list minus
{6, 7, 31, 39, 40, 41, 42, 43, 44, 45, 46} plus the cache pack.

---

## 3. Where the time goes (measured)

### 3.1 Running build today (rolling, gnome, `3-firmware.log`, still in progress)

debos writes `YYYY/MM/DD HH:MM:SS ==== <description> ====` (filesystem time =
UTC), so per-action duration is the delta between consecutive markers.

| action | duration |
|---|---|
| Bootstrap initial filesystem (mmdebstrap) | 107 s |
| Create/validate APT sources + `full-upgrade --update` | 53 s |
| Install foundational packages | 166 s |
| Install useful packages | 357 s |
| Install qcom-linux-testkit dependencies | 39 s |
| Install fastrpc-tests (QLI) | 42 s |
| Install userspace-resource-manager (QLI) | 45 s |
| priority "important" | 70 s |
| priority "standard" | 176 s |
| comfortable package set | 174 s |
| Set default locale | 24 s |
| Install kernel dependencies | 54 s |
| **Install kernel and firmware packages (incl. local-repo debs)** | **75 s** |
| qbootctl | 45 s |
| Install GNOME desktop | *running* (started 08:07:34) |
| **sum up to the variant** | **1430 s = 23.8 min** |

### 3.2 Last complete build (`build-uxc.log`, pinned, gnome) — the split's tail

| action | duration |
|---|---|
| Bootstrap initial filesystem | 118 s |
| full-upgrade --update | 42 s |
| foundational | 181 s |
| useful | 335 s |
| testkit / fastrpc-tests / userspace-resource-manager | 38 + 39 + 43 s |
| important / standard / comfortable | 70 + 183 + 379 s |
| Set default locale | 24 s |
| **Install kernel dependencies** | 51 s |
| **Install kernel and firmware packages** | 153 s |
| **Install vendor drivers and chip firmware** (old recipe, separate action) | 41 s |
| qbootctl | 43 s |
| **Install GNOME desktop** | **1032 s** |
| **Install common desktop packages** | **341 s** |
| GIS configuration | 0 s |
| Purge systemd-tpm | 1 s |
| **Generate the initramfs** | **44 s** |
| Remove bind mount | 0 s |
| **APT update without local repo** | **33 s** |
| Create DTBs tarball | 2 s |
| **Pack rootfs.tar (`compression: none`)** | **8 s** |
| **total, recipe start → "Recipe done"** | **3205 s = 53.4 min** |

### 3.3 Unpack cost, measured on the real tar

`out/rootfs.tar` = 5.0 GB, 120 017 members (98 539 files, 13 199 symlinks,
8 259 dirs, 12 hardlinks, 8 device nodes), 4.72 GiB of regular-file payload.

```
$ time tar -C /tmp/rootfs-probe -x --xattrs --xattrs-include='*.*' -f out/rootfs.tar
real 7.849s    (as uid 1000, NVMe, warm page cache)
```

as a normal user it fails to `mknod` the 8 `/dev` entries and to set
`security.capability`, which is exactly why debos runs as root inside the
privileged container. Root extraction of the same tar: same order of magnitude
(≈ 8-15 s), measured as 7.8 s.

`tar -t` alone: 2.4 s. Write throughput on this disk: 2 GiB in 0.91 s.

Payload split (regular-file bytes inside the tar): `/usr/lib/firmware` 580 MiB,
`/usr/lib/modules` 109 MiB, `/boot` 59 MiB, `/usr/lib/linux-image-*` 51 MiB,
`/usr/src` (headers) 54 MiB, `/var/cache/apt` 93 MiB. So the part that only
exists because of the local repo (kernel + headers + modules + dtbs + firmware)
is ≈ 850 MiB, and the cached base would be ≈ 3.9 GiB.

---

## 4. Risks

### 4.1 Rolling staleness (the real cost of caching)

In `rolling` mode every package in the base is frozen at base-build time. A
cache hit therefore produces an image whose `libc`/`systemd`/GNOME are as old as
the cache, while the final stage pulls a *current* kernel deb and current
`firmware-*`. dpkg will not fail on that (nothing in the final stage depends on a
newer base package), but two builds a week apart can differ far more than the
kernel. Mitigations, in order:

1. include the UTC date in the key in rolling mode (`date -u +%F`), so the cache
   self-expires daily and a "morning build" is never older than that;
2. `REBUILD_BASE=1` to force;
3. note that `pinned` mode has no such problem — SNAPSHOT is in the key and the
   snapshot is immutable, so a pinned base can be cached indefinitely (this is
   the mode where caching is strictly free).

Cost of (1): one full base rebuild per day (≈ 50 min), then every iteration
inside that day is ≈ 3 min.

### 4.2 Ownership / xattrs / ACLs through pack → unpack

This is the risk with actual teeth, and the good news is that it is closed by
reading the code:

- `pack` runs `tar cf --xattrs --xattrs-include=*.*` as **root** inside the
  privileged container → uid/gid, mode, hardlinks and xattrs all land in the tar;
- `unpack` runs `tar -x --xattrs --xattrs-include=*.*` as **root** in the same
  container → restored as-is.

What is actually in `out/rootfs.tar` today (verified with a PAX-header scan):

| item | count | meaning |
|---|---|---|
| `SCHILY.xattr.security.capability` | 1 | `gst-ptp-helper` keeps its capability |
| `SCHILY.xattr.system.posix_acl_default` / `_access` | 2 | `/var/log/journal` ACLs |
| members with non-root gid | 202 | e.g. `/etc/chatscripts` gid 30 (dip) |
| hardlinks | 12 | |
| device nodes | 8 | `/dev/zero`, `/dev/tty`, … need root to unpack |

So the round-trip is lossless **as long as both halves run as root in the
container**, which is how `run-debos.sh` already works (no `--fakeroot`, no
`USE_NATIVE` non-root path). Two things to check once, after implementation:

```bash
# after the final stage, on the fresh rootfs-x extraction
getfacl -p out/rootfs-x/var/log/journal            # expect the default ACL
getfattr -d -m - out/rootfs-x/usr/lib/aarch64-linux-gnu/gstreamer1.0/gstreamer-1.0/gst-ptp-helper
stat -c '%u:%g %a %n' out/rootfs-x/etc/chatscripts  # expect 0:30
```

Not a risk, but worth writing down: `pack` does **not** pass `--acls`, so the
ACLs only survive because GNU tar encodes them as `SCHILY.xattr.system.posix_acl_*`
when `--xattrs` is given — creating the tar with plain `tar cf` (no `--xattrs`)
would silently drop both the ACLs and the capability. Both actions are debos
built-ins, so this is automatic, but a hand-rolled `tar` in a `run` action would
break it.

### 4.3 Identity: `/etc/machine-id` is frozen into the cache

Verified in `out/rootfs.tar`: `/etc/machine-id` and `/var/lib/dbus/machine-id`
both contain a **filled-in** 32-hex id (`a92d677d…`) produced by the
dbus/systemd postinst during the build. Today each build gets a fresh one; with a
cached base every image built from that base shares it (DHCP DUID, systemd
journal naming, DHCP client identifier in NetworkManager). Not a boot blocker,
but real for a fleet. Cheap fix to apply in the final stage after unpack:
`rm -f /etc/machine-id /var/lib/dbus/machine-id` (systemd generates one on first
boot), or `systemd-machine-id-setup --root`. Must be in final, never in base —
in base it would be regenerated per base build only, which is the problem.

### 4.4 Disk

3.9 GiB per base tar (uncompressed is the only sane choice, see 4.5), retain 2
per board → ~8 GiB. `df` on this host: 3.3 T used, **242 G free**; `out/` is
already 30 GB. Fine. Retention must be enforced, otherwise a daily rolling key
leaves a new 3.9 GiB tar every day (a month = 117 GiB).

### 4.5 Compression and time

`pack` defaults to `gz`; `pigz` is absent from the image, so gzip runs
single-threaded — on 3.9 GiB that is minutes, not seconds, against a measured
8 s for `compression: none`. Use `none` for the base tar; the disk budget (§4.4)
absorbs it. This is also why the base tar must not be `xz`: it would dominate the
stage time it is supposed to remove.

### 4.6 Concurrency / partial cache

Two builds of the same board sharing `out/<board>/cache/` can race. debos writes
the tar directly to its final path, so an interrupted base build leaves a
truncated `base-<key>.tar` that a later run would happily unpack. Mitigation:
pack to `base-<key>.partial.tar`, rename only after debos exits 0, and delete the
partial on failure (`trap` in step 5). Alternatively a `flock` on the cache dir
— cheap, and it also protects the "keep 2" pruning from deleting a tar another
build is currently unpacking.

### 4.7 Cache poisoning by a stale local repo

The base does **not** contain kernel/kmod/vendor debs (they arrive in final), so
a kernel bump does not invalidate the base — by design, and this is the main
reason the split works at all. The flip side: the key must **not** include
`KVER`/`KDEBVER`, or every kernel rebuild would throw the cache away. The base
key must include exactly the inputs the base reads: base recipe bytes,
`variant.yaml` bytes, the overlay list (names + content hashes), suite, variant,
`DEBIAN_MODE`, `SNAPSHOT`, `BUILD_ID`, the debos image tag, and (rolling only)
the UTC date.

---

## 5. Expected saving

Cache-hit path = unpack base + bind/sources + kernel install + initramfs +
cleanup + pack. Numbers from §3.2 (complete pinned run) and §3.1 (running build,
which is the closer match for the kernel install):

| step | old run | current run | incremental |
|---|---|---|---|
| bootstrap → desktop, GIS config (base, everything except the local-repo paths) | 3117 s | *in progress* (1430 s to the variant + GNOME + common desktop) | **0 s** (cached) |
| unpack base tar (3.9 GiB, ~120 k files) | – | – | ~8-15 s |
| bind + sources (+ pref if moved) | 0 s | 0 s | <1 s |
| Install kernel + firmware + kmod + vendor debs | 153 s (+41 s vendor action) | 75 s | 75 s |
| Purge systemd-tpm | 1 s | – | 1 s |
| Generate initramfs | 44 s | – | 44 s |
| APT update without local repo | 33 s | – | 33 s |
| DTBs tarball | 2 s | – | 2 s |
| Pack rootfs.tar | 8 s | – | 8 s |
| **stage 5 total** | **3205 s (53.4 min)** | – | **≈ 171 s (2.9 min)** |

**Saving: ≈ 3030 s ≈ 50.5 min per build, −95 % on the rootfs stage.**

Using the old run's kernel-install timing instead of today's (153 s + 41 s
vendor) the incremental path is ≈ 250 s (4.2 min), still −92 %.

Cache-miss cost: base build = today's stage 5 minus the final tail plus one
`pack` (8 s) → ≈ 53.6 min, i.e. **+0.4 %** on a cold build. That asymmetry is
the whole argument: pay 8 s on every cold build to remove 50 min on every warm
one.

Optional follow-up (not required for the first cut): splitting action 31 into
"firmware packages" (base, 580 MiB) + "kernel packages" (final, ~270 MiB) would
take the warm path down by another ~40-70 s, at the cost of moving the firmware
install ahead of the desktop — a behaviour change worth its own A/B before
adopting.

What this does **not** save: stages 1-3 (kernel deb is skipped when the deb
exists, kmods ~2 min, vendor deb), stage 4 (`repo_index`), and stage 6
(UKI + flash images, not measured in this session). So the end-to-end gain on a
warm tree is "40-60 min of rootfs" → "~3 min of rootfs"; the flash side is
unaffected.

---

## 6. Implementation sketch (no file was modified)

Recorded so the work can be picked up verbatim after this research pass.

1. **`debian/recipes/rootfs-base.yaml`** (new): today's `rootfs.yaml` with
   actions #6, #7 (sources only; the `local-kernel.pref` heredoc moves to a new
   `run` action *before* #15), #31, #39, #40, #41, #42, #43, #44, #45, #46
   removed, and a final
   `- action: pack, file: base-{{ $basekey }}.tar, compression: none`.
   `build-firmware.sh` already re-stages `debian/recipes/*.yaml` into
   `debian/qcom-deb-images/debos-recipes/`, so a new file is picked up with no
   script change.
2. **`debian/recipes/rootfs.yaml`** (rewritten): `- action: unpack, file: {{
   $basearchive }}` as the first action, then #6, #7 (sources), #31, #39, #40,
   #41, #42, #43, #44, #45, #46 in today's order.
3. **`build-firmware.sh` step 5**: compute the key, look up
   `$OUT/cache/base-<key>.tar`, run the base recipe with `ART="$OUT/cache"` on a
   miss (or `REBUILD_BASE=1`), prune to the 2 newest, then always run the final
   recipe with `-t basearchive:cache/base-<key>.tar` and `ART="$OUT"`. Print
   `base: cache hit <key>` / `base: building <key>`. Key/retention logic in
   `tools/rootfs-cache.sh` to keep `build-firmware.sh` board-agnostic.
4. **Cache key** = `sha256` of: base recipe bytes, `variant.yaml` bytes, overlay
   names + their `sha256sum`, `SUITE`, `VARIANT`, `DEBIAN_MODE`, `SNAPSHOT`,
   `BUILD_ID`, `DEBOS_IMAGE`, and (rolling only) `date -u +%F`. Not `KVER`.
5. **Validation without building**: `bash -n` on every touched script, then
   `docker run --rm -v "$PWD:/recipes" -w /recipes debos-trixie:3 debos
   --disable-fakemachine --print-recipe --artifactdir /tmp/art -t … <recipe>`
   for both recipes (renders templates, touches nothing), and finally one
   `REBUILD_BASE=1` cold run followed by one warm run, diffing
   `tar -tvf out/<board>/rootfs.tar` against a pre-change tar.
