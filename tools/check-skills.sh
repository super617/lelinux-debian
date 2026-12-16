#!/bin/sh
# Check that every skill is discoverable: frontmatter, index rows, links, discovery symlinks.
# Usage: tools/check-skills.sh   (exit 1 on any error; warnings do not fail)
set -u
cd "$(dirname "$0")/.." || exit 2
err=0; warn=0
e() { echo "ERROR: $*"; err=$((err + 1)); }
w() { echo "WARN:  $*"; warn=$((warn + 1)); }

for link in .agents/skills .claude/skills; do
  [ "$(readlink "$link" 2>/dev/null)" = "../skills" ] || e "$link must be a symlink to ../skills"
done

for f in skills/*/SKILL.md; do
  n=$(basename "$(dirname "$f")")
  [ "$(sed -n 1p "$f")" = "---" ] || { e "$n: SKILL.md must start with '---'"; continue; }
  fm=$(awk 'NR>1 && /^---$/ {exit} NR>1' "$f")
  name=$(printf '%s\n' "$fm" | sed -n 's/^name: *//p')
  [ "$name" = "$n" ] || e "$n: frontmatter name '$name' differs from directory"
  printf '%s\n' "$n" | grep -Eq '^[a-z0-9]+(-[a-z0-9]+)*$' || e "$n: name must be lower-case kebab"
  desc=$(printf '%s\n' "$fm" | awk '/^description:/ {on=1; sub(/^description: *(>-)? */, ""); print; next}
                                     on && /^[a-z_-]+:/ {exit} on {print}' | tr '\n' ' ')
  len=$(printf '%s' "$desc" | wc -c)
  [ "$len" -ge 40 ] || e "$n: description missing or too short"
  [ "$len" -le 1024 ] || e "$n: description is $len chars (max 1024)"
  printf '%s' "$desc" | grep -Eq 'Use +(it +)?when|Read +(it|this) +before' ||
    w "$n: description has no 'Use when' / 'Read this before' trigger phrase"
  grep -q "($n/SKILL.md)" skills/README.md || e "$n: no row in skills/README.md index"
  grep -q "skills/$n/SKILL.md" AGENTS.md || e "$n: no row in AGENTS.md task table"
  for t in $(grep -o '](\([^)#]*\.md\)' "$f" | sed 's/^](//'); do
    case "$t" in http*) continue ;; esac
    [ -e "$(dirname "$f")/$t" ] || [ -e "$t" ] || e "$n: broken link $t"
  done
done

for row in $(grep -o '([a-z0-9-]*/SKILL.md)' skills/README.md | tr -d '()'); do
  [ -f "skills/$row" ] || e "skills/README.md indexes missing skills/$row"
done

up=debian/qcom-deb-images/skills
if [ -d "$up" ]; then
  for d in "$up"/*/; do
    u=$(basename "$d")
    [ -e "skills/$u" ] && e "skills/$u shadows the upstream skill of the same name"
    grep -q "$u" skills/README.md || w "upstream skill $u is not routed from skills/README.md"
  done
else
  w "$up not fetched (run ./fetch-upstream.sh); upstream skills unchecked"
fi

echo "check-skills: $err error(s), $warn warning(s)"
[ "$err" -eq 0 ]
