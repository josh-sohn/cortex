# A new laptop

**Not yet run on any real installation.**
The two command blocks on this page have only been run by the rehearsal, [`nexus/tests/cutover-rehearsal.test.sh`](../tests/cutover-rehearsal.test.sh), in a temporary folder.
It installs nothing and opens no window, so the steps marked "by hand" were not rehearsed.

This page takes a Mac with nothing on it to the look Nexus is made for: WezTerm in the Protoss colors without transparency, herdr with the Nexus in its sidebar, and the Protoss screen in the primary's window.

## Before the settings

1. By hand: install [Homebrew](https://brew.sh), which brings git, and with it jq (`brew install jq`).
   Then install WezTerm with `brew install --cask wezterm`, its font with `brew install --cask font-hack-nerd-font`, herdr with `brew install herdr`, and [Claude Code](https://claude.com/claude-code).
2. Clone Nexus and check the clone, as [activation](activation.md#a-machine-or-folder-with-no-firstmate-to-convert) describes, and go to its folder.

## The settings

3. Look at what would change on this computer, which changes nothing:

<!-- rehearsed: look -->
```sh
nexus/bin/nexus settings recommended
```

4. Make the changes, and keep the lines it prints under "to go back":

<!-- rehearsed: apply -->
```sh
nexus/bin/nexus settings recommended --apply
```

5. By hand: do what it lists under "by hand".
   On a new computer that is the point at which Claude Code sums up a long conversation, because Claude Code's own settings file has no room for a marked block.

## The first start

6. By hand: open WezTerm and start `herdr` in it.
   A herdr that was running already reads the settings at `herdr server reload-config`.
7. By hand: in herdr, go to the folder of the clone and start the primary with `nexus/bin/nexus`.
   Within 30 seconds the sidebar shows the Nexus.
8. By hand: drag the line above herdr's lower list, `agents`, up to `probes`, once.
9. Compare: the window is dark blue and nothing behind it shows through, the sidebar has the picture of the Nexus above the name `nexus`, the line under the prompt starts with `◈ NEXUS`, and the left option key with `a` opens the Observatory.

## What the command changes

The recommended values are three files, and each says what its lines are for:

| File | Goes to |
| --- | --- |
| [`settings/wezterm.lua`](../settings/wezterm.lua) | A marked block in WezTerm's file, before its last line, `return config` |
| [`settings/herdr.toml`](../settings/herdr.toml) | A marked block at the end of herdr's file, followed by the lines of [the sidebar](second-mates.md#the-sidebar) and the keys of [the Observatory](second-mates.md#the-observatory) |
| [`settings/home.tsv`](../settings/home.tsv) | The switches in the home's `config/` folder, which [configuration](configuration.md#files-in-a-homes-config-folder) describes, and the one value to set by hand |

- A file that is there is copied first, and a file that is a link stays one.
- Run again, for instance after an update of Nexus, it renews its block and changes nothing that is as recommended.
- A file with a `[ui]` or `[theme]` of its own cannot get the block, because herdr accepts each only once.
  It is left alone, and the values that differ are listed.
- A WezTerm file that does not make a `local config` and end in `return config` is left alone too.
- [The header of the command](../bin/nexus-settings.sh) says which files it looks for and where.

## The way back

Type the lines the command printed under "to go back".
They put each copy back in the place of its file and remove what was new.
Without them, the copies are beside the files, named `<file>.bak-<epoch>`, and each block can be deleted by hand from its first marked line to its last.
