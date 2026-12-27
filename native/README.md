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
