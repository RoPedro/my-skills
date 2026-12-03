#!/bin/sh
# validate.sh: repo checks that catch cross-platform breakage. Run before pushing;
# CI runs it too. Checks:
#   - every skill folder has SKILL.md with frontmatter `name:` = folder name and a `description:`
#   - every *.sh parses (sh -n), has LF line endings and is executable in git
#   - SKILL.md / *.json have LF line endings, *.json parses

set -u
cd "$(dirname "$0")/.." || exit 1
fail=0
err() { echo "FAIL  $*"; fail=1; }

for d in */; do
    d=${d%/}
    case $d in tools | docs) continue ;; esac
    [ -f "$d/SKILL.md" ] || { err "$d: no SKILL.md"; continue; }
    head -n 1 "$d/SKILL.md" | grep -qx -- '---' || err "$d/SKILL.md: no frontmatter"
    fm=$(sed -n '2,/^---$/p' "$d/SKILL.md")
    printf '%s\n' "$fm" | grep -qx "name: $d" || err "$d/SKILL.md: 'name:' must be '$d'"
    printf '%s\n' "$fm" | grep -q '^description: .' || err "$d/SKILL.md: missing 'description:'"
done

for f in $(git ls-files '*.sh'); do
    sh -n "$f" || err "$f: syntax error"
    grep -q "$(printf '\r')" "$f" && err "$f: CRLF line endings (breaks on Linux)"
    git ls-files -s -- "$f" | grep -q '^100755' || err "$f: not executable in git (git add --chmod=+x $f)"
done

for f in $(git ls-files '*SKILL.md' '*.json'); do
    grep -q "$(printf '\r')" "$f" && err "$f: CRLF line endings"
done
# (a working python3, not just one on PATH: Windows has a Store placeholder named python3)
if command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json' >/dev/null 2>&1; then
    for f in $(git ls-files '*.json'); do
        python3 -I -m json.tool "$f" >/dev/null 2>&1 || err "$f: invalid JSON"
    done
fi

[ $fail -eq 0 ] && echo "validate.sh: all checks passed"
exit $fail
