---
name: skill-authoring
description: >-
  Rules for adding or editing a skill in this SDK: the required location under
  skills/<name>/SKILL.md, the .agents/skills discovery link, mandatory English,
  and the Agent Skills frontmatter fields an agent needs in order to route to the
  skill. Also covers what the body should contain, based on guides here that were
  written from measured hardware results. Read this before creating a new skill,
  renaming one, translating an existing one, or asking "where do skills live" and
  "why is my skill not being picked up".
---

# skill-authoring: how skills are written and placed in this SDK

A skill is an operational guide that a coding agent loads on demand. This
document is the contract for adding one here. It applies to you whether you are
a human or an agent adding a guide for the next person.

---

## 1. Location — there is exactly one correct place

```
skills/<name>/SKILL.md          <- the real file, tracked by git
.agents/skills -> ../skills     <- symlink; this is what agents scan
```

Rules:

- One directory per skill: `skills/<name>/SKILL.md`. Never a bare
  `skills/<name>.md` — see §6 for why that silently does nothing.
- `<name>` must equal the frontmatter `name`.
- Supporting files (templates, checklists, small snippets) may live beside
  `SKILL.md` in the same directory. Anything large, binary, or regenerable does
  not belong in the repo at all — reference the script that produces it.
- `.agents/skills` is a **symlink** to `skills/`, committed once. Do not create a
  second copy of the tree; do not commit files under `.agents/` directly.

Verify placement after adding:

```bash
find -L .agents/skills -name SKILL.md | sort          # must list your new skill
awk '/^name:/{print $2; exit}' skills/<name>/SKILL.md # must print <name>
```

If the first command does not list it, an agent will never find it.

---

## 2. Language — English

**All skill content is written in English**, including headings, checklists and
code comments inside examples. This is not negotiable for this repo.

Rationale: skills are loaded into an agent's context at runtime and shared
across contributors and tools. Mixed-language guides cost tokens and degrade
retrieval for everyone who does not share the author's first language.

What may stay in another language:
- quoted device output (log lines, error messages) — always verbatim
- vendor strings, register names, partition labels
- a proper noun that has no English form

Do not translate a guide that already exists in another language by creating a
second file. Replace it in place, and keep one file per skill.

---

## 3. Frontmatter — the routing contract

Every `SKILL.md` starts with YAML frontmatter:

```yaml
---
name: <kebab-case, equals the directory name>
description: >-
  <what it covers AND when to use it: concrete symptoms, quoted phrases a user
  would actually type, and the neighbouring task that should route elsewhere>
---
```

The agent sees **only `name` and `description`** at startup. The body is read
only after the skill matches. So:

- `description` decides whether the skill is ever loaded. Write it as a routing
  rule, not as a summary. Include the phrases someone would search for
  ("flashing fails", "module will not load", "which kernel does this use").
- Say what to use *instead* when a request looks similar but belongs to another
  skill (e.g. "not for building — see build").
- Keep it under roughly 10 lines; it is paid for on every session.
- Give exact, distinctive identifiers where they help matching: part numbers,
  file names, command names, error strings.

Optional fields, use only when they add something:

| Field | When |
|---|---|
| `license` | if the content is not covered by the repo licence |
| `compatibility` | hard environment requirements (host OS, distro version) |
| `metadata` | free-form key/value, e.g. `owner`, `verified-on` |
| `allowed-tools` | parsed but ignored by Pi; do not rely on it |
| `disable-model-invocation` | only when the skill must never auto-load |

Do not add invented fields: they are ignored, and they imply a guarantee that
does not exist.

---

## 4. Body — what actually helps

These guides exist because documentation alone was wrong or incomplete. Write
accordingly. The structure that has worked here:

1. **One-paragraph scope** — what this covers and what it deliberately does not.
2. **Deciding facts first** — the few checks that change the whole approach.
   For a driver: is it already in mainline? does the board really have this
   chip? can vermagic ever match? Put these before any procedure, because
   getting them wrong wastes the most time.
3. **Procedure** — numbered, copy-pasteable commands with the expected output.
4. **Pitfalls** — ordered by cost, each with the *symptom as observed* and the
   cause. This section is the reason the file exists; it is the part a generic
   tutorial will not have.
5. **Acceptance criteria** — a table of command → expected value. "It works" is
   not a criterion.
6. **What is not verified** — explicitly. An honest gap is more useful than a
   confident guess.

Writing discipline:

- **Only claim what was measured.** Mark unverified steps as unverified, in the
  same sentence.
- **Use thresholds and exact strings**, not impressions: `PE=0xaa64`,
  `vermagic: 7.2.0-qcom-next-20260826`, `User: 0 Mode: 04755`, `0% packet loss`.
- **Quote the real error text.** Someone greps for it; if you paraphrase, the
  guide does not match their search.
- **Keep it English and keep it tight.** Prefer a table over prose. Prefer a
  command over a description of a command.
- **No secrets, no personal paths.** Never a hardcoded home directory, no
  tokens, no device-unique identifiers. Use `$SDK`, `$OUT`, `<board>`,
  `<vendor dir>` instead.

---

## 5. When the guide is about code in this repo

- Every script mentioned must exist and be executable; verify the path.
- If you document an environment switch (e.g. `USE_NATIVE=1`), it must actually
  be implemented — a documented-but-missing flag is worse than no documentation.
- Keep the numbers consistent with reality: if the pipeline prints
  `PE=0xaa64`, quote that, not an older format.
- After changing a script, re-read the skill sections that reference it.

---

## 6. Pitfalls when adding a skill (both seen in this repo)

**A bare `skills/<name>-SKILL.md` is invisible.**
Agents scan configured directories for `SKILL.md`. A flat Markdown file
elsewhere is never discovered — it only works if a human opens it by name. The
first version of this repo's guides had exactly this problem: the files were
good, and no agent loaded them.

**Frontmatter-less skills cannot be routed.**
Without `name` and `description` the agent cannot decide when the skill applies,
so the body may as well not exist. This is why §3 is a contract and not a
suggestion.

---

## 7. Checklist before committing

```
[ ] file is skills/<name>/SKILL.md, <name> is kebab-case
[ ] frontmatter has name (== directory) and a routing description
[ ] content is English
[ ] no personal paths, no secrets, no device-unique data
[ ] commands run as written; expected outputs included
[ ] every pitfall states the observed symptom and the cause
[ ] unverified parts are marked unverified
[ ] find -L .agents/skills -name SKILL.md lists the new skill
[ ] README.md and skills/README.md tables mention the new skill
[ ] AGENTS.md task table mentions the new skill
[ ] the name does not collide with an upstream skill (qcom-deb-*, qcom-*)
[ ] work inside debian/qcom-deb-images/ is routed to its own skills, not copied
[ ] tools/check-skills.sh reports 0 errors
```

Upstream (`qcom-deb-images`, `qcom-linux-skills`) uses the same format: a
skill describes a process on files its repository owns, and repo-wide rules
stay in `AGENTS.md`. Follow that, so one owner keeps each instruction current.

Do not commit binary artifacts, build output, or generated `.dtb`/`.img`/`.efi`
files alongside a skill.
