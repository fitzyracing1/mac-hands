# mac-hands

`machands` is a tiny macOS command-line tool that lets a script, or an AI assistant that can run shell
commands on your Mac, **see the screen and use the mouse and keyboard**: take a screenshot, click, drag,
scroll, type, press shortcuts, list windows, and bring apps to the front.

It is one self-contained universal binary (Apple Silicon + Intel), macOS 14 or newer, with no
dependencies. Every command prints one line of JSON and exits non-zero on failure.

## Install

```sh
mkdir -p ~/bin && curl -fsSL https://github.com/fitzyracing1/mac-hands/releases/latest/download/machands -o ~/bin/machands && chmod +x ~/bin/machands && ~/bin/machands check
```

Downloading with `curl` doesn't add the "downloaded from the internet" flag, so macOS won't block the
binary. To check the download, compare `shasum -a 256 ~/bin/machands` with `machands.sha256` on the
[release page](https://github.com/fitzyracing1/mac-hands/releases/latest).

If `~/bin` isn't on your `PATH`, run it as `~/bin/machands`, or add `export PATH="$HOME/bin:$PATH"` to `~/.zshrc`.

## The two permissions

macOS only lets a program control input and read the screen after you allow it:

| Permission | Needed for | System Settings > Privacy & Security > |
|---|---|---|
| **Accessibility** | `move`, `click`, `drag`, `scroll`, `type`, `key` | Accessibility |
| **Screen Recording** | `screenshot`, and window titles in `windows` | Screen & System Audio Recording |

**macOS gives these permissions to the app that launches the command, not to `machands` itself.** If you
run it from Terminal, you allow **Terminal**. If an assistant or agent runs it, you allow that agent's host
app. To find out which app that is, run:

```sh
machands check      # look at "permission_host_app"
machands request    # makes macOS show both prompts (add --open to jump to the Settings panes)
```

Turn the switch on for that app in both panes, then **quit and reopen that app**, because macOS only
re-reads these permissions when the app relaunches. Then run `machands check` again and both should be `true`.

Without Accessibility, macOS silently drops synthetic clicks and keystrokes, so `machands` refuses to send
them and exits with code 3. Without Screen Recording, macOS returns only the wallpaper, so `screenshot`
also exits 3 unless you pass `--force`.

## Usage

All coordinates are global screen **points** with the origin at the top-left of the main display, the same
space `machands cursor` reports. On a Retina screen, one point is two pixels.

```
machands check [--strict]                 permission status as JSON (--strict: exit 3 if any is missing)
machands request [--open]                 trigger the Accessibility + Screen Recording prompts
machands screenshot <path> [--max 1600] [--display N] [--cursor] [--no-meta]
machands map <ix> <iy> --meta <path>.json convert a screenshot pixel to screen points
machands displays                         displays, bounds in points, backing scale
machands cursor                           pointer position
machands move <x> <y>
machands click <x> <y> [--right] [--double] [--triple] [--middle]
machands down <x> <y> [--right]           press a mouse button (and `up <x> <y>` releases it)
machands drag <x1> <y1> <x2> <y2> [--steps 20] [--duration 0.3]
machands scroll <dx> <dy> [--lines]       pixels by default; +dy up, -dy down, +dx left
machands type "text" [--delay 10]         any Unicode; \n and \t become Return / Tab
machands key <chord> [<chord> ...]        cmd+shift+4, return, tab, esc, space, delete, up, ctrl+c ...
machands windows [--all]                  on-screen windows: app, pid, title, bounds
machands focus <AppName|bundle.id>        bring an app to the front (launches it if needed)
machands frontmost                        which app is in front
machands sleep <seconds>
machands --help | --version
```

Exit codes: `0` ok, `1` runtime failure, `2` usage error, `3` permission missing.

### Screenshots and coordinates

`screenshot` captures one display with ScreenCaptureKit, or `/usr/sbin/screencapture` as a fallback, and
shrinks it so the longest side is at most `--max` pixels (`--max 0` keeps full resolution). It prints the
mapping and writes the same JSON next to the image as `<path>.json`:

```json
{"ok":true,"path":"/tmp/s.png","display":0,"display_bounds_points":{"x":0,"y":0,"width":1512,"height":982},
 "backing_scale":2,"image_width":1600,"image_height":1039,"scale":1.058201,
 "points_per_pixel_x":0.945,"points_per_pixel_y":0.945140,
 "mapping":"screen_x = 0 + img_x * 0.945; screen_y = 0 + img_y * 0.94514"}
```

To click something you see at pixel (800, 400) in that image:

```sh
machands map 800 400 --meta /tmp/s.png.json   # {"ok":true,"x":756,"y":378,...}
machands click 756 378
```

### Keys

Modifiers are `cmd`, `shift`, `alt`/`opt`, `ctrl`, and `fn`. Named keys are `return`/`enter`, `tab`, `esc`,
`space`, `delete` (backspace), `forwarddelete`, `up`, `down`, `left`, `right`, `home`, `end`, `pageup`,
`pagedown`, `f1`–`f20`, and `capslock`. Letters, digits, and punctuation use the US keyboard layout.
For example: `machands key cmd+space`, `machands key cmd+tab`, `machands key cmd+shift+4`,
`machands key esc`, and `machands key cmd++` (zoom in).

`type` sends the text itself as Unicode, so it works with any keyboard layout and with emoji.

### Example: open Safari and search

```sh
machands focus Safari
machands key cmd+l
machands type "sideloadly apple id sign in error"
machands key return
machands sleep 2
machands screenshot /tmp/safari.png --max 1600
```

## Safety

- **It can do anything you can do with a mouse and keyboard**, including clicking "Delete", sending
  messages, and confirming purchases. Only give Accessibility and Screen Recording to apps you trust, and
  turn them off in System Settings when you're done.
- Screenshots can show passwords, messages, and anything else on screen. They're saved only where you
  tell `machands` to save them. Delete them when you're done.
- macOS still blocks synthetic input on some protected screens, like the password field of a login
  window, Secure Input fields such as Terminal password prompts, and some system dialogs. That's by design.
- To stop a runaway script, press **Ctrl+C** in the terminal running it, or turn off the host app's
  Accessibility permission, which takes effect immediately.
- `machands` does no networking, keeps no logs, and runs in the background with no window or menu bar icon.

## Build from source

```sh
swift build -c release --arch arm64 --arch x86_64
swift test
```

CI (GitHub Actions on `macos-latest`) runs the unit tests, builds the universal binary, smoke-tests it,
and publishes a release with `machands`, a `.tar.gz`, and SHA-256 sums for every `v*` tag.

## License

MIT
