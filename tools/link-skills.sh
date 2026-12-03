#!/bin/sh
# link-skills.sh: link skills from this repo into every agent's skills folder (Linux).
#
# One symlink per skill, so each harness folder can still hold its own extra entries.
# Safe to re-run: existing correct links are kept; anything else with the same name is
# reported and left alone. Writes only under $HOME (fine on immutable distros).
#
# Usage: tools/link-skills.sh            # all skills (folders with a SKILL.md)
#        tools/link-skills.sh <name> ... # only these

set -u
repo=$(cd "$(dirname "$0")/.." && pwd -P)

# ~/.agents/skills is always created; the others only if that agent is installed.
targets="$HOME/.agents/skills"
for h in "$HOME/.claude" "$HOME/.codex" "$HOME/.config/opencode"; do
    [ -d "$h" ] && targets="$targets
$h/skills"
done

if [ $# -gt 0 ]; then
    skills=$*
else
    skills=$(for f in "$repo"/*/SKILL.md; do [ -f "$f" ] && basename "$(dirname "$f")"; done)
fi

printf '%s\n' "$targets" | while IFS= read -r t; do
    mkdir -p "$t"
    for s in $skills; do
        src="$repo/$s" dst="$t/$s"
        if [ ! -f "$src/SKILL.md" ]; then echo "skip  $s (no SKILL.md in repo)"; continue; fi
        if [ -L "$dst" ]; then
            if [ "$(readlink "$dst")" = "$src" ]; then echo "ok    $dst"
            else echo "WARN  $dst already links to $(readlink "$dst"); left alone"; fi
        elif [ -e "$dst" ]; then
            echo "WARN  $dst exists and is not a link; left alone"
        else
            ln -s "$src" "$dst" && echo "link  $dst -> $src"
        fi
    done
done
