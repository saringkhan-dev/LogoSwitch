<p align="center">
  <img src="icon/AppIcon.png" width="160" alt="LogoSwitch icon: a glowing white Apple logo on black">
</p>

<h1 align="center">LogoSwitch</h1>

<p align="center">
  Control the glowing Apple logo on your MacBook Pro, and the keyboard backlight, from the menu bar.
</p>

---

The MacBook Pro with PROLED XDR Display has an illuminated Apple logo on its lid. macOS gives you one
Terminal command to turn it off and nothing else. LogoSwitch puts a small Apple logo in your menu bar that
lets you dim it, switch it off and on, and make it pulse, without a password.

<p align="center">
  <img src="docs/menu.png" width="350" alt="The LogoSwitch menu: a logo brightness slider at 70%, Turn Logo Light Off, Auto, Logo Effect, a keyboard backlight slider, Keyboard Effect, Open at Login, Check for Updates and Quit">
</p>

## What it does

**Logo light**

- **Brightness slider**, calibrated so every step changes the light by the same amount.
- **On / off** in one click. No password.
- **Auto** hands the logo back to Apple's own behaviour, where it follows the screen brightness.
- **Effects:** Blink, Heartbeat, Breathe, Candle, SOS, and Follow Ambient Sound (uses the microphone).
- The menu bar icon gets fainter as the logo gets dimmer, and is struck through when the logo is off.

**Keyboard backlight**

- **Brightness slider.**
- **Effects:** Breathe, and Wave, which rolls the light between the Mac's two keyboard light zones.

**Floating video**

- **Float Safari Video** in the menu puts the video of Safari's front tab, a YouTube video
  for example, into Safari's own Picture in Picture: a small floating window with only the video, which stays on
  top and keeps playing while you work elsewhere. Choose it again to put the video back in the page.
- One-time setup: in Safari, Settings → Advanced → *Show features for web developers*, then Settings → Developer →
  *Allow JavaScript from Apple Events*. macOS also asks once whether LogoSwitch may control Safari.
