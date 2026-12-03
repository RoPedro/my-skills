#!/bin/sh
# update-app.sh: check or update ONE AppImage from GitHub Releases (or a given URL).
#
# Immutable-safe: plain POSIX sh; writes only to the AppImage's own folder and to
# ${XDG_CACHE_HOME:-~/.cache}; never uses sudo or a package manager.
# Needs: curl or wget, sha256sum, and python3 or jq (only to read GitHub's JSON).
#
# Progress goes to stderr; the last line on stdout is always:
#   RESULT {"app":...,"status":...}
# status: up_to_date | update_available | updated | needs_input | failed
# Exit code: 0 ok, 2 needs_input, 1 failed. The script never edits apps.json.
#
# Usage:
#   update-app.sh check|update --name PCSX2 --path ~/Applications/PCSX2.AppImage \
#     --repo PCSX2/pcsx2 --asset 'linux-appimage-x64-Qt\.AppImage$' \
#     [--channel stable|beta|nightly] [--tag TAG] [--installed v2.2.0] [--smoke]
#     [--api https://git.example.org/api/v1/repos]   (Forgejo/Gitea instead of GitHub)
#   update-app.sh update --name X --path ~/Applications/X.AppImage \
#     --url https://example.org/X.AppImage --version 1.2.3 [--sha256 HEX]

set -u

action=check name='' path='' repo='' asset='' channel=stable tag='' url='' version=''
sha256='' installed=unknown smoke=0
api=https://api.github.com/repos   # or a Forgejo/Gitea server, e.g. https://git.eden-emu.dev/api/v1/repos

json_esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\n\t' '  '; }

result() { # result STATUS [key=value ...]
    st=$1; shift
    out="{\"app\":\"$(json_esc "$name")\",\"status\":\"$st\",\"channel\":\"$channel\",\"from\":\"$(json_esc "$installed")\""
    for kv in "$@"; do
        out="$out,\"${kv%%=*}\":\"$(json_esc "${kv#*=}")\""
    done
    printf 'RESULT %s}\n' "$out"
    case $st in failed) exit 1 ;; needs_input) exit 2 ;; *) exit 0 ;; esac
}

log() { printf '[%s] %s\n' "$name" "$*" >&2; }
safe() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_'; }

while [ $# -gt 0 ]; do
    case $1 in
        check | update) action=$1 ;;
        --name) name=$2; shift ;;
        --path) path=$2; shift ;;
        --repo) repo=$2; shift ;;
        --api) api=$2; shift ;;
        --asset) asset=$2; shift ;;
        --channel) channel=$2; shift ;;
        --tag) tag=$2; shift ;;
        --url) url=$2; shift ;;
        --version) version=$2; shift ;;
        --sha256) sha256=$2; shift ;;
        --installed) installed=$2; shift ;;
        --smoke) smoke=1 ;;
        *) result needs_input "reason=unknown argument: $1" ;;
    esac
    shift
done

[ -n "$name" ] && [ -n "$path" ] || result needs_input "reason=need --name and --path"
case $channel in stable | beta | nightly) ;; *) result needs_input "reason=bad channel: $channel" ;; esac
# apps.json stores paths like "~/Applications/X.AppImage": match the literal "~/" and expand it.
# shellcheck disable=SC2088
case $path in "~/"*) path="$HOME/${path#\~/}" ;; esac

# ---- HTTP helpers (curl preferred, wget fallback) -------------------------------------
http_get() { # http_get URL OUTFILE
    if command -v curl >/dev/null 2>&1; then
        if [ -n "${GITHUB_TOKEN:-}" ] && [ "${1#https://api.github.com/}" != "$1" ]; then
            curl -fsSL --retry 3 -A portable-app-updater -H "Authorization: Bearer $GITHUB_TOKEN" -o "$2" "$1"
        else
            curl -fsSL --retry 3 -A portable-app-updater -o "$2" "$1"
        fi
    elif command -v wget >/dev/null 2>&1; then
        wget -q -U portable-app-updater -O "$2" "$1"
    else
        result failed "reason=neither curl nor wget is available"
    fi
}

