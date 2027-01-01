---
name: surgical-edits
description: >-
  The rule for how source files in this SDK are modified: every change goes
  through the `edit` tool with an exact, unique old-text match, and bulk
  rewriting with python, sed -i, perl -pi or any stream script is forbidden.
  Also fixes the two project-wide authoring rules: all code, scripts and skill
  documents are written in English (only conversation with the user follows
  the user's language), and any comment added is at most two lines. Covers the
  two real incidents that produced silently broken images (a deleted
  neighbouring statement, and a `mkdir ... cat > ...` pair collapsed onto one
  line that truncated a config file to zero bytes), the correct
  read/modify/review loop, and the config-block rules for YAML heredocs. Read
  this before editing any recipe, script, driver source or DTS, and whenever a
  change "only needs a quick sed".
---

# surgical-edits: modify files with `edit`, never with a rewrite script

Read [modularity](../modularity/SKILL.md) before deciding where a new file
goes; this skill only governs how an existing file is edited.

This SDK builds 8 GiB images, flashes them, and runs them on hardware. A defect
that compiles cleanly still costs a build plus a flash plus a boot to find. So
the edit method itself is part of the engineering discipline, not a style
preference.

---

## 0. Language and comment rules

Two authoring rules apply to **everything tracked**: source files, scripts,
recipes, DTS, skill documents and commit messages.

**0.1 English only.** Code, comments, scripts, recipes, skills, commit messages
and log files are written in English. The one exception is conversation with the
user: reply in whatever language the user writes in. A Chinese comment inside a
driver or a Chinese `say` string in a build script is a defect, not a
convenience — it is invisible to the next reader and it is what makes a module
look locally patched.

**0.2 Comments: two lines maximum.** A newly added comment explains *why* the
change exists and how to revert it, in at most two lines. Anything longer — the
investigation, the measurements, the dead ends — belongs in
`log/<date>-<topic>/README.txt`, not inline. Two lines force you to decide what
actually matters; a paragraph in the code is a paragraph nobody rereads.

Existing long comments are not a licence to write more of them.

---

## 1. The rule

**Every modification to an existing file is made with the `edit` tool**, using
an `oldText` that is short, unique, and copied from the real file.

- One `oldText` per place you actually want to change.
- Keep `oldText` minimal but unique; if it matches twice, lengthen it until it
  identifies exactly one site.
- Several changes to the same file go into one `edit` call as several edits.
- After the edit, `git diff` and read it line by line (§4).

Creating a brand-new file is the one case that uses `write`, and only when the
file does not exist yet. Rewriting an existing file with `write` is a full
replacement and counts as a bulk edit — do not do it.

## 2. What is forbidden

Never modify source content with any of these, even for a "one-line fix":

```
python - <<EOF  ...  path.write_text(src.replace(a, b)) ...
python -c "import pathlib; ... replace(a, b) ..."
sed -i 's/a/b/' file
perl -pi -e 's/a/b/' file
awk -i inplace ...
ruby -e '... sub(a, b) ...'
git apply / patch <<EOF       (for hand-authored hunks you did not review)
```

Reading with these tools is fine; writing is not:

```
grep -n PATTERN file          # locate
sed -n '120,160p' file        # inspect a range
md5sum a b                    # compare
cat file                      # read
```

The distinction is simple: **any tool that writes source content in bulk is
banned; the `edit` tool is the only writer.**

## 3. Why — two incidents, both shipped broken

### 3.1 A bulk delete removed the statement next to the target

A `python ... replace(...)` pass was used to delete `[hsdbg]` debug prints from
a vendor audio driver. The pass deleted the print **and** the line right after
it:

```c
/* intended target */
pr_info("[hsdbg] ...\n");
/* removed by accident, same replace window */
plug_type = wcd_mbhc_get_plug_from_adc(...);
```

It compiled. No compiler warning, no test failure. The driver's plug-detect
behaviour changed silently, and it was only found later by reading the diff
against the intent. A bulk replace cannot see statement boundaries; `edit` with
a unique `oldText` can.

### 3.2 Two commands collapsed onto one line truncated a config file

A rootfs recipe step was written as:

```
mkdir -p /var/lib/AccountsService/users      cat > /var/lib/AccountsService/users/gnome-initial-setup <<'EOF'
```

Shell parses that as `mkdir -p /var/lib/AccountsService/users cat` with a
redirect to the target file, so the file is created **0 bytes** and the heredoc
body is fed to `mkdir` and discarded. The GNOME first-boot wizard then had no
`Session=` entry to autologin into, and the display fell back to the greeter.

Nothing failed at build time. `debos` reported success, the file existed, the
image booted. It was only caught by flashing the image and watching `gdm.service`
fail in a restart loop. Fixing it cost a full rebuild and a reflash.

The lesson generalises: a change that "looks right" in the YAML is not verified
until the diff is read and the shell block is parsed in your head as shell.

## 4. The loop

```
1. read the exact region          sed -n '735,760p' file
2. edit with unique oldText       edit { oldText, newText }
3. git diff                       read every changed line
4. check statement boundaries     see §5
5. build, flash, verify           a compile is not a verification
```

Step 3 is not optional. Two things to look for on every changed line:

- **Did anything adjacent disappear?** Deletions must match intent exactly.
- **Is any line doing two jobs?** Two shell commands, two statements, a command
  plus a redirect on one line — that is the §3.2 defect class.

## 5. Config blocks are code

In the recipe YAML, a `command: |` block is a shell script. Treat it exactly
like C:

- one statement per line; never let `mkdir`, `cat`, `install`, `chmod` share a
  line;
- heredocs must start (`<<'EOF'`) and end (`EOF`) on their own lines, with the
  terminator at column 0 of the block's indentation;
- after editing, confirm the block's indentation is unchanged relative to its
  siblings (`sed -n 'N,Mp' file | cat -A` shows both tabs and trailing space);
- if the recipe is staged from another path (this SDK copies
  `debian/recipes/*.yaml` into `debian/qcom-deb-images/debos-recipes/`),
  edit the source file. The staged copy is a build artefact; do not treat it as
  authoritative.

## 6. Applies to everything tracked

The same rule covers recipes, `build-firmware.sh`, `tools/*.sh`, kernel driver
sources, DTS files and skill documents. There is no "small enough to sed"
exception; the smallest change is exactly the one a bulk script ruins quietly.

---

## 7. Adding rather than translating

When a file is being brought in line with §0 (English), do not "translate" it
with a script and do not leave the old comment next to a new one. Rewrite the
file with `write` only if you are already replacing it wholesale for a structural
reason; otherwise `edit` each comment site, keeping the original meaning.

When a change needs more than two lines to explain (§0.2), the extra text goes
into `log/<date>-<topic>/README.txt` and the inline comment gets a one-line
pointer at most — never a copy of the log.

---

## Verification checklist

Before calling an edit done:

- [ ] changed with `edit`, `oldText` copied from the file, unique match
- [ ] `git diff` read line by line
- [ ] no neighbouring statement deleted
- [ ] no line performing two actions (especially in YAML shell blocks)
- [ ] indentation and heredoc terminators checked in config blocks
- [ ] if the file is staged into `debos-recipes/`, the source was the thing edited
- [ ] change verified on hardware when it affects boot/runtime behaviour
- [ ] everything written is English (§0.1), including comments and commit text
- [ ] every added comment is at most two lines (§0.2)
