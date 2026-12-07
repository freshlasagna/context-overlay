# context-overlay

A small button in the macOS menu bar, left of the notch, showing the context left in your active Claude Code sessions.
It reads like `63% · 11 ▾`: the lowest figure and the number of sessions. Click it for every session, lowest first, with
its folder name and the time since it last reported. Amber under 30%, red under 15%. The button takes clicks, so an app
menu underneath it cannot be reached while it runs.

**Needs [Orca](https://github.com/stablyai/orca):** `install.sh` only changes a status line that already runs Orca's
`claude-statusline.sh`. Without it, set `feed.sh` as your status line command by hand.

All commands below are run from this folder. Needs `jq` and `swiftc`.

## Start

```sh
sh build.sh overlay     # once, and again after changing the Swift files
build/overlay           # runs in the foreground
```

It does not start at login. The button is hidden until a session has reported in the last 60 minutes.

## Stop

Choose Quit in the menu, press Ctrl-C in that terminal, or run `pkill -x overlay`.

## Connect Claude Code

```sh
sh install.sh
```

This sets `feed.sh` as the status line command in `~/.claude/settings.json` and in every Orca profile settings file, in
each only where the current command runs `claude-statusline.sh`. `feed.sh` records the session's figure, in or outside
Orca. Like Orca's own command, it then runs Orca's script only inside an Orca pane (`ORCA_PANE_KEY` or `ORCA_AGENT_PANE`
is set) and only if the script is a readable, executable file. `install.sh` is safe to run again, for example if Orca
puts its own command back.
Sessions that are already open may need a restart.

The settings point at this folder. Undo the change before moving or deleting it. If it has already been moved, run
`restore.sh` from its new place.

## Undo

```sh
sh restore.sh
```

- A settings file not edited since `install.sh` gets its backup back byte for byte.
- A file edited since then gets only its original status line back; the other edits stay.
- That happens only while its command is still the one `install.sh` set. A status line changed since (your own, or a
  newer command written over it) is left as it is, and the output says so.
- Before changing a file, `restore.sh` backs it up and prints where. No backup, no change.
- A file it cannot restore safely is left as it is, named in the output, and the script exits non-zero.

Backups are in `~/.context-overlay/backups/`. `index.tsv` lists the originals made by `install.sh` (restored files are
taken off the list; the backup files stay). The copies `restore.sh` makes end in `-before-restore.json` and are not
listed. All of them are full copies of your settings and can contain secrets, so only your user can read them.

## Tests

```sh
sh tests/test-feed.sh
sh tests/test-install.sh
sh build.sh core-tests && build/core-tests
```