# ---- Pick the release + asset from GitHub's JSON --------------------------------------
# Prints: OK|tag|assetName|url|sha256|size|updatedAt   or   MATCH|count|names   or   ERR|msg
pick_asset() { # pick_asset JSONFILE MODE(list|single)
    if command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json, re' >/dev/null 2>&1; then
        python3 -I - "$1" "$asset" "$2" <<'PY'
import json, re, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
pat, mode = re.compile(sys.argv[2]), sys.argv[3]
if mode == "list":
    # beta/nightly = newest published build of any kind (a stale pre-release must not win
    # over a newer stable)
    rels = [r for r in data if not r.get("draft") and r.get("published_at")]
    rel = max(rels, key=lambda r: r["published_at"]) if rels else None
else:
    rel = data
if not rel:
    print("ERR|no release found"); sys.exit()
m = [a for a in rel.get("assets", []) if pat.search(a["name"])]
if len(m) != 1:
    print("MATCH|%d|%s" % (len(m), ", ".join(a["name"] for a in rel.get("assets", [])))); sys.exit()
a, d = m[0], (m[0].get("digest") or "")
print("|".join(["OK", rel["tag_name"], a["name"], a["browser_download_url"],
                d[7:] if d.startswith("sha256:") else "", str(a.get("size", 0)),
                a.get("updated_at") or a.get("created_at") or ""]))  # Forgejo has only created_at
PY
    elif command -v jq >/dev/null 2>&1; then
        jq -r --arg p "$asset" --arg mode "$2" '
          (if $mode == "list" then ([.[] | select((.draft | not) and .published_at != null)] | max_by(.published_at)) else . end) as $rel
          | if $rel == null then "ERR|no release found" else
            [$rel.assets[] | select(.name | test($p))] as $m
            | if ($m | length) != 1 then "MATCH|\($m | length)|\([$rel.assets[].name] | join(", "))"
              else $m[0] as $a
                | ["OK", $rel.tag_name, $a.name, $a.browser_download_url,
                   (($a.digest // "") | if startswith("sha256:") then .[7:] else "" end),
                   ($a.size | tostring), ($a.updated_at // $a.created_at // "")] | join("|")
              end
            end' "$1"
    else
        echo "ERR|need python3 or jq to read GitHub's JSON (don't install them; ask the user)"
    fi
}

have_json_tool() {
    { command -v python3 >/dev/null 2>&1 && python3 -I -c 'import json, re' >/dev/null 2>&1; } ||
        command -v jq >/dev/null 2>&1
}

# Fallback with only curl/grep/sed: read github.com's release pages instead of the API.
# Works for stable and --tag; no SHA-256 digest is available this way.
pick_asset_html() {
    command -v curl >/dev/null 2>&1 || { echo "ERR|need curl, or python3/jq"; return; }
    if [ -n "$tag" ]; then
        t=$tag
    else
        t=$(curl -fsSLI -A portable-app-updater -o /dev/null -w '%{url_effective}' "https://github.com/$repo/releases/latest")
        case $t in */releases/tag/*) t=${t##*/releases/tag/} ;; *) echo "ERR|no stable release found"; return ;; esac
    fi
    names=$(curl -fsSL -A portable-app-updater "https://github.com/$repo/releases/expanded_assets/$t" |
        grep -o "/$repo/releases/download/$t/[^\"]*" | sed 's#.*/##' | sort -u)
    m=$(printf '%s\n' "$names" | grep -E -- "$asset")
    n=$(printf '%s' "$m" | grep -c .)
    if [ "$n" -ne 1 ]; then
        echo "MATCH|$n|$(printf '%s' "$names" | tr '\n' ',' | sed 's/,/, /g')"; return
    fi
    u="https://github.com/$repo/releases/download/$t/$m"
    d=''
    [ -n "$tag" ] && d=$(curl -fsSIL -A portable-app-updater "$u" | tr -d '\r' | grep -i '^last-modified:' | tail -n 1 | cut -d' ' -f2-)
    echo "OK|$t|$m|$u||0|$d"
}

cache=${XDG_CACHE_HOME:-$HOME/.cache}/portable-app-updater/$(safe "$name")
mkdir -p "$cache" || result failed "reason=cannot create $cache"

# ---- 1. Resolve the latest build -------------------------------------------------------
size=0
if [ -n "$url" ]; then
    [ -n "$version" ] || result needs_input "reason=--url needs --version"
    latest=$version; asset_name=$(basename "${url%%\?*}"); dl_url=$url; digest=$sha256
else
    [ -n "$repo" ] && [ -n "$asset" ] || result needs_input "reason=need --repo and --asset, or --url and --version"
    rel_url="${api%/}/$repo/releases"
    if [ -n "$tag" ]; then q="$rel_url/tags/$tag"; mode=single
    elif [ "$channel" = stable ]; then q="$rel_url/latest"; mode=single
    else q="$rel_url?per_page=15&limit=15"; mode=list   # per_page = GitHub, limit = Forgejo
    fi
    if have_json_tool; then
        http_get "$q" "$cache/release.json" || result failed "reason=GitHub API request failed: $q"
        line=$(pick_asset "$cache/release.json" "$mode")
        rm -f "$cache/release.json"
    elif [ "$mode" = single ] && [ "${api#https://api.github.com/}" != "$api" ]; then
        log "no python3/jq; reading github.com release pages instead (no checksum available)"
        line=$(pick_asset_html)
    else
        line="ERR|this lookup (beta/nightly, or a non-GitHub server) needs python3 or jq (don't install them; ask the user)"
    fi
    [ -n "$line" ] || line="ERR|could not read the GitHub release JSON"
    IFS='|' read -r kind f1 f2 f3 f4 f5 f6 <<EOF
$line
EOF
    case $kind in
        OK) ;;
        MATCH) result needs_input "reason=asset pattern matched $f1 files" "assets=$f2" ;;
        *) result failed "reason=$f1" ;;
    esac
    latest=$f1; asset_name=$f2; dl_url=$f3; digest=${sha256:-$f4}; size=${f5:-0}
    [ -n "$tag" ] && latest="$f1 $f6"   # rolling tags never change name; add the build date
