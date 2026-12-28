# Git Repo Tracker for Omarchy

A native [Omarchy](https://omarchy.org/) bar widget and keyboard-driven panel
(`laszukdawid.git-repo-tracker`) for [git-repo-tracker](https://github.com/laszukdawid/git-repo-tracker).
Discover local git repositories, track how many commits and lines each branch is
behind `origin`, expand commit details, fast-forward individual or all outdated
repos, and toggle **Keep fresh** right from the Omarchy bar.

![Git Repo Tracker for Omarchy](preview.png)

## Features

- **Native Omarchy bar & tray integration**: runs inside `omarchy-shell`
  (Quickshell) and follows your active Omarchy theme, font, spacing, motion,
  vertical/horizontal bar orientation, and language live.
- **At-a-glance status indicator**: shows the git branch icon with a behind-count
  badge and accent/warning/urgent state cues; right-click refreshes and
  middle-click opens the optional standalone GUI window.
- **Searchable, keyboard-driven panel**: search by name, branch, or path (`/`),
  filter by **All**, **Behind**, or **Dirty**, and sort by **Outdated** or **A–Z**.
- **Grouped scan roots & inline commit details**: collapses/expands scan roots
  from `~/.config/git-repo-tracker/config.yaml` and lazily loads Local/Origin
  commit hashes, timestamps, subjects, and working-tree file counts.
- **Fast-forward actions & Keep fresh**: pull a single repo (`p`), toggle
  **Keep fresh** (`f`), open a repo with your configured click action (`Enter`),
  or run **Update all** (`u`) with an Omarchy desktop notification summary.
- **IPC / Keybinding support**: summon the panel from Hyprland with
  `omarchy-shell laszukdawid.git-repo-tracker toggle`.

## External Dependencies

This plugin delegates all repository discovery and git operations to the
[git-repo-tracker](https://github.com/laszukdawid/git-repo-tracker) backend:

- **`git`** (preinstalled on Omarchy)
- **`git-repo-tracker-cli`** (required): download the Linux release archive
  (`git-repo-tracker_Linux_x86_64.tar.gz`) from
  [git-repo-tracker Releases](https://github.com/laszukdawid/git-repo-tracker/releases)
  and place `git-repo-tracker-cli` in `~/.local/bin` (or follow the
  [source build instructions](https://github.com/laszukdawid/git-repo-tracker/blob/main/docs/OMARCHY_PLUGIN.md)).
- **`git-repo-tracker`** (optional): the Fyne GUI binary from the same release
  archive; when present in `~/.local/bin` or on `PATH`, the panel's **Settings**
  and **Open full app** buttons launch it with `--no-tray` so no duplicate tray
  icon is created. Without it, **Settings** opens
  `~/.config/git-repo-tracker/config.yaml` in your default Omarchy editor.

## Install

```bash
omarchy plugin add https://github.com/laszukdawid/omarchy-git-repo-tracker.git --enable
```

The widget defaults to the `right` bar section. You can place it in any bar
section — including the tray drawer — with `omarchy bar move`:

```bash
omarchy bar move laszukdawid.git-repo-tracker --section tray
omarchy bar move laszukdawid.git-repo-tracker --section right
```

## Update

```bash
omarchy plugin update laszukdawid.git-repo-tracker
```

## Remove

```bash
omarchy plugin remove laszukdawid.git-repo-tracker
```

Removing the plugin leaves your `~/.config/git-repo-tracker/config.yaml` and
repositories untouched.

## Configuration

Repository roots, intervals, click actions (`open-folder`, `terminal`, `editor`,
`custom`), and `keepFresh` repositories live in
`~/.config/git-repo-tracker/config.yaml` (see the
[configuration reference](https://github.com/laszukdawid/git-repo-tracker/blob/main/docs/CONFIGURATION.md)).

Per-widget shell options can be set with `omarchy bar set`:

```bash
omarchy bar set laszukdawid.git-repo-tracker showCount false
omarchy bar set laszukdawid.git-repo-tracker autoFetch false
omarchy bar set laszukdawid.git-repo-tracker refreshIntervalSec 60
```

| Option | Default | Description |
| --- | --- | --- |
| `showCount` | `true` | Show behind count next to the icon on horizontal bars |
| `autoFetch` | `true` | Allow periodic background `git fetch` on the `fetchIntervalMinutes` schedule from `config.yaml` (respects per-root `autoFetch` and `keepFresh`) |
| `refreshIntervalSec` | `0` | Override local status refresh cadence in seconds (`0` uses `localRefreshSeconds` from `config.yaml`) |
| `cliPath` | `""` | Explicit path to `git-repo-tracker-cli` |
| `appPath` | `""` | Explicit path to `git-repo-tracker` |

### Background Refresh Disclosure

While enabled, the plugin periodically runs `git-repo-tracker-cli status --refresh --json`
for local working-tree status (default every 30s) and, when `autoFetch` is `true`,
runs `git-repo-tracker-cli status --refresh --fetch --json` on the
`fetchIntervalMinutes` interval from `config.yaml` (default every 30 minutes).
Disable background fetches at any time with:

```bash
omarchy bar set laszukdawid.git-repo-tracker autoFetch false
```

## Keyboard Shortcuts

| Key | Action |
| --- | --- |
| `/` | Focus repository search |
| `Up` / `Down` or `k` / `j` | Move selection |
| `Space` / `Right` / `Left` | Expand or collapse commit details / root group |
| `Enter` | Open selected repository (or toggle root group) |
| `p` | Fast-forward pull selected outdated repository |
| `f` | Toggle **Keep fresh** on selected repository |
| `r` | Refresh repositories |
| `u` | Update all behind repositories |
| `Tab` / `Shift+Tab` | Switch to neighboring Omarchy bar panel |
| `Esc` | Clear search, collapse details, or close panel |

## IPC

```bash
omarchy-shell laszukdawid.git-repo-tracker toggle
omarchy-shell laszukdawid.git-repo-tracker refresh
omarchy-shell laszukdawid.git-repo-tracker fetch
omarchy-shell laszukdawid.git-repo-tracker updateAll
omarchy-shell laszukdawid.git-repo-tracker status
```

## Development & Testing

```bash
omarchy plugin validate .
node --test model_test.mjs
omarchy agent look plugin . --set previewState=behind
```

## License

[MIT](LICENSE) © Dawid Laszuk
