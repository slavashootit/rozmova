#!/usr/bin/env swift
import AppKit
import AVFoundation
import CoreAudio
import Foundation

// Standalone probe: play a generated tone with afplay, tap system audio for ~3 s,
// write a tiny WAV, print whether it was silent. May show a TCC prompt for the terminal.
// Usage: cd repo && swift scripts/tap-probe/main.swift
// Not part of the app target; delete out/*.wav afterwards.

let work = FileManager.default.temporaryDirectory.appendingPathComponent("rozmova-tap-probe-\(UUID().uuidString)", isDirectory: true)
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: work) }

let wav = work.appendingPathComponent("tone.wav")
let captured = work.appendingPathComponent("captured.wav")
try writeToneWAV(to: wav, seconds: 4, hz: 440)

let player = Process()
player.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
player.arguments = [wav.path]
try player.run()

// Give afplay a moment to appear as a Core Audio process / start playing.
Thread.sleep(forTimeInterval: 0.4)

guard #available(macOS 14.2, *) else {
    fputs("need macOS 14.2+\n", stderr)
    player.terminate()
    exit(2)
}

let selfObject = translatePID(getpid()).map { [$0] } ?? []
let description = CATapDescription(stereoGlobalTapButExcludeProcesses: selfObject)
let uuid = UUID()
description.uuid = uuid
description.isPrivate = true
description.muteBehavior = .unmuted
description.name = "Rozmova Tap Probe"

var tapID = AudioObjectID(kAudioObjectUnknown)
var status = AudioHardwareCreateProcessTap(description, &tapID)
guard status == noErr else {
    fputs("AudioHardwareCreateProcessTap failed: \(status)\n", stderr)
    player.terminate()
    exit(3)
}

var asbd = AudioStreamBasicDescription()
var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
var addr = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
status = AudioObjectGetPropertyData(tapID, &addr, 0, nil, &size, &asbd)
guard status == noErr else {
    fputs("kAudioTapPropertyFormat failed: \(status)\n", stderr)
    player.terminate()
    exit(4)
}

let outputUID = try defaultOutputUID()
let aggregateDesc: [String: Any] = [
    kAudioAggregateDeviceNameKey: "Rozmova Probe Aggregate",
    kAudioAggregateDeviceUIDKey: UUID().uuidString,
    kAudioAggregateDeviceMainSubDeviceKey: outputUID,
    kAudioAggregateDeviceIsPrivateKey: true,
    kAudioAggregateDeviceIsStackedKey: false,
    kAudioAggregateDeviceTapAutoStartKey: true,
    kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
    kAudioAggregateDeviceTapListKey: [[
        kAudioSubTapUIDKey: uuid.uuidString,
        kAudioSubTapDriftCompensationKey: true,
    ]],
]
var aggregateID = AudioObjectID(kAudioObjectUnknown)
status = AudioHardwareCreateAggregateDevice(aggregateDesc as CFDictionary, &aggregateID)
guard status == noErr else {
    fputs("AudioHardwareCreateAggregateDevice failed: \(status)\n", stderr)
    AudioHardwareDestroyProcessTap(tapID)
    player.terminate()
    exit(5)
}

let samples = SampleSink(asbd: asbd)
var procID: AudioDeviceIOProcID?
status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, DispatchQueue(label: "probe.io")) { _, input, _, _, _ in
    samples.append(input)
}
guard status == noErr, let procID else {
    fputs("IOProc failed: \(status)\n", stderr)
    cleanup(aggregateID, tapID, nil)
    player.terminate()
    exit(6)
}
status = AudioDeviceStart(aggregateID, procID)
guard status == noErr else {
    fputs("AudioDeviceStart failed: \(status) (permission denied?)\n", stderr)
    cleanup(aggregateID, tapID, procID)
    player.terminate()
    exit(7)
}

print("Capturing ~3 s… (allow System Audio Recording Only if prompted)")
Thread.sleep(forTimeInterval: 3.0)

AudioDeviceStop(aggregateID, procID)
cleanup(aggregateID, tapID, procID)
player.terminate()

let peak = samples.peak
let frames = samples.frameCount
print("frames=\(frames) peak=\(peak) rate=\(Int(asbd.mSampleRate))")
if frames < Int(asbd.mSampleRate) * 1 {
    fputs("FAIL: too few frames (permission silent tap?)\n", stderr)
    exit(8)
}
if peak < 0.001 {
    fputs("FAIL: captured audio is silent\n", stderr)
    exit(9)
}
try samples.writeWAV(to: captured)
print("OK: non-silent capture → \(captured.path)")
// Remove probe output (brief: clean up). Keep exit 0.
try? FileManager.default.removeItem(at: captured)
exit(0)

// MARK: - Helpers