fi

[ "$latest" = "$installed" ] && result up_to_date "latest=$latest"
[ "$action" = check ] && result update_available "latest=$latest" "asset=$asset_name" "url=$dl_url"

# ---- 2. Pre-flight ---------------------------------------------------------------------
dir=$(dirname "$path"); base=$(basename "$path")
mkdir -p "$dir" 2>/dev/null
[ -w "$dir" ] || result failed "reason=$dir is not writable (read-only system path or permissions); keep AppImages under \$HOME or a user data drive"

is_running() { # the AppImage runtime keeps argv[0]=path, and children get APPIMAGE=path
    for p in /proc/[0-9]*; do
        [ "${p#/proc/}" = "$$" ] && continue
        # 2>/dev/null must come before the < redirect, or dash reports unreadable files
        first=$(tr '\0' '\n' 2>/dev/null <"$p/cmdline" | head -n 1)
        [ "$first" = "$path" ] && return 0
        [ -r "$p/environ" ] || continue   # other users' processes; not ours to update anyway
        tr '\0' '\n' 2>/dev/null <"$p/environ" | grep -qxF "APPIMAGE=$path" && return 0
    done
    return 1
}
is_running && result needs_input "reason=app is running" "latest=$latest"

if [ "$size" -gt 0 ] 2>/dev/null; then
    need_kb=$((size * 2 / 1024))
    for d in "$cache" "$dir"; do
        avail=$(df -Pk "$d" | awk 'NR==2 {print $4}')
        [ "${avail:-0}" -ge "$need_kb" ] || result failed "reason=not enough free space at $d" "latest=$latest"
    done
fi

