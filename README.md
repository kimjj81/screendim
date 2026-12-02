# screendim

**English** | [한국어](README.ko.md)

Dim every connected display to 0 with one hotkey. Any key press, click, or screen unlock (Touch ID or password) restores the previous brightness.

It can also turn a display's video output off entirely, as if unplugged, and keep it off.

No app window, no Dock icon, no menu bar item: just a CLI and a per-user LaunchAgent.

- Built-in and natively supported displays (e.g. MacBook, Apple displays, some Dell monitors) use DisplayServices.
- Other external displays are blacked out in software (gamma), and also dimmed over DDC/CI (IOAVService) when they support it. No m1ddc or other helpers needed.
- Global hotkey via Carbon `RegisterEventHotKey`. No Karabiner and no Accessibility permission.

Requires an Apple Silicon Mac and Xcode Command Line Tools (to build from source).

## Install

### Homebrew (recommended)

```bash
brew tap kimjj81/screendim https://github.com/kimjj81/screendim
brew trust --formula kimjj81/screendim/screendim   # recent Homebrew requires trusting third-party taps
brew install screendim
screendim install
```

`screendim install` registers the login item and starts the hotkey listener right away. It points at `$(brew --prefix)/opt/screendim/bin/screendim`, so `brew upgrade` keeps working without reinstalling.

To update:

```bash
brew update && brew upgrade screendim
```

The running agent keeps the old binary until the next login. To use the new one right away, run `screendim install` again.

### From source

```bash
git clone https://github.com/kimjj81/screendim.git
cd screendim
make
./screendim install      # copies the binary to ~/.local/bin and registers the login item
```

Make sure `~/.local/bin` is on your `PATH` if you want to run `screendim` by name.

### Switching from a source install to Homebrew

Install with Homebrew, then run `screendim install` with the Homebrew binary. That removes the old `~/.local/bin/screendim` copy and repoints the login item:

```bash
$(brew --prefix)/bin/screendim install
hash -r                  # make the shell forget the old path
```

## Usage

```
screendim                          help and install status
screendim install [--hotkey KEYS]  start at login and listen for the hotkey (default ctrl+opt+cmd+b)
screendim uninstall                remove the login item (and the ~/.local/bin copy, if any)
screendim dim                      dim now; waits until a key, click or unlock restores
screendim restore                  restore saved brightness
screendim status                   brightness of each display
screendim display                  list displays: ID, name, connection, state
screendim display off ID [--keep]  turn a display's output off
screendim display on ID|all        turn it back on
```

`KEYS` is modifiers (`ctrl`, `opt`, `cmd`, `shift`) joined with `+` and a key: a letter, a digit, `f1`–`f19`, `space`, `escape`, etc. Examples: `cmd+shift+f12`, `ctrl+opt+d`. To change the hotkey, run `screendim install --hotkey ...` again.

## Turning a display's output off

Turn off a connected display's video output, as if it were unplugged, without touching the cable. Example: a monitor connected twice, over Thunderbolt (for its USB hub and charging) and over HDMI (for the picture), mirrored. Turning off the Thunderbolt output frees that output on the Mac, and the HDMI one becomes a normal display.

```
$ screendim display
ID    NAME          CONNECTION          STATE
3     DELL U4025QW  DisplayPort/USB-C   on, main
1     Built-in      internal            on
2     16            DisplayPort/USB-C   on
5     DELL U4025QW  HDMI                mirroring 3

$ screendim display off 3
Turned off DELL U4025QW (DisplayPort/USB-C). Keep it off? [y/N] (reverting in 15s) y
Kept off. It stays off after wake, reconnect and login while the screendim agent runs.
```

- Like a resolution change, it asks to keep the change and turns the display back on after 15 seconds without a `y`. If you lose the picture, just wait. `--keep` skips the question (for scripts).
- Kept displays are remembered in `~/.screendim-disabled-displays.json`. The agent turns them off again at login and after wake or reconnect, so run `screendim install` once.
- It never turns off the last display that's on. The built-in display counts, so with the lid open a remembered display is turned off even if its other connection is unplugged.
- `screendim display on 3` (or `on all`) turns it back on and forgets it. Mirroring comes back as it was. `screendim uninstall` turns every remembered display back on.
- Display IDs can change after a reconnect or restart. Displays are remembered by UUID, so that's fine, but check `screendim display` for the current ID before typing one.
- A display whose output is off is left out of dimming; there's nothing to dim.
- Turning off the main display makes another display the main one. Windows normally stay where they are, since the mirrored display takes the same place.
- The connection type shows "DisplayPort/USB-C" for Thunderbolt too; macOS doesn't tell them apart.

## Uninstall

```bash
screendim uninstall
brew uninstall screendim      # if installed with Homebrew
brew untap kimjj81/screendim
```

## How it works

- On dim, current brightness is saved to `~/.screendim-state.json` and every display is set to 0.
- Displays without native brightness control are blacked out in software (gamma table) right away, so this works even when a dock or HDMI adapter blocks DDC. If the display answers DDC, its backlight is lowered to 0 in the background too. The original colors come back on restore.
- A key press or mouse click restores it. Mouse movement and modifier keys alone don't count.
- While the screen is locked, keys are ignored; unlocking (Touch ID or password) restores it.
- Every 3 seconds the built-in display is pinned at 0 (against auto-brightness) and the gamma blackout is re-applied.
- Merely touching the Touch ID sensor can't be detected: macOS doesn't expose it to apps.
- The login item lives at `~/Library/LaunchAgents/io.github.kimjj81.screendim.plist`. macOS may show a one-time "Background item added" notification; the item appears under System Settings → General → Login Items & Extensions.
- The agent runs as a UI element process: it never shows in the Dock, the menu bar, or ⌘-Tab.
- `display off` uses `CGSConfigureDisplayEnabled` for the current session only. Nothing is written to macOS display settings, so if screendim isn't running, a restart brings every display back. The agent listens for display changes and, about 2 seconds after they settle, turns remembered displays off again.

## Troubleshooting

**`Your Command Line Tools (CLT) does not support macOS …`** during `brew install`
Your Command Line Tools are older than your macOS. Update them in System Settings → General → Software Update. If no update shows up, reinstall them:

```bash
sudo rm -rf /Library/Developer/CommandLineTools
sudo xcode-select --install
```

**`screendim executables are shadowed by commands in ~/.local/bin`**
A source-install copy comes first on `PATH`. See [Switching from a source install to Homebrew](#switching-from-a-source-install-to-homebrew).

**`could not register hotkey`**
Another app already owns that shortcut. Pick a different one with `screendim install --hotkey ...`.

**A display isn't dimmed**
Run `screendim status`. `gamma` means the display doesn't answer DDC (common behind docks and HDMI adapters): its picture goes black but the backlight stays on. Checking such a display takes about 6 seconds in `status`; dimming doesn't wait for it. If it should support DDC, check that DDC/CI is enabled in the monitor's on-screen menu or try a direct USB-C/DisplayPort connection.

**Screens stayed dark**
Run `screendim restore`.

**No picture after `display off`**
Wait 15 seconds without typing: it turns the display back on. If you already kept it off, run `screendim display on all` from a display that still works, or over SSH.

**A display I turned off came back on**
The agent re-applies it, so check it's running: `screendim` shows `agent running`. If not, run `screendim install`. It also won't turn a display off when it's the only one on.

## Notes

- Built from source on your Mac, so no code signing or notarization is needed (the linker ad-hoc signs it, and no quarantine flag is set).
- Uses the private frameworks DisplayServices and IOAVService, and the private `CGSConfigureDisplayEnabled`. They may change in future macOS releases.

## License

MIT
