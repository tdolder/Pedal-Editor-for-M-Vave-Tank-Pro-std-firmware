import XCTest

/// Uses the app as a hand would, with a made-up pedal, and keeps pictures of the screens. It needs two paths:
/// TEST_RUNNER_FIXTURE=<Fixtures/editor-0.25.json> TEST_RUNNER_OUT=<folder> xcodebuild test …
@MainActor final class TouchChecks: XCTestCase {
    private var app: XCUIApplication!
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() async throws {
        continueAfterFailure = true
        app = XCUIApplication(); app.launchArguments = ["-simulate"]
        app.launchEnvironment["FIXTURE"] = ProcessInfo.processInfo.environment["FIXTURE"] ?? ""
        XCUIDevice.shared.orientation = .portrait
    }

    private func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.6)
        guard let out = ProcessInfo.processInfo.environment["OUT"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: out).appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }
    private func start(_ connect: Bool = true) {
        app.launch(); shot("start")
        guard connect else { return }
        app.buttons["Verbind"].firstMatch.tap()
        XCTAssertTrue(any("label BEGINSWITH 'AMP, '").waitForExistence(timeout: 40), "no board after connecting"); Thread.sleep(forTimeInterval: 1.5)
    }
    private func any(_ f: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: f)).firstMatch }
    /// The dial with this name; its value is the number under it.
    private func dial(_ name: String) -> XCUIElement { any("label == '\(name)' AND value MATCHES '-?[0-9.]+.*'") }
    private func number(_ e: XCUIElement) -> Double { Double((e.value as? String ?? "").prefix { "-0123456789.".contains($0) }) ?? -999 }
    private func slide(_ e: XCUIElement, _ x: Double, _ y: Double) {
        let p = e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)); p.press(forDuration: 0.05, thenDragTo: p.withOffset(CGVector(dx: x, dy: y)), withVelocity: 250, thenHoldForDuration: 0.1)
        Thread.sleep(forTimeInterval: 0.3)
    }
    private var pedals: [XCUIElement] {
        app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES '(WAH|FX 1|FX 2|Drive|AMP|CAB|Equalizer|Modulatie|Delay|Reverb), .*'")).allElementsBoundByIndex
    }
    private var order: [String] { pedals.map { String($0.label.prefix { $0 != "," }) } }

    /// Turning, choosing, on and off, dragging, a model, undoing and saving.
    func testSound() {
        // A preset with more pedals than the one the pedal starts with
        app.launchEnvironment["PRESET"] = "2"; start(); shot("sound")
        let gain = dial("Gain"); XCTAssertTrue(gain.exists, "no dial Gain")
        let was = number(gain), up = was < 50; slide(gain, 0, up ? -60 : 60); let now = number(gain)
        XCTAssertTrue(up ? now > was + 15 : now < was - 15, "Gain went from \(was) to \(now)")
        gain.doubleTap(); Thread.sleep(forTimeInterval: 0.4); XCTAssertNotEqual(number(gain), now, "a double tap does not set the default")
        let volume = dial("Volume"), v = number(volume); slide(volume, 0, v < 50 ? -60 : 60); XCTAssertNotEqual(number(volume), v, "Volume does not turn")

        let before = order; XCTAssertGreaterThan(before.count, 2, "pedals: \(before)")
        // The second tap on a pedal turns it off, the third on again
        if let p = pedals.last, let name = before.last {
            let lamp = any("label CONTAINS '\(name) aan of uit' AND value IN {'Aan','Uit'}")
            p.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap(); Thread.sleep(forTimeInterval: 0.4); let a = lamp.value as? String; shot("chosen")
            p.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap(); Thread.sleep(forTimeInterval: 0.6); let b = lamp.value as? String; shot("switched")
            XCTAssertNotNil(a); XCTAssertNotEqual(a, b, "the second tap does not switch \(name)")
            p.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap(); Thread.sleep(forTimeInterval: 0.4); XCTAssertEqual(lamp.value as? String, a, "the third tap does not switch back")
        }
        // The first pedal to the end
        if let a = pedals.first, let z = pedals.last, a.exists {
            let from = a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)), to = z.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.4))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: 300, thenHoldForDuration: 0.2); Thread.sleep(forTimeInterval: 0.6)
            XCTAssertEqual(order, Array(before.dropFirst()) + [before[0]], "dragging to the end"); shot("dragged")
        }
        if !isPad {
            any("identifier == 'onoff'").tap(); Thread.sleep(forTimeInterval: 0.3); any("identifier == 'onoff'").tap()
            pedals.first { $0.label.hasPrefix("AMP") }?.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap(); Thread.sleep(forTimeInterval: 0.3)
            let model = any("identifier == 'model'"), old = model.label; model.tap(); shot("models")
            let find = app.textFields.element(boundBy: app.textFields.count - 1); find.tap(); find.typeText("JCM"); shot("models-search")
            if app.buttons["Sluit"].exists { app.buttons["Sluit"].tap() }; Thread.sleep(forTimeInterval: 0.8); XCTAssertEqual(model.label, old)
            any("identifier == 'options'").tap(); shot("options"); app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).tap(); Thread.sleep(forTimeInterval: 1)
        }
        // Another preset asks what to do with the changes
        let other = any("label BEGINSWITH '1B '"); if other.exists { other.tap(); shot("question"); let stay = app.buttons["Blijf hier"]; XCTAssertTrue(stay.exists, "no question about changes"); if stay.exists { stay.tap() } }
        app.buttons["Opslaan"].tap(); Thread.sleep(forTimeInterval: 3); shot("saved")
    }

    /// Without a cable the app looks for the pedal over Bluetooth by itself.
    func testWireless() {
        app.launchArguments.append("-wireless"); start(); shot("wireless")
        XCTAssertTrue(dial("Gain").exists, "no dial Gain")
    }

    /// Every screen, and a dial on a page that scrolls.
    func testScreens() {
        start()
        if isPad {
            for side in ["portrait", "landscape"] {
                XCUIDevice.shared.orientation = side == "portrait" ? .portrait : .landscapeLeft; Thread.sleep(forTimeInterval: 1.5)
                for page in ["Klank", "Captures en IR's", "Drums", "Looper", "Tuner", "MIDI", "Bediening", "Global", "Beheer", "Podium"] { app.buttons[page].firstMatch.tap(); Thread.sleep(forTimeInterval: 0.6); shot("\(side)-\(page.prefix(6))") }
                app.buttons["Klank"].firstMatch.tap(); Thread.sleep(forTimeInterval: 0.5)
            }
            return
        }
        func bar(_ s: String) { any("identifier == 'bar.\(s)'").tap(); Thread.sleep(forTimeInterval: 0.5) }
        bar("presets"); shot("presets"); app.buttons["Bank 7"].tap(); Thread.sleep(forTimeInterval: 1); let row = any("label BEGINSWITH '7B '"); XCTAssertTrue(row.exists && row.isHittable, "bank 7 is not in view"); row.tap(); Thread.sleep(forTimeInterval: 1.5); shot("presets-other")
        bar("sound"); XCTAssertTrue(any("label BEGINSWITH '7C '").exists, "the other preset is not open"); shot("sound-other")
        bar("play"); shot("drums"); let v = dial("Volume"), n = number(v); slide(v, 0, n < 50 ? -50 : 50); XCTAssertNotEqual(number(v), n, "drum volume does not turn")
        app.buttons["Looper"].tap(); shot("looper"); app.buttons["Tuner"].tap(); Thread.sleep(forTimeInterval: 1); shot("tuner")
        bar("stage"); shot("stage"); XCUIDevice.shared.orientation = .landscapeLeft; Thread.sleep(forTimeInterval: 1.5); shot("stage-lying")
        app.buttons["Sluit"].tap(); Thread.sleep(forTimeInterval: 1.5); XCUIDevice.shared.orientation = .portrait; Thread.sleep(forTimeInterval: 1); shot("after-stage")
        bar("more"); shot("more")
        for page in ["Bediening", "Captures en IR's", "MIDI", "Global", "Beheer"] {
            any("label BEGINSWITH \"\(page)\" AND elementType == 9").tap(); Thread.sleep(forTimeInterval: 0.6); shot("more-\(page.prefix(6))")
            if page == "Bediening" {
                app.swipeUp(); Thread.sleep(forTimeInterval: 0.8); shot("more-Bedien-2")
                let knob = any("value MATCHES '[0-9]+' AND label IN {'Gain','Level','Volume','Mix','Time','Max','Min','Hiel','Teen','Minimum','Maximum'}")
                if knob.exists, knob.isHittable { let y = knob.frame.minY, n = number(knob); slide(knob, 0, n < 50 ? -60 : 60); XCTAssertNotEqual(number(knob), n, "\(knob.label) on a page that scrolls does not turn"); XCTAssertEqual(knob.frame.minY, y, accuracy: 2, "the page scrolls while turning") } else { XCTFail("no dial on Controls: \(app.debugDescription.prefix(3000))") }
            } else { app.swipeUp(); shot("more-\(page.prefix(6))-2") }
            app.buttons["Terug"].tap(); Thread.sleep(forTimeInterval: 0.5)
        }
    }

    /// Swiping over a dial scrolls; only after holding it does it turn. Also the choices, the colours and the switches of this page.
    func testGeneral() {
        start()
        if isPad { app.buttons["Global"].firstMatch.tap() } else { any("identifier == 'bar.more'").tap(); Thread.sleep(forTimeInterval: 0.5); any("label BEGINSWITH \"Global\" AND elementType == 9").tap() }
        Thread.sleep(forTimeInterval: 1)
        let gain = any("label == 'Sterkte'"); XCTAssertTrue(gain.exists && gain.isHittable, "no dial for the gain"); let was = gain.value as? String, y = gain.frame.minY
        func drag(_ e: XCUIElement, _ hold: Double, _ dy: Double, _ v: Double) { let p = e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)); p.press(forDuration: hold, thenDragTo: p.withOffset(CGVector(dx: 0, dy: dy)), withVelocity: XCUIGestureVelocity(rawValue: v), thenHoldForDuration: 0.1); Thread.sleep(forTimeInterval: 0.8) }
        drag(gain, 0, -150, 900); XCTAssertEqual(gain.value as? String, was, "a swipe turned the dial"); XCTAssertLessThan(gain.frame.minY, y - 40, "a swipe over the dial does not scroll")
        app.swipeDown(); Thread.sleep(forTimeInterval: 0.8); let at = gain.frame.minY
        drag(gain, 0.5, -40, 200); XCTAssertNotEqual(gain.value as? String, was, "holding and dragging does not turn the dial"); XCTAssertEqual(gain.frame.minY, at, accuracy: 3, "the page scrolls along"); shot("general-turned")
        let on = any("label CONTAINS 'Eind-EQ' AND elementType == 9"), state = on.value as? String; on.tap(); Thread.sleep(forTimeInterval: 0.5); XCTAssertNotEqual(on.value as? String, state, "the equalizer does not switch")

        /// Scrolls on until this is well in view.
        func find(_ e: XCUIElement, _ name: String) { for _ in 0..<8 where !e.isHittable || e.frame.maxY > app.frame.maxY - 110 { drag(app, 0, -200, 400) }; XCTAssertTrue(e.exists && e.isHittable, "\(name) is not in view") }
        let level = any("label == 'USB-opname (USB, USBRec), Niveau'"); if !isPad { find(level, "the USB level") }
        let set = level.value as? String, top = level.frame.minY; drag(level, 0, isPad ? 150 : -150, 900)
        // On the iPad the page may already be at its top, so there it is swiped both ways
        var way = abs(level.frame.minY - top); if isPad { let y = level.frame.minY; drag(level, 0, -150, 900); way = max(way, abs(level.frame.minY - y)) }
        XCTAssertEqual(level.value as? String, set, "a swipe turned the USB level"); XCTAssertGreaterThan(way, 40, "a swipe over the USB level does not scroll")
        let noCab = app.buttons["Zonder cab"]; find(noCab, "the right output"); XCTAssertFalse(noCab.isSelected); noCab.tap(); Thread.sleep(forTimeInterval: 0.6); XCTAssertTrue(noCab.isSelected, "the right output does not change")
        let red = any("label == 'Lampjes (ACTIVE LED), Rood'"); find(red, "the red dial"); let r = red.value as? String, place = red.frame.minY
        drag(red, 0.5, -40, 200); XCTAssertNotEqual(red.value as? String, r, "the red dial does not turn"); XCTAssertEqual(red.frame.minY, place, accuracy: 3, "the page scrolls along with the red dial")
        let pink = app.buttons["PINK"]; find(pink, "the theme"); XCTAssertFalse(pink.isSelected); pink.tap(); Thread.sleep(forTimeInterval: 0.6); XCTAssertTrue(pink.isSelected, "the theme does not change"); shot("general-end")
        let mute = any("label == 'Stil bij stemmen aan of uit' AND elementType == 9"); find(mute, "silent while tuning"); let m = mute.value as? String; mute.tap(); Thread.sleep(forTimeInterval: 0.6); XCTAssertNotEqual(mute.value as? String, m, "silent while tuning does not switch")
    }

    /// All ten pedals: two rows on a phone, and dragging from one to the other.
    func testRows() {
        app.launchArguments = ["-all"]; app.launch(); XCTAssertTrue(any("label BEGINSWITH 'AMP, '").waitForExistence(timeout: 10)); shot("all")
        let list = pedals, before = order; XCTAssertEqual(before.count, 10); guard before.count == 10 else { return }
        // Tapping the last pedals chooses them, also in the second row
        list[9].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap(); Thread.sleep(forTimeInterval: 0.4); shot("all-last")
        let from = list[1].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), to = list[8].coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: 300, thenHoldForDuration: 0.2); Thread.sleep(forTimeInterval: 0.6)
        var want = before; let b = want.remove(at: 1); want.insert(b, at: 7); XCTAssertEqual(order, want, "dragging to the other row"); shot("all-dragged")
    }

    /// The parts of the app that work without a pedal.
    func testSample() { start(false); app.buttons["Voorbeelddata"].tap(); Thread.sleep(forTimeInterval: 1); shot("sample"); XCTAssertTrue(app.buttons["Verbind"].exists) }
}
