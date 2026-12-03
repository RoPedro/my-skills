---
name: portable-app-updater
description: Update portable apps (especially emulators) on Windows (portable folders outside C:\) and Linux (AppImages, including on immutable distros such as Fedora Atomic, Bazzite or SteamOS). Finds the latest stable, beta or nightly build from the app's pinned source (usually GitHub Releases), downloads it, and swaps it in while preserving user data (saves, configs, BIOS, shader caches). Use when the user asks to update one app, a list of apps, or a group such as "all my emulators", or to check which apps are outdated.
---

# Portable App Updater

Updates portable apps without touching user data. The agent does **not** search the disk or
the web to find apps. Everything it needs is in a registry file.

## Files

- `apps.json`: the registry. One entry per app, with a block per platform (`windows`, `linux`).
  It sits next to this file. If it is missing, copy `apps.example.json` and run **Onboarding**.
- `apps.example.json`: reference entries for common emulators.
- `scripts/update-app.ps1` (Windows) and `scripts/update-app.sh` (Linux, POSIX `sh`): each
  checks or updates one app and prints a single `RESULT` line. See **Run the scripts**.
- `scripts/check-cpu.ps1` / `scripts/check-cpu.sh`: report whether the CPU supports
  x86-64-v3. Used only on first installs of apps with build variants. See **Build variants**.

## Detect the platform first

- Windows → use each entry's `windows` block and follow **Windows: portable folder**.
- Linux → use each entry's `linux` block and follow **Linux: AppImage**. Always apply the
  **Immutable-system rules** on Linux, even if the distro looks mutable (see below).
- An entry without a block for the current platform is skipped and reported as "not set up on
  this platform".

## Golden rules (all platforms)

1. **Never scan the whole disk.** Paths come from `apps.json`. Only during Onboarding may you
   list folders, and only inside roots the user names, at most 2 levels deep.
2. **Only download from the `source` pinned in the registry.** Never take a download link from
   a search result, forum or mirror. If an app has no `source`, ask the user for the official
   one and save it.
3. **Never delete user data.** Anything in `preserve` is moved, never overwritten. The old
   build is kept as a backup until the user says to remove it.
4. **Treat downloads as untrusted.** Download into a new empty folder; don't run anything
   from it before it is in place. Verify the SHA-256 when the release provides one (GitHub's
   asset `digest` field or a `.sha256`/`SHA256SUMS` file).
5. **Ask before acting** if the app is running, the asset pattern matches 0 or 2+ files, or the
   new build doesn't look like the old one (Windows: the `exe` isn't found; Linux: the file
   isn't an AppImage).

## Immutable-system rules (always on Linux)

Act as if the root filesystem is read-only, whatever the distro:

- **Write only inside the user's home** (`$HOME`, which may really be `/var/home/<user>`) or on
  user-mounted data drives (`/run/media/<user>/…`, `/mnt/…`) that the registry already names.
  Never write to `/usr`, `/opt`, `/etc`, `/bin` or `/usr/local`.
- **No `sudo`, no package managers** (`apt`, `dnf`, `pacman`, `rpm-ostree`, `zypper`,
  `transactional-update`, `steamos-readonly`). If something is missing, don't install it:
  report it and offer a user-space alternative.
- **Use only tools that ship everywhere**: `sh`/`bash`, `curl` or `wget`, `sha256sum`, `chmod`,
  `mv`, `tar`, `file`, `pgrep`. Don't assume `jq`, `7z`, `unzip` or `gh`; check with
  `command -v` and fall back (e.g. `python3 -c` for JSON, or `grep -o` on the API response).
- **Use XDG paths for temp work**: download to `${XDG_CACHE_HOME:-$HOME/.cache}/portable-app-updater/`,
  not `/tmp` (often a small tmpfs).
- **Desktop integration stays in the home folder**: launchers go in
  `~/.local/share/applications/`, icons in `~/.local/share/icons/`, symlinks in `~/.local/bin/`.
- **FUSE**: AppImages need FUSE to mount. If a new AppImage won't start because of FUSE, don't
  try to install `fuse`/`libfuse2`. Tell the user, and note it can run with
  `--appimage-extract-and-run`.
- Apps installed as Flatpaks are out of scope: say so and suggest `flatpak update --user <id>`.

## Choosing apps and channel

- "update PCSX2" → that entry (match `name` or `aliases`, case-insensitive).
- "update all my emulators" → every entry whose `tags` contains `emulator`.
- "check for updates" → do steps 1–2 only and report a table; download nothing.
- Channel: use the entry's `channel` (default `stable`). If the user says "beta", "dev",
  "nightly" or "canary", use that channel for this run only.

## Run the scripts (preferred)

