# Papel

Papel is a Mac menu bar app that adjusts display colors, brightness and paper texture on a schedule or by hand.

[Compare the simulated screenshots](https://www.danielpradilla.info/projects/papel/) · [Build and run](#build-and-run)

![Simulated Paper mode: the Papel controls beside an illustrated journal about Lake Geneva](site/images/paper.jpg)

## Build and run

You need macOS 14 or later and a current version of Xcode or the Command Line Tools for Xcode. If you don't have the command line tools, run `xcode-select --install` first.

```sh
git clone https://github.com/danielpradilla/papel.git
cd papel
make check
open Papel.app
```

`make check` builds the app for your Mac, verifies its local signature and runs the tests. This is a source release, not a notarized installer.

Click the paper icon in the menu bar to open the controls. Papel has no Dock icon. Choose **Quit Papel** to restore the previous display settings.

## Using Papel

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
