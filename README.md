# Glide

Windows-style three-finger swipe between the windows on your current workspace, for Omarchy.

Put three fingers on the touchpad and slide left or right. A row of live window previews appears as soon as you start moving, the highlight follows your fingers one window at a time, and lifting your fingers focuses the highlighted window.

- **Follows your fingers.** Hyprland's own gesture actions only fire after you lift your fingers. This plugin reads the touchpad directly, so the highlight moves while you slide.
- **Spatial order.** By default windows are shown left to right as they sit on screen and the highlight stops at the ends, so swiping right never lands on a window to the left. Order and wrapping can be changed in the settings.
- **Live previews.** Windows that are off screen (for example scrolled away on the scrolling layout) get no frames from Hyprland, so their tile shows the last frame the switcher saw, or the app icon.
- **Optional Alt+Tab** with the same previews, most recently used first, released on Alt (see below).
- Click a preview or press Enter to pick it now. Escape or a click outside cancels.

Only three-finger horizontal swipes are taken. Vertical three-finger swipes and every other gesture are left to Hyprland.

## Requirements

- Omarchy with the Quickshell-based Omarchy shell and Hyprland's Lua config (tested on Omarchy 4.5.0rc1, Hyprland 0.56)
- A touchpad

## Install

```bash
omarchy plugin add https://github.com/vekhyat/omarchy-glide --enable
```

That is the only command. **Glide Settings** opens by itself a moment later and lists anything still missing, each with a one-click fix:

- **Touchpad access.** Glide reads swipes straight from the touchpad with `libinput debug-events`. *Set up* asks for your password once, installs `libinput-tools` if it is missing, and adds a udev rule (`/etc/udev/rules.d/70-glide-touchpad.rules`) that lets the user at the seat read touchpads, the way systemd already does for joysticks. Unlike joining the `input` group, it covers no other input device (no keyboards) and needs no log out.
- **Gesture conflict.** If one of your own Hyprland gestures in `~/.config/hypr/*.lua` also uses a three-finger horizontal swipe, both would react. *Turn it off* comments that line out (keeping a `.bak.glide` copy) and reloads Hyprland. Omarchy ships those lines commented out, so a stock install has none.
- **Alt+Tab** (optional, in the Alt+Tab section). Turning on *Use Glide for Alt+Tab* adds the lines below to `~/.config/hypr/bindings.lua`, after a backup; turning it off takes them out again and Alt+Tab is Omarchy's own.

Glide Settings is also in the app launcher, any time.

## Alt+Tab with previews (optional)

The plugin registers three Hyprland global shortcuts and binds no keys on its own: `glide:next`, `glide:prev` and `glide:pick`. To use them, add these lines to `~/.config/hypr/bindings.lua` (*Use Glide for Alt+Tab* in Glide Settings adds them for you):

```lua
-- Alt+Tab opens the window switcher (io.github.vekhyat.glide).
hl.unbind("ALT + TAB")
hl.unbind("ALT + SHIFT + TAB")
o.bind("ALT + TAB", "Window switcher: next", hl.dsp.global("glide:next"), { repeating = true })
o.bind("ALT + SHIFT + TAB", "Window switcher: previous", hl.dsp.global("glide:prev"), { repeating = true })
-- Letting go of Alt (keycodes 64/108) picks.
hl.on("input.keyboard.key", function(keycode, _, pressed)
  if pressed == 0 and (keycode == 64 or keycode == 108) then
    hl.dispatch(hl.dsp.global("glide:pick"))
  end
end)
```

A key hook picks rather than an `Alt_L` release bind, which Hyprland drops when Alt comes up before Tab, as it often does in a quick tap. Whether previews show everywhere or only over full screen apps, the order, which workspaces, and the hold before previews appear are settings (below).

Run `hyprctl reload` afterwards. Hold Alt, tap Tab to move, release Alt to switch.

## Settings

Open **Glide Settings** from the app launcher (the plugin adds that entry itself, as `~/.local/share/applications/io.github.vekhyat.glide.desktop`; delete it if you remove the plugin), or from a terminal:

```bash
omarchy-shell shell toggle io.github.vekhyat.glide
```

To open it with a key, add a line like this to `~/.config/hypr/bindings.lua`. `SUPER + CTRL + ALT + J` is free on a stock Omarchy; check yours with `omarchy menu keybindings --print` first:

```lua
o.bind("SUPER + CTRL + ALT + J", "Glide settings", { panel = "io.github.vekhyat.glide" })
```

Changes apply as you make them:

| Setting | Default | What it does |
| --- | --- | --- |
| Switch windows with a swipe | on | Turns the touchpad reader on or off. Shows whether the touchpad is being read, and why not if it isn't. |
| Fingers | 3 | Three- or four-finger swipe |
| Finger travel per window | 105 | Libinput units per window step (a full slide is about 400). Lower is faster. |
| Reverse direction | off | Swipe right to move the highlight left |
| Order | On screen | Which window a swipe moves to: left to right on screen, most recently used first, or both (previews in screen order, steps most recent first) |
| Wrap around at the ends | off | Off: the highlight stops at the first and last window |
| Preview height | 170 | Preview height of a window as tall as the screen, in pixels. Every preview uses the same scale, so smaller windows show smaller |
| Alt+Tab: Show previews | Always | Full screen only: elsewhere Alt+Tab cycles windows as stock Omarchy does |
| Alt+Tab: Order | Recent | Or left to right as the windows sit, or both (previews in screen order, steps most recent first) |
| Alt+Tab: Windows from | This workspace | Or every workspace; tiles then show their workspace |
| Alt+Tab: Previews appear after | 140 ms | How long Alt is held before previews show. A quicker tap just swaps to the last window. |

The *Use Glide for Alt+Tab* switch shows whether your `bindings.lua` has the Alt+Tab lines, and adds or removes them for you.

Settings are saved in this plugin's entry in `~/.config/omarchy/shell.json`.

## Remove

```bash
omarchy plugin remove io.github.vekhyat.glide
```

First turn off *Use Glide for Alt+Tab* in Glide Settings, or delete the Alt+Tab lines from `~/.config/hypr/bindings.lua` and run `hyprctl reload`, to get Omarchy's default Alt+Tab back. Also delete the launcher entry and, if you used *Set up* for touchpad access, the udev rule:

```bash
rm ~/.local/share/applications/io.github.vekhyat.glide.desktop
sudo rm /etc/udev/rules.d/70-glide-touchpad.rules
```

## How it works

The plugin is a shell service. It runs `libinput debug-events` for the touchpad, keeps only swipe events, and follows the three-finger horizontal ones as the fingers move. When it opens, it reads the windows on the focused workspace with `hyprctl clients -j`, shows a `ScreencopyView` preview for each, and on pick sends Hyprland a focus and raise for the chosen window.

## License

MIT. See [LICENSE](LICENSE).
