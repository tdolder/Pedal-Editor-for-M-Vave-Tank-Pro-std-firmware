# Pedal Editor by Mr.Tee for the Mac

The editor as a native app in SwiftUI: reading presets, switching, dials, pedals on and off, models, order, name, undo, compare, saving with a backup, drums, looper, tuner, stage, footswitches, knobs and expression pedal, MIDI controllers on the pedal and on the computer, own captures and IRs, copying and swapping presets, preset files and backups.

- `TankCore`: messages, presets, model list, texts and drawings. No screens and nothing Apple-only, so it can be reused on iPad and iPhone.
- `TankMIDI`: the USB connection through CoreMIDI.
- `TankUI`: the screens in SwiftUI, without anything Mac-only.
- `PedalEditorNative`: the Mac app around it.
- `TankSim`, `CoreCheck`, `MIDICheck`, `Pictures`: a simulated pedal, the checks against editor 0.25, and pictures of every screen.

Changes go through `Change`. Drums, looper and tuner also use plain MIDI controllers (`Control`). Every message is also checked just before it is sent, against the list in `Outgoing`; anything else is refused. Writing works only on firmware 38 and 40; own models, own controllers and the drums' own volume and tempo only on 40.

`./build.sh` checks the core and builds the app. `swift run MIDICheck` reads a simulated pedal through CoreMIDI. `swift run Pictures <folder>` draws the screens; no real device is touched.
`tools/generate.py` takes over the model list, drawings, texts and fonts from the browser editor in `../editor`; `tools/fixtures.js` renews the comparison data.

## iPhone and iPad

`ios/PedalEditor.xcodeproj` is the app for iPhone and iPad (iOS 16 and later). It uses the same package. An iPad has the screens of the Mac app, with the presets above the board when you hold it upright; a phone has screens of its own in `TankUI/Phone.swift`. Connect the pedal with a USB-C cable or over Bluetooth: without a pedal on a cable the app looks for one in the air (`TankMIDI/Bluetooth.swift`, `TankCore/Wireless.swift`). Bluetooth does not work in the simulator and has not been tried on a real Tank Pro yet. Backups and presets come in the folder Pedal Editor of the Files app.

To put it on your own device: open the project in Xcode, choose your team under Signing & Capabilities, change the bundle identifier into one of your own if Xcode asks for it, select your device and press Run. With a free Apple account the app works for seven days, after which you run it again.

`Checks` uses the app with a made-up pedal in the simulator, by touch, and keeps pictures:
`TEST_RUNNER_FIXTURE=<path>/Fixtures/editor-0.25.json TEST_RUNNER_OUT=<folder> xcodebuild test -project ios/PedalEditor.xcodeproj -scheme PedalEditor -destination 'platform=iOS Simulator,name=iPhone 17'`
