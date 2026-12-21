# GlassKit 27

A **Liquid Glass** look for jailbroken iPhones on **iOS 15.0 – 17.3.1**
(Dopamine rootless and Dopamine roothide), modelled on iOS 27's Liquid Glass and its
customisation options.

GlassKit 27 is an independent project. It is not made by or affiliated with Apple, and it
contains no Apple artwork: icons are restyled from the apps' own icons, on your phone.

## What it does

### Glass panels, with the iOS 27 Liquid Glass slider
SpringBoard's frosted panels get a glass edge that catches the light (brighter at the top
left), a soft sheen at the top and an adjustable tint:

- Dock
- Folders
- Control Center modules
- Notifications and banners (Lock Screen, Notification Center)
- Widgets (Home Screen and Today view) and the App Library's category boxes
- Menus and quick actions (long-press on an icon)
- Other panels
- Optional: rounded menus, alerts and pop-ups **inside apps**

**Round Control Center modules** (on by default), like iOS 26/27: buttons become circles,
sliders and wide modules capsules (also expanded), big tiles rounded squares. Only the
module outlines are rounded, never a slider's fill. Turning it off takes effect after a
respring. Turn off similar options in other tweaks (for example Orbit's round modules),
or they conflict.

**Liquid Glass** slider, like iOS 27's Settings → Appearance → Liquid Glass:
- left = **More Clear**: the system blur is drawn lighter, so more of the wallpaper shows
- middle = **Default**
- right = **More Tinted**: a frosted light (or dark, in Dark Mode) layer is added

**Widgets Page Blur** and **App Library Blur** sliders set how strongly the wallpaper
is blurred behind those two pages (right = iOS's normal blur).

The **Highlights** slider sets how strong the glass edges and sheen are.

### Every app icon, in iOS 27's icon styles

![Icon styles on sample icons](docs/icon-styles.png)
Every icon is restyled, including App Store apps, like Home Screen → Customize on iOS 26/27:

| Style | Result |
|---|---|
| Default | the original icon with a glass edge and sheen |
| Dark | dark glass background, the symbol keeps its colour (a white symbol on green becomes a green symbol) |
| Clear (Light / Dark) | white symbol on see-through glass |
| Tinted (Light / Dark) | the symbol in your tint colour, any colour you pick with the colour picker |

GlassKit 27 finds each icon's background colour and separates the symbol from it. That works
best on flat icons, which most are. Photo-like icons are kept whole and dimmed (Dark) or
turned into a light silhouette (Clear, Tinted).

## Settings

Settings → **GlassKit 27**. Glass changes show right away. Icon changes need a **respring**:
tap **Respring** at the top right. Changes to "Apps" apply when you reopen an app.

## Install

**Coming from Lucent?** Lucent was this tweak's name before 1.1.0. Installing GlassKit 27
removes the old Lucent package, and your settings are copied over the first time it runs.

Add the Sileo source **https://stefanncm.github.io/glasskit27/** and install GlassKit 27, or
download the package from the [latest release](https://github.com/stefanncm/glasskit27/releases/tag/latest):

| Jailbreak | File |
|---|---|
| Dopamine (rootless) | `GlassKit27_<version>_rootless_iphoneos-arm64.deb` |
| Dopamine roothide | `GlassKit27_<version>_roothide_iphoneos-arm64e.deb` |

Only install packages built on macOS (the release and the Sileo source are). SpringBoard
is arm64e on A12 and newer, and iOS only loads arm64e code built with Xcode. A package
built on Linux will not load there.

## Limits

- This is a look-alike, not iOS 27's renderer. Real Liquid Glass bends the content behind
  it like a lens. iOS 15 – 17 can't do that in real time, so GlassKit 27 draws glass edges,
  sheen and tint over the system blur.
- Layouts don't change: no floating tab bars or new app designs inside apps, and no new
  Lock Screen clock.
- Icon styles are applied where SpringBoard draws Home Screen icons. Some other places
  (Spotlight, notification icons, App Library) may still show original icons.
- Live icons (Clock hands, Calendar date) keep working, with the restyled background.

## Build

```
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless   # Theos
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide   # roothide/theos
```

on macOS with Xcode, or push to GitHub: the included workflow builds both on macOS and
publishes the release and the Sileo source (GitHub Pages must serve the `gh-pages` branch).

`tools/preview_icons.py` tests the icon styler (`LGIconStyler.c`) on a desktop:

```
gcc -O2 -shared -fPIC -o liblg.so LGIconStyler.c -lm
python3 tools/preview_icons.py ./liblg.so preview.png   # needs skia-python and numpy
```