- **F7 / F9 Go Back / Forward** (off until you tick it) makes F7 go back a page and F9 go forward again.
  - *Safari only, no extra permission.* Works in Safari's front tab, like its own back and forward buttons, and
    only while Safari is in front; in every other app the two keys still change track. macOS itself turns the two
    keys into F18 and F19 while Safari is in front, so LogoSwitch never sees any other key. A page that runs no
    script (the Start Page, a PDF) cannot be left this way.
  - *Every app, with Accessibility.* When you tick the option macOS offers to let LogoSwitch use Accessibility
    (System Settings → Privacy & Security → Accessibility). If you allow it, F7 and F9 type Command-[ and
    Command-] in whatever app is in front: Finder, Safari, Chrome, System Settings. The keys then no longer change
    track anywhere, and in a text editor those shortcuts change the indent instead. **Accessibility is a strong
    permission:** it lets an app press keys and click for you in any app. LogoSwitch only ever types those two
    shortcuts, but allow it only if you trust where your copy came from. From 1.0.6 on an update keeps the
    permission. Coming from 1.0.5 or older, or if it is ever lost, remove LogoSwitch from the Accessibility
    list and add it again. The menu item reads
    "… in Safari" whenever the permission is not in force, and *Use F7 / F9 in Every App…* below it opens the
    Accessibility list.
  - It is the media function of the keys that changes. With *Use F1, F2, etc. keys as standard function keys* on,
    plain F7 and F9 are left alone and fn-F7 / fn-F9 go back and forward. On other keyboards the previous / next
    track keys do the same.
  - While the keys are changed, a real F18 or F19 key (extended keyboards) goes back and forward too, instead of
    what you bound to it.
  - Keyboard layouts with no Command-[ key (German, French) get Safari only, even with Accessibility.
  - Key remaps of your own (`hidutil`) are kept, per keyboard.
  - If LogoSwitch is ever killed while the keys are remapped and they stay dead, run
    `/Applications/LogoSwitch.app/Contents/MacOS/LogoSwitch --page-keys off`, or log out.
- **Know what that setting does before turning it on.** It lets every app you have allowed to control Safari
  run scripts inside your open pages, signed-in ones included, not only LogoSwitch. If you would rather leave it
  off, Safari does the same by itself: right-click the speaker icon in the address bar and choose
  *Enter Picture in Picture*.

**App**

- Open at Login.
- Check for Updates, with one-click install.

## Requirements

- A MacBook Pro with PROLED XDR Display (the model with the illuminated logo).
- macOS 14 or later, Apple silicon.

LogoSwitch has been built and tested on one machine: a MacBook Pro with M5 Pro (`Mac17,12`) running
macOS 27.2. On a Mac without the illuminated logo the logo controls are disabled; the keyboard controls may
still work, but that is untested.

## Install

Paste this into Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/saringkhan-dev/LogoSwitch/main/install.sh | sh
```

It downloads the latest release, puts `LogoSwitch.app` in `/Applications`, and opens it. Read
[`install.sh`](install.sh) first if you like; it is 20 lines.

<details>
<summary>Manual install</summary>

Download `LogoSwitch.zip` from the [latest release](https://github.com/saringkhan-dev/LogoSwitch/releases/latest),
unzip it, and move `LogoSwitch.app` to `/Applications`.

LogoSwitch is not notarized by Apple (see [Caveats](#caveats)), so macOS will refuse to open a copy
downloaded through a browser. Clear the download flag once, then open it:

```sh
xattr -dr com.apple.quarantine /Applications/LogoSwitch.app
```

</details>

## Updating

Choose **Check for Updates…** in the menu. LogoSwitch also checks once at launch; if a newer release exists
the menu item becomes **Install Update**. Installing runs the same `install.sh` as above and restarts the app.

## Uninstall

1. Choose **Auto (Follow Screen Brightness)** so the logo goes back to Apple's behaviour.
2. Quit LogoSwitch and delete `/Applications/LogoSwitch.app`.
3. Optionally remove its settings: `defaults delete io.github.saringkhan-dev.logoswitch`

## How it works

macOS keeps a curve for the logo that maps screen brightness to logo brightness. LogoSwitch replaces that
curve with a flat one at the level you pick (or with Apple's original curve for **Auto**), through the
private `CoreBrightness` framework. macOS only recomputes the logo when the screen brightness is set, so
LogoSwitch then sets the screen to the brightness it already has, which is invisible.

The keyboard backlight goes through `KeyboardBrightnessClient` in the same framework. This Mac reports two
separately driven zones there: the keys, and a second light the system calls `mesa` (Apple's name for the
Touch ID sensor). All keys share one circuit, so a wave cannot travel across the keys themselves.

Effects are a 20 Hz timer that computes a brightness from the time and writes it.

## Caveats

- **Private APIs.** None of this is supported by Apple. A macOS update can break any part of it.
- **Calibrated on one Mac.** The slider range and Apple's default curve are numbers measured on a single
  machine. On another model the slider may have dead zones at the ends.
- **Dark rooms cap the logo.** When the ambient light sensor reads darkness, macOS itself limits the logo to
  about a third of its full output, whatever the screen brightness. In the dark the upper part of the slider
  therefore changes nothing. Measured on one Mac: everything above roughly 20% looked the same.
- **The LED is slow.** The logo takes about half a second to follow a change, and that cannot be shortened.
  Effects are paced for it, and Follow Ambient Sound lags the sound by about that much.
- **Effects touch the screen brightness.** While a logo effect runs, LogoSwitch re-applies the current
  screen brightness about 20 times a second. If a brightness key press seems to be ignored, stop the effect.
- **Not notarized.** The app is signed with a self-signed certificate (the same one for every release, so
  macOS keeps its permissions across updates), not with an Apple Developer ID. A copy you build yourself is
  ad-hoc signed and is a new app to macOS after every build. The install script
  works because `curl` does not flag its downloads; you are trusting this repository instead of Apple's check.
- **Apple's off switch wins.** If the logo was turned off with Apple's Terminal command
  (`LEBacklightMode`), LogoSwitch shows **Turn Logo Light On (asks for password)** and needs an
  administrator password that one time.
- **Other logo apps.** Running another app that controls the logo at the same time makes them overwrite
  each other.
- **Bright rooms.** macOS may keep the keyboard backlight off in bright light, which hides keyboard effects.

## Privacy

- **Follow Ambient Sound** uses the microphone only to measure loudness. Nothing is recorded, stored or sent.
  macOS asks for permission the first time and shows its orange indicator while the effect runs.
- **Float Safari Video** sends Safari one instruction: float the largest video of the front tab. It reads
  nothing else from the page.
- **Update checks** make one request to `api.github.com` at launch and when you choose Check for Updates.
- There is no analytics and no other network use.

## Command line

The app binary doubles as a small CLI:

```sh
/Applications/LogoSwitch.app/Contents/MacOS/LogoSwitch --set 50       # logo at 50%
/Applications/LogoSwitch.app/Contents/MacOS/LogoSwitch --set 0        # logo off
/Applications/LogoSwitch.app/Contents/MacOS/LogoSwitch --set toggle   # off, or back to the last level
/Applications/LogoSwitch.app/Contents/MacOS/LogoSwitch --set auto     # Apple's own behaviour
/Applications/LogoSwitch.app/Contents/MacOS/LogoSwitch --keyboard 0.3 # keyboard backlight at 30%
```

## Build from source

Needs the Xcode Command Line Tools (`xcode-select --install`). There are no dependencies; the whole app is
[`main.swift`](main.swift).

```sh
git clone https://github.com/saringkhan-dev/LogoSwitch.git
cd LogoSwitch
./build.sh
open LogoSwitch.app
```

To publish a release (maintainers, needs the GitHub CLI): `./release.sh 1.0.1`

## Disclaimer

LogoSwitch is an independent project and is not affiliated with, endorsed by, or sponsored by Apple Inc.
Apple, the Apple logo, Mac, MacBook Pro and macOS are trademarks of Apple Inc. Use it at your own risk.

## License

[MIT](LICENSE)
