import Foundation

public struct Parameter: Equatable, Sendable {
    public let name: String, low: Int, high: Int, normal: Int
    /// Where a value lies in its range, from 0 to 1.
    public func fraction(_ v: Int) -> Double { high == low ? 0 : min(1, max(0, Double(v - low) / Double(high - low))) }
    /// Two positions only: shown as a switch, not as a dial.
    public var isSwitch: Bool { high - low == 1 }
}

/// The names the pedal gives to its own captures and IRs.
public struct ModelNames: Equatable, Sendable {
    /// As the pedal gives them: fourteen bytes per name.
    public var raw: [Block: [UInt8]] = [:] { didSet { byBlock = raw.mapValues(ModelNames.parse) } }
    public private(set) var byBlock: [Block: [String]] = [:]
    public init() {}
    public static func parse(_ bytes: [UInt8]) -> [String] { (0..<(bytes.count / 14)).map { fieldText(bytes[($0 * 14)..<($0 * 14 + 14)]) } }
}

/// The models of the pedal and the settings each of them has.
public struct Catalog: Sendable {
    private struct Model: Sendable { let name: String, layout: Int }
    private let layouts: [[Parameter]]
    private let models: [Block: [Model]]

    public static let standard: Catalog = {
        do { return try Catalog(json: Data(generatedCatalog.utf8)) } catch { fatalError("The built-in model list is damaged: \(error)") }
    }()

    struct Broken: Error {}
    init(json: Data) throws {
        guard let top = try JSONSerialization.jsonObject(with: json) as? [String: Any], let p = top["parameters"] as? [[[Any]]], let m = top["models"] as? [String: [[Any]]] else { throw Broken() }
        layouts = try p.map { try $0.map { x in
            guard x.count == 4, let n = x[0] as? String, let a = x[1] as? Int, let b = x[2] as? Int, let c = x[3] as? Int else { throw Broken() }
            return Parameter(name: n, low: a, high: b, normal: c)
        } }
        var all: [Block: [Model]] = [:]
        for b in Block.allCases {
            guard let list = m[b.code] else { throw Broken() }
            all[b] = try list.map { x in
                guard x.count == 2, let n = x[0] as? String, let l = x[1] as? Int, p.indices.contains(l) else { throw Broken() }
                return Model(name: n, layout: l)
            }
        }
        models = all
    }

    public func count(_ block: Block) -> Int { models[block]!.count }

    /// How many settings a model has, and what they are; the names do not depend on the language.
    func settings(_ block: Block, model: Int) -> [Parameter] { parameters(block, model: model, Texts("en")) }

    public func parameters(_ block: Block, model: Int, _ texts: Texts) -> [Parameter] {
        let list = models[block]!
        if list.indices.contains(model) { return layouts[list[model].layout] }
        // Your own drives, captures and IRs have the same settings as the first model.
        if [.drive, .amp, .cab].contains(block) { return layouts[list[0].layout] }
        return (1...6).map { Parameter(name: texts("value.n", $0), low: 0, high: 100, normal: 0) }
    }

    public func modelName(_ block: Block, model: Int, names: ModelNames, _ texts: Texts) -> String {
        if model == 254 { return "Snap Shot" }
        if model == 255 { return texts("model.host") }
        let list = models[block]!, standard = list.indices.contains(model) ? list[model].name : nil
        if let own = names.byBlock[block], own.indices.contains(model) {
            // The pedal shortens names to 13 characters; the full one reads better.
            let n = own[model]; if n.isEmpty { return texts("model.empty") }
            if let standard, standard.hasPrefix(n) { return standard }
            return n
        }
        return standard ?? texts("model.unknown", model + 1)
    }

    private static func isEqualizerBand(_ b: Block, _ p: Parameter) -> Bool { b == .eq && p.low == -24 && p.high == 24 }
    public func label(_ block: Block, _ p: Parameter) -> String { p.name + (Catalog.isEqualizerBand(block, p) ? " Hz" : "") }

    public func display(_ block: Block, _ p: Parameter, _ v: Int, _ texts: Texts) -> String {
        /// One decimal without rounding errors.
        func tenths(_ t: Int) -> String { (t < 0 ? "-" : "") + "\(abs(t) / 10)" + texts("decimal") + "\(abs(t) % 10)" }
        if Catalog.isEqualizerBand(block, p) { return (v > 0 ? "+" : "") + tenths(v * 5) + " dB" }
        switch p.name {
        case "Detect" where v == 0 || v == 1: return ["Input", "PreGate"][v]
        case "Stage" where v == 0 || v == 1: return ["A", "B"][v]
        case "Sync": return texts(v == 0 ? "off" : "on")
        case "Time": return "\(v) ms"
        case "LCut": return "\(v) Hz"
        case "HCut": return tenths(v) + " kHz"
        default: return "\(v)"
        }
    }
}

/// The visible texts, from the same language files as the current editor.
public struct Texts: Sendable {
    private static let all: [String: [String: String]] = (try? JSONDecoder().decode([String: [String: String]].self, from: Data(generatedTexts.utf8))) ?? [:]
    public static var languages: [String] { all.keys.sorted() }
    public let language: String
    public init(_ language: String) { self.language = Texts.all[language] == nil ? "en" : language }
    public func callAsFunction(_ key: String, _ values: Any...) -> String {
        #if os(iOS)
        // Some texts are different on an iPhone or iPad, for example because there is no downloads folder.
        var t = Texts.all[language]?[key + ".ios"] ?? Texts.all[language]?[key] ?? Texts.all["en"]?[key + ".ios"] ?? Texts.all["en"]?[key] ?? key
        #else
        var t = Texts.all[language]?[key] ?? Texts.all["en"]?[key] ?? key
        #endif
        for (i, v) in values.enumerated() { t = t.replacingOccurrences(of: "{\(i)}", with: "\(v)") }
        return t
    }
}