# ---- 3. Download + verify --------------------------------------------------------------
work="$cache/$(safe "$latest")"
rm -rf "$work"; mkdir -p "$work"
dl="$work/$asset_name"
log "downloading $asset_name"
http_get "$dl_url" "$dl" || result failed "reason=download failed" "latest=$latest"

verified=false
if [ -n "$digest" ]; then
    got=$(sha256sum "$dl" | cut -d' ' -f1)
    [ "$got" = "$(printf '%s' "$digest" | tr 'A-F' 'a-f')" ] || { rm -rf "$work"; result failed "reason=SHA-256 mismatch" "latest=$latest"; }
    verified=true
fi

# Some projects (e.g. melonDS) ship the AppImage inside a .zip: unpack it and use the one
# AppImage inside. Uses whatever is already there: unzip, python3's zipfile, or bsdtar.
case $asset_name in
    *.zip | *.ZIP)
        x="$work/unzipped"; mkdir -p "$x"
        if command -v unzip >/dev/null 2>&1; then unzip -q "$dl" -d "$x"
        elif command -v python3 >/dev/null 2>&1 && python3 -I -c 'import zipfile' >/dev/null 2>&1; then
            python3 -I -m zipfile -e "$dl" "$x"
        elif command -v bsdtar >/dev/null 2>&1; then bsdtar -xf "$dl" -C "$x"
        else rm -rf "$work"; result failed "reason=the download is a .zip and no unzip, python3 or bsdtar is available"
        fi || { rm -rf "$work"; result failed "reason=could not unpack $asset_name"; }
        n=$(find "$x" -type f -name '*.AppImage' | grep -c .)
        [ "$n" -eq 1 ] || { rm -rf "$work"; result needs_input "reason=zip has $n AppImages inside, expected 1" "asset=$asset_name"; }
        dl=$(find "$x" -type f -name '*.AppImage')
        ;;
esac

# ELF magic at 1-3 and AppImage magic "AI" at bytes 9-10
if [ "$(head -c 4 "$dl" | tail -c 3)" != ELF ] || [ "$(head -c 10 "$dl" | tail -c 2)" != AI ]; then
    rm -rf "$work"; result needs_input "reason=download is not an AppImage" "asset=$asset_name"
fi

# ---- 4. Swap (fixed file name, so launchers and .home/.config sidecars keep working) ---
new="$dir/.$base.new"
mv -f "$dl" "$new" || { rm -rf "$work"; result failed "reason=could not move download next to $path"; }
chmod +x "$new"
rm -rf "$work"

old_tag=$(safe "$installed"); [ "$installed" = unknown ] && old_tag=$(date +%Y%m%d-%H%M%S)
backup="$path.old-$old_tag"
[ -e "$backup" ] && backup="$backup-$(date +%Y%m%d-%H%M%S)"

if [ -e "$path" ]; then
    mv "$path" "$backup" || { rm -f "$new"; result failed "reason=could not back up the current AppImage"; }
else
    backup=''
fi
if ! mv "$new" "$path"; then
    [ -n "$backup" ] && mv "$backup" "$path"
    rm -f "$new"
    result failed "reason=could not put the new AppImage in place; rolled back"
fi

# ---- 5. Optional smoke test + FUSE check (report only, never roll back for FUSE) ------
smoke_res=skipped
if [ "$smoke" = 1 ]; then
    if command -v timeout >/dev/null 2>&1; then
        timeout 20 "$path" --appimage-version >/dev/null 2>&1 && smoke_res=ok || smoke_res=failed
    else
        "$path" --appimage-version >/dev/null 2>&1 && smoke_res=ok || smoke_res=failed
    fi
fi
fuse=ok
if [ ! -e /dev/fuse ] || ! { command -v fusermount3 >/dev/null 2>&1 || command -v fusermount >/dev/null 2>&1; }; then
    fuse="missing (run with --appimage-extract-and-run)"
fi

result updated "to=$latest" "backup=$backup" "verified=$verified" "smoke=$smoke_res" "fuse=$fuse"
