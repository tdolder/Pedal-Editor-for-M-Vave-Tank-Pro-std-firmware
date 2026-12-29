import Foundation

/// The settings that hold for the whole pedal, whatever the preset. The places were found by mvave-re on firmware 38 (MIT, see THIRD-PARTY-NOTICES.md).
/// For now this app only shows them.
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
        guard let link, !isLocked, canWrite else { return }
        let g = try await link.general()
        if !isLocked, g != general { general = g; onChange() }
    }
}
