// Reads a simulated pedal through the real MIDI system of the Mac. Real devices are left alone: only the made-up port is opened.
// swift run MIDICheck
import CoreMIDI
import Foundation
import TankCore
import TankMIDI
import TankSim

let x = try Fixture.load(CommandLine.arguments.dropFirst().first ?? "Fixtures/editor-0.25.json"), pedal = SimulatedPedal(x.pedal)
let name = "Simulated TANK \(ProcessInfo.processInfo.processIdentifier)"
var client = MIDIClientRef(), source = MIDIEndpointRef(), destination = MIDIEndpointRef()
MIDIClientCreateWithBlock("MIDICheck" as CFString, &client) { _ in }
MIDISourceCreate(client, name as CFString, &source)
var held: [UInt8] = []
MIDIDestinationCreateWithBlock(client, name as CFString, &destination) { list, _ in
    let dataAt = MemoryLayout<MIDIPacket>.offset(of: \.data)!, lengthAt = MemoryLayout<MIDIPacket>.offset(of: \.length)!
    var packet = UnsafeRawPointer(list).advanced(by: MemoryLayout<MIDIPacketList>.offset(of: \.packet)!).assumingMemoryBound(to: MIDIPacket.self)
    for _ in 0..<list.pointee.numPackets {
        let raw = UnsafeRawPointer(packet)
        held += UnsafeRawBufferPointer(start: raw + dataAt, count: Int(raw.loadUnaligned(fromByteOffset: lengthAt, as: UInt16.self)))
        packet = UnsafePointer(MIDIPacketNext(packet))
    }
    guard held.first == 0xB0 || held.last == 0xF7 else { return }
    // Controllers are three plain bytes; they may arrive together with a question.
    while held.first == 0xB0, held.count >= 3 { pedal.press(Control(held[1], held[2])); held.removeFirst(3) }
    if held.isEmpty { return }
    let question = held; held = []
    guard let f = SysEx.unpack(question).flatMap(Frame.init(bytes:)) else { return print("WRONG: unreadable question") }
    let reply = SysEx.pack(pedal.answer(f).bytes)
    // Long answers come in parts, as over USB.
    for at in stride(from: 0, to: reply.count, by: 200) {
        let part = Array(reply[at..<min(reply.count, at + 200)]), size = 512, raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { raw.deallocate() }
        let l = raw.bindMemory(to: MIDIPacketList.self, capacity: 1)
        _ = MIDIPacketListAdd(l, size, MIDIPacketListInit(l), 0, part.count, part)
        MIDIReceived(source, l)
    }
}
try await Task.sleep(nanoseconds: 300_000_000)
let ports = try MIDIPorts()
guard let port = ports.list().first(where: { $0.name.hasSuffix(name) }), port.isLikely else { print("WRONG: port not found"); exit(1) }
let cable = try ports.open(port.id), link = PedalLink(cable); await link.open()
let start = Date(), firmware = try await link.firmware(), presets = try await link.presets(), names = try await link.modelNames(), index = try await link.currentIndex()
let same = firmware == "40" && presets.map(\.name) == x.presets.map(\.name) && presets.map(\.bytes).joined().elementsEqual(x.pedal.ram) && names.byBlock.count == 3 && index == x.sounding.index
var blocked = false, changed = false, played = false
do { try cable.send(SysEx.pack(Frame(command: 0x22, payload: [5, 90, 0, 0, 0xF0, 1, 0, 0, 0]).bytes)) } catch { blocked = true }
// A whole preset is the longest message this app sends.
var record = presets[5].bytes; record[0] = 65; record[3] = 65; if Preset.problem(record) != nil { record = SampleData.presets(Texts("en"))[5].bytes }
try await link.write(.store(5, record)); try await link.write(.commit); try await link.write(.select(5))
let stored = try await link.preset(5).bytes
changed = pedal.state.flash == pedal.state.ram && stored == record && pedal.state.index == 5
// Drums and tuner: plain controllers, the names of the patterns and what the tuner hears.
do { try cable.send([0xB0, 7, 0]); blocked = false } catch {}
let patterns = try await link.patterns(); pedal.pluck(7, 130)
for c in [Control(12, 127), Control(11, 33), Control(42, 127)] { try await link.control(c) }
try await link.write(.drumVolume(44))
let tuner = try await link.tuner(), settings = try await link.play()
try await link.control(Control(42, 0)); _ = try await link.play()
played = patterns == x.play.patterns && tuner.isOpen && tuner.note == 7 && tuner.deviation == 130 && settings[14] == 33 && settings[8] == 44 && !pedal.isTunerOpen && pedal.controls == [Control(12, 127), Control(11, 33), Control(42, 127), Control(42, 0)]
// A model of your own: a long file in parts, and back again.
let model = try ModelFile.read(Data(x.manage.nam.utf8), named: "Check.nam", for: .amp).model
for o in stride(from: 0, to: model.bytes.count, by: 1015) { try await link.write(.modelPart(offset: o, bytes: Array(model.bytes[o..<min(model.bytes.count, o + 1015)]))) }
try await link.write(.hearModel(.amp)); try await link.write(.keepModel(.amp, 2)); try await Task.sleep(nanoseconds: 700_000_000)
let back = try await link.model(.amp, 2, count: model.bytes.count), called = try await link.modelNames(.amp)
let loaded = back == model.bytes && called[28..<33].elementsEqual("Check".utf8)
// A controller appears, plays and disappears. The pedal itself is not in that list.
var other = MIDIEndpointRef(), changes = 0, heard: [[UInt8]] = []; let knob = "Simulated controller \(ProcessInfo.processInfo.processIdentifier)"
ports.onChange = { changes += 1 }
MIDISourceCreate(client, knob as CFString, &other); try await Task.sleep(nanoseconds: 400_000_000)
let listed = ports.controllers(), listener = try ports.listen(to: listed.first { $0.hasSuffix(knob) } ?? "", { heard.append($0) })
for m in [[0xB0, 7, 100], [0x90, 60, 90], [0xF8], [0xC1, 5]] as [[UInt8]] {
    var l = MIDIPacketList(); _ = MIDIPacketListAdd(&l, 200, MIDIPacketListInit(&l), 0, m.count, m); MIDIReceived(other, &l)
}
try await Task.sleep(nanoseconds: 300_000_000); MIDIEndpointDispose(other); try await Task.sleep(nanoseconds: 400_000_000)
let controlled = heard == [[0xB0, 7, 100], [0x90, 60, 90], [0xC1, 5]] && !listed.contains(port.name) && !ports.controllers().contains { $0.hasSuffix(knob) }
withExtendedLifetime(listener) {}
if changes < 2 { print("note: \(changes) messages about devices coming and going") }
MIDIClientDispose(client)
print(loaded && controlled ? "own models and a controller work" : "FAILED own model \(loaded), controller \(controlled) \(heard) \(listed)")
print(same && blocked && changed && played ? "ALL OK, 120 presets through CoreMIDI in \(String(format: "%.2f", Date().timeIntervalSince(start))) s; saving, drums and tuner work, unknown commands are blocked" : "FAILED \(same) \(blocked) \(changed) \(played)")
exit(same && blocked && changed && played && loaded && controlled ? 0 : 1)