final class SampleSink: @unchecked Sendable {
    private let lock = NSLock()
    private var floats: [Float] = []
    private let asbd: AudioStreamBasicDescription
    private(set) var peak: Float = 0

    init(asbd: AudioStreamBasicDescription) { self.asbd = asbd }

    var frameCount: Int {
        lock.lock(); defer { lock.unlock() }
        let ch = max(Int(asbd.mChannelsPerFrame), 1)
        return floats.count / ch
    }

    func append(_ list: UnsafePointer<AudioBufferList>) {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        lock.lock()
        defer { lock.unlock() }
        if asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 {
            guard let first = abl.first?.mData else { return }
            let n = Int(abl.first!.mDataByteSize) / MemoryLayout<Float>.size
            let ptr = first.assumingMemoryBound(to: Float.self)
            for i in 0..<n {
                floats.append(ptr[i])
                peak = max(peak, abs(ptr[i]))
            }
        } else if let data = abl.first?.mData {
            let n = Int(abl.first!.mDataByteSize) / MemoryLayout<Float>.size
            let ptr = data.assumingMemoryBound(to: Float.self)
            for i in 0..<n {
                floats.append(ptr[i])
                peak = max(peak, abs(ptr[i]))
            }
        }
    }

    func writeWAV(to url: URL) throws {
        lock.lock()
        let data = floats
        lock.unlock()
        let ch = max(Int(asbd.mChannelsPerFrame), 1)
        var samples = [Int16]()
        samples.reserveCapacity(data.count)
        for f in data {
            let clipped = max(-1, min(1, f))
            samples.append(Int16(clipped * Float(Int16.max)))
        }
        var header = Data()
        func put(_ u: UInt32) { withUnsafeBytes(of: u.littleEndian) { header.append(contentsOf: $0) } }
        func put16(_ u: UInt16) { withUnsafeBytes(of: u.littleEndian) { header.append(contentsOf: $0) } }
        let dataSize = UInt32(samples.count * 2)
        header.append(contentsOf: Array("RIFF".utf8))
        put(36 + dataSize)
        header.append(contentsOf: Array("WAVEfmt ".utf8))
        put(16)
        put16(1)
        put16(UInt16(ch))
        put(UInt32(asbd.mSampleRate))
        put(UInt32(asbd.mSampleRate) * UInt32(ch) * 2)
        put16(UInt16(ch * 2))
        put16(16)
        header.append(contentsOf: Array("data".utf8))
        put(dataSize)
        var body = Data(capacity: samples.count * 2)
        for s in samples { withUnsafeBytes(of: s.littleEndian) { body.append(contentsOf: $0) } }
        try (header + body).write(to: url)
    }
}

func writeToneWAV(to url: URL, seconds: Double, hz: Double) throws {
    let rate = 44_100.0
    let n = Int(rate * seconds)
    var samples = [Int16](repeating: 0, count: n)
    for i in 0..<n {
        let t = Double(i) / rate
        samples[i] = Int16(sin(2 * .pi * hz * t) * 0.4 * Double(Int16.max))
    }
    var data = Data()
    func put(_ u: UInt32) { withUnsafeBytes(of: u.littleEndian) { data.append(contentsOf: $0) } }
    func put16(_ u: UInt16) { withUnsafeBytes(of: u.littleEndian) { data.append(contentsOf: $0) } }
    let dataSize = UInt32(n * 2)
    data.append(contentsOf: Array("RIFF".utf8)); put(36 + dataSize)
    data.append(contentsOf: Array("WAVEfmt ".utf8)); put(16); put16(1); put16(1)
    put(UInt32(rate)); put(UInt32(rate) * 2); put16(2); put16(16)
    data.append(contentsOf: Array("data".utf8)); put(dataSize)
    for s in samples { withUnsafeBytes(of: s.littleEndian) { data.append(contentsOf: $0) } }
    try data.write(to: url)
}

func translatePID(_ pid: pid_t) -> AudioObjectID? {
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var qualifier = pid
    var process = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &qualifier, &size, &process)
    return status == noErr && process != kAudioObjectUnknown ? process : nil
}

func defaultOutputUID() throws -> String {
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var device = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    var status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
    guard status == noErr else { throw NSError(domain: "probe", code: Int(status)) }
    address.mSelector = kAudioDevicePropertyDeviceUID
    var uid: CFString = "" as CFString
    size = UInt32(MemoryLayout<CFString?>.size)
    status = withUnsafeMutablePointer(to: &uid) { AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0) }
    guard status == noErr else { throw NSError(domain: "probe", code: Int(status)) }
    return uid as String
}

func cleanup(_ aggregate: AudioObjectID, _ tap: AudioObjectID, _ proc: AudioDeviceIOProcID?) {
    if let proc { AudioDeviceDestroyIOProcID(aggregate, proc) }
    if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate) }
    if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
}