One call per app does steps 2–6 below. Read the entry from `apps.json`, pass its fields as
arguments, and read only the last output line, `RESULT {json}`. `status` is one of
`up_to_date`, `update_available`, `updated`, `needs_input` (exit code 2: ask the user and
show `reason`) or `failed` (exit code 1). The scripts never edit `apps.json`. After `updated`,
write `to` into `installed.version` yourself.

Windows (`check` only looks; `update` installs):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill>\scripts\update-app.ps1" -Action update `
  -Name PCSX2 -Path 'D:\Emulators\PCSX2' -Exe pcsx2-qt.exe -Repo PCSX2/pcsx2 `
  -Asset 'windows-x64-Qt\.7z$' -Channel stable -Installed v2.2.0 `
  -Preserve 'bios,cache,inis,memcards,sstates' -Markers portable.ini
```

Linux:

```sh
sh "<skill>/scripts/update-app.sh" update --name PCSX2 --path ~/Applications/PCSX2.AppImage \
  --repo PCSX2/pcsx2 --asset 'linux-appimage-x64-Qt\.AppImage$' --channel stable --installed v2.2.0
```

Argument mapping: `channels.<ch>.tag` → `-Tag`/`--tag`; a `linux.repo` override →
`--repo`; a `forgejo` source's `api` → `-ApiBase`/`--api` (same release logic as GitHub; used
for projects that left GitHub, e.g. Eden); for a `web` source, find the link yourself and pass `-Url/--url` plus
`-Version/--version`. Add `--smoke` on Linux to test-run `--appimage-version` after the swap.

- On Linux the script uses `python3` or `jq` if present. Without either it falls back to
  github.com's release pages using only `curl`. That works for stable and tagged releases,
  but beta/nightly need `python3` or `jq`, and no checksum is available (`verified: false`).
  Never install either one; report it.
- With a rolling `tag` (e.g. DuckStation `latest`) the version is "tag + build date". The API
  and the page fallback can give dates a few seconds apart, so after switching between them,
  one extra "update" may happen.
- Use the manual steps below only if a script can't run, or for a case it doesn't cover.

## Shared steps (per app)

1. **Current version**: read `installed.version` from the platform block.
2. **Latest version**: query the source for the requested channel.
   - `github`: `GET https://api.github.com/repos/{repo}/releases/latest` for stable;
     `.../releases?per_page=15` and take the newest published non-draft release for
     beta/nightly (a stale pre-release must not beat a newer stable);
     or `.../releases/tags/{tag}` when the channel names a `tag`. A platform block may
     override `repo` (some projects publish Linux builds in a separate repo).
     Pull only the fields you need into context (tag, date, matching asset name/url/digest).
     Never dump the full JSON.
   - `forgejo`: a self-hosted Forgejo/Gitea server (`api` in the entry). Same queries as
     GitHub under that base URL. Downloads may be on the project's own file host; accept it
     only if that is the host the API returns.
   - `web`: the official download `page` in the entry. Find the link for the channel
     (follow the entry's `note`) and accept only links on that same site or its own CDN.
   If latest == installed, report "up to date" and stop.
3. **Pick the asset**: the one whose name matches the platform block's `asset` regex, or, for
   an app with `variants`, the `asset` of the variant chosen under **Build variants**.
   Exactly one must match.
4. **Pre-flight**: the app isn't running; the target drive has free space ≥ 2× the download.
5. **Download and verify** into the platform's temp folder (Windows:
   `%TEMP%\portable-app-updater\<name>\<version>\`; Linux: the XDG cache path above).
6. Install using the platform section below.
7. **Record**: update `installed.version` and `installed.date` in that platform block.

## Build variants (e.g. Eden)

Some apps publish several builds per release for different CPUs. Their platform block has
`variants` (each with its own `asset`, optional `requires` and `detect`) and `firstInstall`
instead of a single `asset`. The rule: **update what the user already has; choose a build
only when nothing is installed yet.**

1. **Already installed** (the `path` exists, or `installed.variant` is set): never run the CPU
   check. Use `installed.variant`. If it is `null`, find out which build is there without
   running it:
   - follow the variant's `detect` hint (e.g. search `eden.exe` as text for
     `Mingw-w64 runtime failure`: present = a MinGW v3 build, absent with `VCRUNTIME140` =
     MSVC);
   - else use the original versioned file name if you saw it (onboarding, Linux);
   - else ask the user. When a hint narrows it to several variants (e.g. v3-pgo vs
     v3-standard), ask, offering the `firstInstall.prefer` one as the suggestion.
   Save the answer in `installed.variant` so you only ask once. Never switch builds silently.
2. **First install on this machine** (no `path`, no `installed.variant`): run the
   `firstInstall.check` script and read its `CPU {...}` line.
   - `x86_64_v3: true` → `firstInstall.prefer`.
   - `x86_64_v3: false` → `firstInstall.fallback`. Tell the user why (`model`, `missing`).
   - `arch` not x86_64 (e.g. arm64) → neither fits. Tell the user and ask (the release may have
     an arm64 build to add as a variant).
   Record the choice in `installed.variant` along with the version.
3. **Switching builds** only happens when the user asks for it (e.g. "switch Eden to the
   MSVC build", for graphical issues). It is a normal update with the other variant's `asset`;
   the old build is kept as the usual backup.

## Windows: portable folder

1. **Extract** to a staging folder next to the download (`.zip` → `Expand-Archive`; `.7z` →
   `7z.exe x`). If the archive has a single top-level folder, use it as the root. The `exe`
   must exist in the staged root.
2. **Swap** (default `strategy: "swap"`):
   1. Rename `path` → `path.old-<oldVersion>` (instant on the same drive).
   2. Move the staged build to `path`.
   3. Move every `preserve` item from the old folder into the new one. Move, don't copy:
      shader caches and `dev_hdd0`-style folders can be huge.
   4. Recreate portable markers listed in `markers` (e.g. `portable.txt`) if missing.
   `strategy: "overlay"` instead zips the `preserve` items to `path.backup-<oldVersion>.zip`
   and then copies the staged files over `path`, skipping `preserve` items. Use it only when
   the entry asks for it.
3. **Rollback** on any failure after 2.1: delete the half-built `path` and rename
   `path.old-<oldVersion>` back.

## Linux: AppImage

An AppImage is one executable file, so there is nothing to extract. The registry `path` is the
AppImage file itself, under a **fixed name with no version in it**
(e.g. `~/Applications/PCSX2.AppImage`). Launchers, Steam shortcuts (e.g. from SteamOS Game
Mode) and frontends (ES-DE, etc.) can then point at a path that never changes.

Where the user data lives decides what to preserve:

- **Portable mode**: sidecar folders next to the file, named after it:
  `PCSX2.AppImage.home/` and/or `PCSX2.AppImage.config/` (created with
  `--appimage-portable-home` / `--appimage-portable-config`). Because the file name stays the
  same, these keep working with no changes. Never rename, move or delete them.
- **Normal mode**: data in `~/.config/<app>`, `~/.local/share/<app>`, `~/.cache/<app>`. The
  update doesn't touch these. List them in `dataDirs` only so batch reports can show them.
- **App-specific portable files** next to the AppImage (rare) go in `preserve`, as on Windows.

Steps:

1. **Check the download**: `file` says it's an ELF executable, or its first bytes contain the
   AppImage magic (`AI\x02` at offset 8). Otherwise stop.
2. `chmod +x` the downloaded file.
3. **Swap**, all on the same filesystem (move the download into `path`'s folder first if the
   cache is on another one):
   1. `mv path path.old-<oldVersion>`
   2. `mv <download> path`
4. **Smoke test** (optional; ask in batch runs): `path --appimage-version` or
   `path --version` with a short timeout. If it fails only because of FUSE, see the
   immutable-system rules. Don't roll back for that, but report it.
5. **Rollback** on failure after 3.1: `mv path.old-<oldVersion> path`.
6. **Optional faster path**: if the AppImage has embedded update info and
   `appimageupdatetool` is already in the user's home (e.g. `~/.local/bin`), it can do a delta
   (zsync) update. Still keep the `.old-<version>` backup and record the version. Never
   download `appimageupdatetool` without asking.

## Batch runs

Process apps one at a time; a failure in one does not stop the others. End with one table:

| App | Platform | From | To | Channel | Result |
|-----|----------|------|----|---------|--------|

Then list the backups (`*.old-*`) and their sizes, and ask whether to delete them. Keep at
most `keepBackups` (default 1) per app after the user agrees.

## Onboarding (first run or new app)

1. Ask the user for the root folder(s) where portable apps live (Windows e.g. `D:\Emulators`;
   Linux e.g. `~/Applications`, or a game drive under `/run/media/<user>/`).
2. List only those roots, 2 levels deep: folders on Windows; `*.AppImage` files (and their
   `.home`/`.config` sidecars) on Linux. Match names against `apps.example.json`.
3. For each match, propose the platform block. On Linux, if the file name has a version in it
   (`PCSX2-v2.2.0.AppImage`), offer to rename it to the fixed name. If sidecar folders exist,
   rename them along with it (sidecars must match the file name). Read the installed version
   from the file version (Windows exe) or the old file name, else mark it `unknown` so the
   first update always runs.
4. Show the proposed entries. Write `apps.json` (and do any renames) only after the user
   confirms.
5. For an app not in the examples, find its official repo, look at one release's asset names
   and at the app's data layout to draft `asset` and `preserve`, and confirm with the user.
