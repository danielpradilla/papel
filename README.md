# Papel

Papel is a Mac menu bar app that adjusts display colors, brightness and paper texture on a schedule or by hand.

[Download for Mac](https://github.com/danielpradilla/papel/releases/latest/download/Papel.dmg) · [Compare the simulated screenshots](https://www.danielpradilla.info/projects/papel/) · [Build from source](#build-and-run)

## Install on macOS 14 or later

The same download works on Apple Silicon and Intel Macs. You don't need Xcode to install it.

1. Open `Papel.dmg` and drag **Papel** to **Applications**.
2. Eject the disk image, then open **Papel** from **Applications**.
3. Click the paper icon in the menu bar. Papel has no Dock icon.

**First launch:** This build has a local signature, not an Apple Developer ID signature, and Apple has not notarized it. If macOS blocks the first launch, verify that you downloaded it from [Papel’s GitHub Releases](https://github.com/danielpradilla/papel/releases). If you trust the download, follow [Apple’s instructions](https://support.apple.com/en-us/102445) for **System Settings → Privacy & Security → Open Anyway**. Do not ignore a malware or damaged-app alert.

![Simulated Paper mode: the Papel controls beside an illustrated journal about Lake Geneva](site/images/paper.jpg)

## Build and run

You need macOS 14 or later and a current version of Xcode or the Command Line Tools for Xcode. If you don't have the command line tools, run `xcode-select --install` first.

```sh
git clone https://github.com/danielpradilla/papel.git
cd papel
make check
open Papel.app
```

`make check` builds the app for your Mac, verifies its local signature and runs the tests. To package both architectures in `Papel.dmg`, run `make dmg` with a macOS SDK that supports both targets.

## Using Papel

Choose **Quit Papel** from the menu bar to restore the previous display settings.

- Choose **Paper**, **Color**, **Grayscale**, **Sunset**, **Amber**, **Ember** or **Red**. Each mode remembers its own adjustments. **Matte** softens the image and **Paper grain** adds texture.
- Right-click the menu bar icon to turn Papel on or off. Scroll over it to adjust the intensity of all effects at once.
- Press **Control + Option + Command + P** to toggle Papel. Hold **Control + Option + Command + O** to see the original colors until you release the keys.
- Turn on **Daily schedule** and click **Edit schedule** to set the times. For sunrise and sunset, Papel calculates the times locally from a saved location.

## Simulated screenshots

The images pair Papel’s controls with an illustrated desktop. They approximate the filters. The result on your Mac will depend on the display and its color settings.

| Amber | Grayscale |
| --- | --- |
| ![Amber simulation with a warm orange tint](site/images/amber.jpg) | ![Grayscale simulation of the same desktop without color](site/images/grayscale.jpg) |

## Display compatibility

Brightness changes in software, not at the backlight. Saturation applies to all displays and uses the macOS accessibility color filter. Papel also uses an undocumented interface to detect Night Shift. A macOS update could affect either feature.

If the colors look different from the previews, check whether Night Shift or another display filter is active. Their effects can combine with Papel’s.
