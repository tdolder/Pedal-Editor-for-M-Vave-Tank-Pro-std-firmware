import Foundation

/// The settings that hold for the whole pedal, whatever the preset. The places were found by mvave-re on firmware 38 (MIT, see THIRD-PARTY-NOTICES.md).
/// This app changes what the menu of the pedal also has. The two cuts are not in there, so those it only shows.
public struct GeneralSettings: Equatable, Sendable {
    public struct Band: Equatable, Sendable {
        public let frequency: Int, gain: Int, q: Double
        public init(frequency: Int, gain: Int, q: Double) { self.frequency = frequency; self.gain = gain; self.q = q }
    }
    /// The equalizer at the very end.
    public let isEQOn: Bool, bands: [Band]
    /// In Hz; nil when it is off.
    public let lowCut: Int?, highCut: Int?
    /// 0 normal, 1 without the backing, 2 re-amp, 3 dry.
    public let usb: Int, usbLevel: Int
    /// One of `rights`: normal, dry, without the cabinet.
    public let right: Int
    public static let rights = [0, 1, 5]
    /// Echo and reverb after going to another preset: 0 stop, 1 the pedal decides, 2 ring out.
    public let tails: Int
    public let isTunerMuted: Bool
    public let colour: [UInt8]
    /// In dB, the "IN LEVEL" of the pedal.
    public let inputGain: Int
    /// One tempo for every preset, and that tempo; nil when the pedal does not keep it.
    public let isSynced: Bool, tempo: Int?
    /// The colours of the pedal's screen, by number and as the pedal calls them.
    public let theme: Int
    public static let themes = ["PURPLE", "ORANGE", "RED", "BLUE", "PINK", "GOLDEN", "CYAN"]

    /// What this app sets at most, in Hz, dB and tenths. The dials of the pedal seem to go a bit further.
    public static let frequencies = 20...20000, gains = -15...15, qs = 3...100
    public static let inputs = -15...15, tempos = 40...240

    /// Nil when the settings are not there, as in the sample data.
    public init?(_ b: [UInt8]) {
        guard b.count >= 0xE2 else { return nil }
        func two(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        isEQOn = b[0x3C] != 0
        bands = (0..<4).map { Band(frequency: two(0x30 + $0 * 2), gain: Int(Int8(bitPattern: b[0x2C + $0])), q: Double(b[0x28 + $0]) / 10) }
        lowCut = two(0x38) <= 19 ? nil : two(0x38); highCut = two(0x3A) >= 20001 || two(0x3A) == 0 ? nil : two(0x3A)
        usb = Int(b[5]); usbLevel = Int(b[0xD4]); right = Int(b[0xDD]); tails = Int(b[4]); isTunerMuted = b[3] != 0; colour = Array(b[0xD7...0xD9])
        let kept = b[0xE0] & 0xF0 == 0xB0; isSynced = kept && b[0xE0] & 1 == 1; tempo = kept ? Int(b[0xE1]) : nil; inputGain = min(30, Int(b[0xD6])) - 15; theme = Int(b[0x20])
    }

    /// What the equalizer does at a frequency, in dB. The steepness of the two cuts is an estimate, for the drawing only.
    public func response(at f: Double) -> Double {
        let w = 2 * Double.pi * f / 48000; var d = 0.0
        for b in bands where b.gain != 0 && b.frequency > 0 && b.q > 0 {
            let a = pow(10, Double(b.gain) / 40), w0 = 2 * Double.pi * Double(b.frequency) / 48000, s = sin(w0) / (2 * b.q), k = -2 * cos(w0)
            func size(_ x: Double, _ y: Double, _ z: Double) -> Double { pow(x + y * cos(w) + z * cos(2 * w), 2) + pow(y * sin(w) + z * sin(2 * w), 2) }
            d += 10 * log10(size(1 + s * a, k, 1 - s * a) / size(1 + s / a, k, 1 - s / a))
        }
        if let l = lowCut { d -= 10 * log10(1 + pow(Double(l) / f, 4)) }
        if let h = highCut { d -= 10 * log10(1 + pow(f / Double(h), 4)) }
        return d
    }
}

extension Editor {
    public var generalSettings: GeneralSettings? { GeneralSettings(general) }
    /// Looks for changes in the general settings, while they are on screen.
    public func pollGeneral() async throws {
        guard let link, !isLocked, canWrite, !isTurning, !player.isSending else { return }
        let r = generalChanges, g = try await link.general()
        // The pedal may need a moment to report your own change.
        if !isLocked, r == generalChanges, !player.isSending, Date().timeIntervalSince(generalChanged) > 1, g != general { general = g; onChange() }
    }

    // Heard at once when the pedal follows; kept only after GLOBAL SAVE on the pedal.
    public func setEQ(_ on: Bool) { setGeneral(0x3C, [on ? 1 : 0]) }
    public func setFrequency(_ band: Int, _ hz: Int) { let v = limit(hz, GeneralSettings.frequencies); setGeneral(0x30 + band * 2, [UInt8(v & 255), UInt8(v >> 8)]) }
    public func setGain(_ band: Int, _ db: Int) { setGeneral(0x2C + band, [UInt8(bitPattern: Int8(limit(db, GeneralSettings.gains)))]) }
    /// In tenths.
    public func setQ(_ band: Int, _ q: Int) { setGeneral(0x28 + band, [UInt8(limit(q, GeneralSettings.qs))]) }

    public func setUSB(_ n: Int) { if (0...3).contains(n) { setGeneral(5, [UInt8(n)]) } }
    public func setUSBLevel(_ v: Int) { setGeneral(0xD4, [UInt8(limit(v, 0...100))]) }
    public func setRight(_ n: Int) { if GeneralSettings.rights.contains(n) { setGeneral(0xDD, [UInt8(n)]) } }
    public func setTails(_ n: Int) { if (0...2).contains(n) { setGeneral(4, [UInt8(n)]) } }
    public func setTunerMuted(_ on: Bool) { setGeneral(3, [on ? 1 : 0]) }
    public func setInputGain(_ db: Int) { setGeneral(0xD6, [UInt8(limit(db, GeneralSettings.inputs) + 15)]) }
    /// Only when the pedal keeps this tempo; the place then carries a mark.
    public func setGlobalSync(_ on: Bool) { if generalSettings?.tempo != nil { setGeneral(0xE0, [on ? 0xB1 : 0xB0]) } }
    public func setGlobalTempo(_ v: Int) { if generalSettings?.tempo != nil { setGeneral(0xE1, [UInt8(limit(v, GeneralSettings.tempos))]) } }
    public func setTheme(_ n: Int) { if GeneralSettings.themes.indices.contains(n) { setGeneral(0x20, [UInt8(n)]) } }
    /// Red, green or blue of the light of the active preset. The three always go together, so the pedal never shows a colour in between.
    public func setColour(_ part: Int, _ v: Int) {
        guard var c = generalSettings?.colour, c.indices.contains(part) else { return }
        c[part] = UInt8(limit(v, 0...255)); setGeneral(0xD7, c)
    }

    private func limit(_ v: Int, _ r: ClosedRange<Int>) -> Int { min(r.upperBound, max(r.lowerBound, v)) }
    private func setGeneral(_ o: Int, _ b: [UInt8]) {
        guard !isLocked, generalSettings != nil else { return }
        if link != nil, firmware != PedalLink.newest { return say { $0("gen.fwSet") } }
        if Array(general[o..<(o + b.count)]) == b { return }
        general.replaceSubrange(o..<(o + b.count), with: b); generalChanges += 1; generalChanged = Date()
        player.put(.setting(.general(offset: o, bytes: b))); onChange()
    }
}
