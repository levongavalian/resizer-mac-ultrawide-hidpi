<p align="center"><img src="docs/banner.png" alt="Resizer – sharp HiDPI scaling for ultrawide monitors on Mac" width="100%"></p>

# Resizer: HiDPI scaling for ultrawide monitors on Mac

**Resizer is a free, open-source menu bar app that lets you use any resolution, with sharp Retina (HiDPI)
text, on monitors where macOS won't offer it.** It's built for super-ultrawide screens like the
**Samsung Odyssey Neo G9 57"** (7680×2160, "dual 4K / DUHD"). On those, macOS usually lets you choose only
between tiny text at 7680×2160 and huge UI at 3840×1080 HiDPI, with nothing in between.

Resizer lets you run **5120×1440 HiDPI**, **5760×1620 HiDPI**, **6400×1800 HiDPI**, or any size you type,
on Apple Silicon (M1, M2, M3, M4) and Intel Macs.

**[⬇ Download the latest release](../../releases/latest)** ([direct link](../../raw/main/download/Resizer-1.1.dmg.zip)) · macOS 11 Big Sur or later · Apple Silicon & Intel

---

## The problem

When you connect a 57" Samsung Odyssey Neo G9 (G95NC / S57CG95) to a Mac, System Settings → Displays
offers:

- **7680×2160:** full resolution, but text and menus are tiny.
- **3840×1080 HiDPI:** sharp, but everything is enormous, about the size of a 1080p screen.
- **5120×1440 and similar:** a comfortable size, but "low resolution", with **blurry, fuzzy text**.

The size most people want, sharp text at about **5120×1440**, isn't there. HiDPI renders at twice the size
in each direction, so 5120×1440 HiDPI needs a 10240×2880 canvas, and macOS won't offer that for a real
display. The same thing happens on other ultrawide monitors (Samsung Odyssey G9 49" at 5120×1440, Dell
U4919DW, LG 45"/49" ultrawides, 5K2K 40" panels) and on many 1440p and 4K monitors that get no HiDPI
"looks like" options at all.

## How Resizer fixes it

Resizer creates a **virtual display** with exactly the HiDPI mode you choose, then **mirrors** your
monitor onto it. macOS draws the desktop at that size, at 2× for sharp text, and scales it to fit your
panel. This is the same "virtual screen + mirror" technique people use BetterDisplay for, in a small
free app.

## Features

- 🖥 **Custom HiDPI resolutions** shaped to your monitor. On a 57" ultrawide you get 3840×1080,
  4480×1260, 5120×1440, 5760×1620, 6400×1800 and 7680×2160. **Other Size…** takes any width and height.
- 🔍 **Hidden resolutions:** shows the modes your display supports that System Settings hides.
- 💾 **Remembers each monitor's size** and re-applies it when Resizer starts and when the monitor is
  plugged back in or wakes up.
- 🚀 **Open at Login** (macOS 13+).
- ↩️ **Back to Normal** in one click. Quitting Resizer always restores your normal display setup.
- Tiny, native Objective-C. No background services, no kernel extensions, no SIP changes.

## Install

1. Download `Resizer-<version>.dmg.zip` from **[Releases](../../releases/latest)**, unzip it and open the
   DMG.
2. Drag **Resizer** into **Applications** and open it.
3. The first time, macOS says *"Apple could not verify 'Resizer'…"*. That's because the app isn't signed
   with a paid Apple Developer ID. Click **Done**, go to **System Settings → Privacy & Security**, scroll
   down and click **Open Anyway**.
   - If macOS says the app is *"damaged"*, run this in Terminal and open it again:
     `xattr -cr /Applications/Resizer.app`

Resizer lives in the **menu bar** (the display icon), not in the Dock.

### Or build it yourself

You need the Xcode Command Line Tools (`xcode-select --install`). Then:

```sh
git clone https://github.com/levongavalian/resizer-mac-ultrawide-hidpi.git
cd resizer-mac-ultrawide-hidpi
sh install.sh          # builds Resizer.app, installs it into /Applications and opens it
```

`sh scripts/make-dmg.sh` builds a DMG instead.

## Use

Click the display icon in the menu bar. For each screen:

| Menu item | What it does |
|---|---|
| Resolutions list | Switches to a mode macOS offers. ✓ marks the current one. |
| **More Resolutions** | Modes your display supports that System Settings hides. |
| **Custom Resolution →** a size | Renders the desktop at that size, using a virtual display. |
| **Sharp Text (HiDPI)** | Renders custom sizes at 2× (on by default). Turn off for a lighter GPU load. |
| **Other Size…** | Any width × height. |
| **Back to Normal** | Ends the custom resolution. |

**Suggested sizes for the Samsung Odyssey Neo G9 57":**
5120×1440 HiDPI (comfortable, a lot like a 49" G9), 5760×1620 HiDPI, or 6400×1800 HiDPI (more space).

## Good to know

- While a custom resolution is on, your screen is a mirror of the virtual display. HDR isn't passed
  through, and some DRM-protected video (for example Netflix in Safari) may refuse to play.
- Very large HiDPI canvases (12800×3600 for 6400×1800 HiDPI) work the GPU harder. Base M1/M2 chips may
  reject the biggest sizes. Pick a smaller one or turn off Sharp Text.
- Custom resolutions use macOS's private `CGVirtualDisplay` API, so a future macOS update could change
  how they behave. Normal and hidden modes use public APIs only.
- Resizer can't raise your cable's or Mac's maximum signal. If macOS shows less than 7680×2160 for your
  57" monitor, check the cable (HDMI 2.1 or DisplayPort 2.1) and your Mac's display support first.

**Uninstall:** quit Resizer and drag it to the Trash, or run `sh uninstall.sh` from this repo.

## Status

Version 1.1 is new. If it works or doesn't on your setup, please
**[open an issue](../../issues)** with your Mac model, macOS version, monitor and cable.
Reports from 57" G9, 49" G9 and other ultrawide owners are especially welcome.

## Credits & alternatives

The virtual-display-and-mirror technique was popularised by
[BetterDummy](https://github.com/waydabber/BetterDummy) and its successor
[BetterDisplay](https://github.com/waydabber/BetterDisplay), a much more complete (paid Pro) display
manager. Resizer is a minimal, free take that does just this one job.

## License

[MIT](LICENSE)

---

<sub>Keywords: Samsung Odyssey Neo G9 57 Mac HiDPI · 7680x2160 macOS scaling · 5120x1440 HiDPI Mac ·
ultrawide blurry text MacBook · Mac external monitor text too small · macOS scaled resolution missing ·
"looks like" resolution ultrawide · dual UHD monitor Mac · super ultrawide Retina scaling · Apple Silicon
M1 M2 M3 M4 ultrawide resolution · custom resolution macOS · BetterDisplay alternative free · virtual
display mirror HiDPI · Odyssey G9 49 Mac blurry · Dell U4919DW Mac blurry text</sub>
