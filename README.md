# Pedal Editor by Mr.Tee

**A good-looking editor for the M-VAVE Tank Pro, on its original firmware.**

![A Tank Pro on an orange 3D-printed stand, next to a MacBook running the editor](docs/tank-pro-and-editor.jpg)

This project is for everyone with a Tank Pro who wants to keep the original firmware and still use a beautiful editor. Nothing is installed on your pedal: you connect it with a USB cable, or over Bluetooth on an iPhone or iPad, and the editor reads and changes your presets.

> This is an unofficial hobby project. It is not made, supported or approved by M-VAVE. Use it at your own risk, and make a full backup first (**Manage** in the menu).

The Mac app is a native app since version 1.0. There is also an app for iPhone and iPad, which you build yourself with Xcode for now, and a version that runs in your browser.

## What it does

- **Sound:** your signal chain as a pedalboard. Drag pedals into another order, pick models and turn the knobs, and hear every change right away.
- **Presets:** search, rename, copy and swap all 120 presets, compare with the saved version, undo, and go back to the previous version after saving.
- **Only the pedals you use:** add pedals with **Add pedal** above the pedalboard and hide them with the cross. The editor remembers this for each preset. In the browser version, this has its own **Pedals** page.
- **Captures and IRs:** load your own NAM A2 captures and WAV impulse responses.
- **Drums, looper and tuner** on your screen.
- **Controls:** set up the footswitches, knobs and expression pedal.
- **MIDI:** choose what MIDI controllers do, on the pedal or on your computer.
- **Stage:** a large view of the four presets in a bank.
- **Backups:** save all presets, or a single one, to a file and restore them.
- **English and Dutch**, and [more languages with your help](#add-your-language).

![The Sound page with the pedalboard and the amp knobs](docs/sound.png)

| Controls | Stage |
|---|---|
| ![Settings for footswitches, knobs and expression pedal](docs/feet.png) | ![Large view of the four presets in a bank](docs/stage.png) |

## Which firmware

| Pedal firmware | What works |
|---|---|
| 40 | Everything |
| 38 | Editing and saving presets. Loading your own files, drum volume and tempo, and MIDI settings on the pedal need 40 |
| Other versions | Viewing only |

The editor does not update your firmware. For that, use the [software from M-VAVE](https://www.m-vave.com/download).

### What has been tested

The editor is used on a real Tank Pro with firmware 40, on a Mac and on an iPhone, there both over Bluetooth and with a USB-C cable. These parts have only been tested with a simulated pedal so far:

- firmware 38
- an external MIDI controller connected to the computer
- the app on an iPad

The Intel version of the Mac app has been built, but not yet been used on an Intel Mac.

A backup holds your presets. It does not hold the captures and IRs stored on the pedal. Did you try one of these, or use another system? Please share your experience in an [issue](../../issues).

## Get started

### As a Mac app

You need macOS 13 or newer, on a Mac with Apple silicon or Intel.

1. Download the `.dmg` file from the [latest release](../../releases/latest) and open it.
2. Drag **Pedal Editor by Mr.Tee** to the Applications folder.
3. Open the app. The first time, macOS says it cannot check the app, because it is not notarized by Apple. Close that message.
4. Go to **System Settings > Privacy & Security**, scroll down to the message about Pedal Editor and click **Open Anyway**. You only need to do this once.
5. Connect the pedal with a USB cable, turn it on, close M-EFCS and click **Connect**.

Only do this with a download from this page. If you prefer to build the app yourself, see [For developers](#for-developers).

Coming from 0.25? Quit it first, then let the new app replace it. Your visible pedals, language and MIDI controller links are taken over. Backups made with 0.25 still work.

### On your iPhone or iPad

You need iOS or iPadOS 16 or newer, and a Mac with Xcode. The app is not in the App Store yet, so you put it on your device yourself. A free Apple account is enough; the app then works for seven days, after which you run it again.

1. Download this project and open `native/ios/PedalEditor.xcodeproj` in Xcode.
2. Choose your own team under **Signing & Capabilities**. If Xcode asks for it, change the bundle identifier into one of your own.
3. Connect your device, select it at the top and press Run.
4. Connect the pedal with a USB-C cable, or press and hold HOME on the pedal until its light flashes for Bluetooth. Close M-EFCS and tap **Connect**.

### In your browser

1. Download [tank-pro-editor.html](editor/tank-pro-editor.html) with the download button on that page.
2. Connect the pedal with a USB cable, turn it on, and close M-EFCS.
3. Open the file in Chrome or Edge, click **Connect** and allow MIDI devices.

No pedal at hand? Click **Sample data** to look around.

## Add your language

Is your language missing? You can add it without programming, because all texts are in one file per language:

1. Copy [`editor/lang/en.json`](editor/lang/en.json) and name it after your language code, such as `de.json`, `fr.json` or `pt.json`.
2. Translate the text to the right of each colon. Keep the names on the left, and keep placeholders such as `{0}`.
3. Set `"html"` to your language code and `"language"` to the name of your language, such as `Deutsch`.
4. Send it as a pull request, or attach the file to an [issue](../../issues).

Texts you leave out stay in English. Your language appears by itself in both versions after the next build. Improvements to the existing translations are welcome too.

## The desk stand

The orange stand in the photo is my own design. It tilts the Tank Pro towards you, so the screen and knobs are easy to see and reach on a desk.

**[Download the STL](stand/Desk-Tank-Pro-stand.stl)** and print it yourself. It measures about 272 × 158 × 75 mm, so check that it fits your printer.

## For developers

The apps for Mac, iPhone and iPad are written in Swift and SwiftUI and talk to the pedal through CoreMIDI, or CoreBluetooth on an iPhone or iPad. The browser version is one HTML page without dependencies. Both share the model list, drawings and texts in `editor/`.

| Path | Contents |
|---|---|
| `native/` | The apps for Mac, iPhone and iPad, with their own [README](native/README.md) |
| `editor/app.js`, `cat.js`, `shell.html` | The browser version, the model list and the page |
| `editor/units.py` | Drawings of the pedals, amp and cabinet |
| `editor/lang/` | Texts per language |
| `editor/mac/` | The earlier Mac app (0.25), a window around the browser version |
| `editor/tests/` | Tests with a simulated pedal |
| `.github/workflows/mac-app.yml` | Builds the Mac download on GitHub |

After a change, rebuild the page with Python 3. This also updates the copies in `editor/mac`:

```bash
python3 editor/build.py
```

Then take the model list, drawings and texts over into the Mac app:

```bash
pip install fonttools brotli
python3 native/tools/generate.py editor
```

Build the Mac app on a Mac with Xcode. This first compares its core with the browser version, using a simulated pedal. The app appears in `native`:

```bash
bash native/build.sh
```

Run the tests of the browser version with Node.js. No real pedal is involved:

```bash
npm install --no-save playwright
npx playwright install chromium
node editor/tests/test.js
```

## Thanks

- **[UltraRig](https://github.com/manuaguirre9/ultrarig)** by Manuel, a wonderful project with custom firmware and its own software for several M-VAVE pedals, and an inspiration for this editor. If you want to go beyond the original firmware, have a look there and at [ultrarig.app](https://ultrarig.app). At the time of writing (December 2026) the Tank Pro is not on its list of supported pedals yet, so check that list first. This project is separate from UltraRig and contains none of its code or artwork.
- **[mvave-re](https://github.com/unlikelytheorist/mvave-re)** and **[openvave](https://github.com/Hector0122/openvave)**, for working out how the pedal communicates.
- The makers of the Geist and Londrina Solid fonts.

## License

The editor and the stand are available under the [MIT License](LICENSE). Parts made by others are listed in the [third-party notices](THIRD-PARTY-NOTICES.md).
