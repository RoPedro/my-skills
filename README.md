# my-skills

> **These are my personal skills**, tailored to my machines and workflow. They are
> published for reference and inspiration. Treat them as examples of what a skill can look
> like, then ask your own LLM to write skills for your exact needs. Avoid reusing other
> people's skills verbatim: they carry someone else's assumptions, paths and setup.

Single master repository for my agent skills, shared across every AI agent CLI on my
machines, **on both Windows and Linux** (including immutable distros). Each agent's
`skills/` directory stays a **real directory** whose entries link into this repo, so one
edit here reaches all of them.

Inspired by [akitaonrails/my-skills](https://github.com/akitaonrails/my-skills).

## Layout

Flat: one directory per skill, each with a `SKILL.md` in the open
[Agent Skills](https://agentskills.io) format (frontmatter `name` = folder name, plus a
`description`).

```
<skill>/SKILL.md          # instructions the agent reads
<skill>/scripts/*.ps1     # Windows helpers
<skill>/scripts/*.sh      # Linux helpers (same arguments, same output)
tools/link-skills.*       # link skills into every agent (Windows / Linux)
tools/validate.*          # pre-push checks (also run by CI)
```

| Skill | What it does |
| --- | --- |
| [portable-app-updater](portable-app-updater/SKILL.md) | Updates portable apps (emulators) from their official releases: portable folders on Windows, AppImages on Linux, without touching user data |
| [humanizer](humanizer/SKILL.md) | Rewrites AI-sounding text so it reads like a person wrote it. Vendored from [blader/humanizer](https://github.com/blader/humanizer) (MIT, see `humanizer/LICENSE`) with one tweak: it does **not** run by default. Before generating an article, docs, an answer, a PR/commit description or an issue, the agent asks first; a "yes" is remembered for the session, a "no" or an explicit disable ends it |

> **Vendoring note:** `humanizer/` is a copy of an external skill, not written here, so
> don't "fix" its wording to match the rest of this repo. Update it by re-copying
> `SKILL.md` from upstream and re-applying the **When to use this skill** section (and the
> matching `description`), which are this repo's additions. Keep `LICENSE` in sync.

## Consumers

| Harness | Linux | Windows | How it links |
| --- | --- | --- | --- |
| shared (any agent that reads it) | `~/.agents/skills` | `%USERPROFILE%\.agents\skills` | per-skill link |
| Claude Code | `~/.claude/skills` | `%USERPROFILE%\.claude\skills` | per-skill link |
| Codex | `~/.codex/skills` | `%USERPROFILE%\.codex\skills` | per-skill link |
| opencode | `~/.config/opencode/skills` | `%USERPROFILE%\.config\opencode\skills` | per-skill link |

Links are **symlinks** on Linux and **directory junctions** on Windows. Junctions need no
admin rights or Developer Mode; real Windows symlinks need one of the two.

Per-skill links, rather than replacing each `skills/` with one directory link: the agent
folders also hold entries that must **not** live here (built-in, synced or agent-only
skills), and per-skill links let those sit alongside, untouched.

`tools/link-skills.*` always creates `.agents/skills`, and links into the other folders
only when that agent is installed (its config folder exists). It never overwrites
something that isn't already its own link.

## Adding a skill

Linux:

```sh
mkdir ~/Projects/my-skills/<name>        # add SKILL.md (name: <name>)
sh ~/Projects/my-skills/tools/link-skills.sh <name>
```

Windows (PowerShell):

```powershell
mkdir "$HOME\Projects\my-skills\<name>"  # add SKILL.md (name: <name>)
powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\Projects\my-skills\tools\link-skills.ps1" <name>
```

Run either script without a name to (re)link every skill, e.g. on a new machine after
cloning. Agents read `SKILL.md` at startup, so restart a running agent to pick up a newly
added skill.

## Windows + Linux maintenance

Rules that keep every skill working on both systems.

**Scripts come in pairs.** A skill that needs a script ships `scripts/<name>.ps1` *and*
`scripts/<name>.sh` with the same arguments and the same output (e.g. one final
`RESULT {json}` line), so `SKILL.md` describes the result once. Linux-only work (AppImages)
or Windows-only work (portable folders) can live in just one of them, as long as
`SKILL.md` says so.

**Windows scripts target Windows PowerShell 5.1**, the version every Windows install has.
No PowerShell 7-only syntax (`? :`, `??`, `?.`, `&&`/`||` between commands). Run them with
`powershell -NoProfile -ExecutionPolicy Bypass -File <script>`, which applies only to that
one process. `Invoke-RestMethod` returns a JSON array as a single object in 5.1: assign
it, then pipe it, to get the items.

**Linux scripts are POSIX `sh` and assume an immutable system.** They:

- write only under `$HOME` (or user data drives); never `/usr`, `/opt` or `/etc`;
- never call `sudo` or a package manager; they detect missing tools with `command -v`, fall
  back, and report what's missing;
- use only tools every distro has (`curl`/`wget`, `sha256sum`, `grep`, `sed`, `tar`), and
  treat `python3`/`jq` as optional;
- put temporary files in `${XDG_CACHE_HOME:-$HOME/.cache}`, not `/tmp`.

Test them with `dash` (Ubuntu's `sh`), which is stricter than `bash`. A WSL distro is
enough for that.

**Line endings and permissions** (these break silently when editing on Windows):

- `.gitattributes` forces LF for `*.sh`, `*.md`, `*.json` and `*.yml`, and CRLF for `*.ps1`.
  A `.sh` with CRLF fails on Linux even though it looks fine on Windows.
- Windows can't set the executable bit. Mark new shell scripts in git with
  `git add --chmod=+x path/to/script.sh`.
- Keep `.ps1` files ASCII-only. Without a BOM, PowerShell 5.1 reads non-ASCII
  characters as the ANSI code page.
- No symlinks *inside* the repo: Git for Windows checks them out as plain text files by
  default.

**Paths in `SKILL.md`**: write `<skill>` for the skill's folder and show both forms
(`<skill>\scripts\x.ps1`, `<skill>/scripts/x.sh`). Never hard-code a user's home or drive.

**Before pushing**, run both checks (CI runs them on Ubuntu and Windows anyway):

```sh
sh tools/validate.sh                                                   # Linux, WSL or Git Bash
```

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\validate.ps1 # Windows
```

`validate.sh` checks frontmatter, `sh -n`, LF endings, the executable bit and JSON.
`validate.ps1` parses every `.ps1` with PowerShell 5.1's parser. CI also runs ShellCheck.

## Deliberately NOT in this repo

- **Personal data that skills create**, e.g. `portable-app-updater/apps.json`, the list
  of my installed apps and their paths. It lives next to the skill's `SKILL.md` (inside
  this checkout, through the links) and is ignored by `.gitignore`. Only
  `apps.example.json` is published.
- **Downloads and app files**: archives, `.exe`, `.AppImage`, `*.old-*` backups (ignored).
- **Built-in, synced or vendor skills** that ship with an agent (e.g. Claude's synced
  skills): owned and updated by that tool.

## Rules

`.gitignore` blocks personal registries, downloads and archives, and credential-shaped
files (`.env`, `*.key`, `*token*`, `*secret*`). **This repo is public**: nothing resembling
a key, token or personal path may be committed. Examples use placeholder paths
(`D:\Emulators\…`, `~/Applications/…`).
