import AudioToolbox
import CoreAudio
import Foundation
import os

/// Listens to what one player plays through a Core Audio process tap, without changing what is heard.
/// macOS asks for the "System Audio Recording" permission; until it is given the tap delivers silence.
@available(macOS 14.2, *)
final class PlayerAudioTap: AudioTap, @unchecked Sendable {
    private static let systemObject = AudioObjectID(kAudioObjectSystemObject)
    private static let unknown = AudioObjectID(kAudioObjectUnknown)
    private static let maximumFrames = 8192

    private let bundleID: String
    private let log = Logger(subsystem: "local.notchmusic.app", category: "audio")
    /// Building a tap can take seconds, so none of it runs on the main thread.
    /// Everything below `ioQueue` is touched on this queue only.
    private let setupQueue = DispatchQueue(label: "local.notchmusic.audio-tap.setup", qos: .utility)
    private let ioQueue = DispatchQueue(label: "local.notchmusic.audio-tap.io", qos: .userInitiated)

    private var handler: ((UnsafeBufferPointer<Float>, Double) -> Void)?
    private var tapID = unknown
    private var aggregateID = unknown
    private var procID: AudioDeviceIOProcID?
    private var outputListener: AudioObjectPropertyListenerBlock?

    init(bundleID: String) {
        self.bundleID = bundleID
    }

    func start(handler: @escaping (UnsafeBufferPointer<Float>, Double) -> Void) {
        setupQueue.async { [self] in
            self.handler = handler
            listenForOutputChanges()
            build()
        }
    }

    func stop() {
        setupQueue.async { [self] in
            handler = nil
            stopListeningForOutputChanges()
            tearDown()
        }
    }

    // MARK: - Tap

    private func build() {
        guard let handler else { return }
        let processes = Self.processes(of: bundleID)
        let output: AudioObjectID = Self.value(Self.systemObject, kAudioHardwarePropertyDefaultOutputDevice, Self.unknown)
        let outputUID = Self.string(output, kAudioDevicePropertyDeviceUID)
        guard !processes.isEmpty, !outputUID.isEmpty else {
            log.info("nothing to tap: \(processes.count) audio processes of the player, output known: \(!outputUID.isEmpty)")
            return
        }
        let transport = Self.fourCC(Self.value(output, kAudioDevicePropertyTransportType, UInt32(0)))

        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.uuid = UUID()
        description.muteBehavior = .unmuted
        description.isPrivate = true
        var status = AudioHardwareCreateProcessTap(description, &tapID)
        guard status == noErr else {
            log.error("creating the tap failed: \(status)")
            tapID = Self.unknown
            return
        }

        let format = Self.value(tapID, kAudioTapPropertyFormat, AudioStreamBasicDescription())
        guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32, format.mSampleRate > 0 else {
            log.error("unexpected tap format: \(format.mBitsPerChannel) bits, flags \(format.mFormatFlags)")
            tearDown()
            return
        }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "NotchMusic",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID)
        guard status == noErr else {
            log.error("creating the aggregate device failed: \(status)")
            aggregateID = Self.unknown
            tearDown()
            return
        }

        let sampleRate = format.mSampleRate
        let mono = MonoBuffer(capacity: Self.maximumFrames)
        status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, ioQueue) { _, input, _, _, _ in
            mono.mix(input) { handler($0, sampleRate) }
        }
        if status == noErr { status = AudioDeviceStart(aggregateID, procID) }
        guard status == noErr else {
            log.error("starting the tap failed: \(status)")
            tearDown()
            return
        }
        log.info("tap running: \(sampleRate, format: .fixed(precision: 0)) Hz, output transport \(transport, privacy: .public)")
    }

    private func tearDown() {
        if aggregateID != Self.unknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != Self.unknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = Self.unknown
        tapID = Self.unknown
    }

    // MARK: - Output device

    /// The aggregate device is built around the output device, so a new one needs a new tap.
    private func listenForOutputChanges() {
        guard outputListener == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, self.handler != nil else { return }
            self.log.info("output device changed, rebuilding the tap")
            self.tearDown()
            self.build()
        }
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(Self.systemObject, &address, setupQueue, block)
        outputListener = block
    }

    private func stopListeningForOutputChanges() {
        guard let outputListener else { return }
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectRemovePropertyListenerBlock(Self.systemObject, &address, setupQueue, outputListener)
        self.outputListener = nil
    }

    // MARK: - Core Audio properties

    private static func processes(of bundleID: String) -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &size) == noErr else { return [] }
        var processes = [AudioObjectID](repeating: unknown, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, &processes) == noErr else { return [] }
        return processes.filter { string($0, kAudioProcessPropertyBundleID) == bundleID }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func value<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ fallback: T) -> T {
        var address = address(selector)
        var size = UInt32(MemoryLayout<T>.size)
        var value = fallback
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
        }
        return status == noErr ? value : fallback
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String {
        var address = address(selector)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return "" }
        return value.takeRetainedValue() as String
    }

    private static func fourCC(_ code: UInt32) -> String {
        String(bytes: [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }, encoding: .ascii) ?? "\(code)"
    }
}

/// Scratch space for the IO callback; a class, so the callback block owns it for as long as it can run.
private final class MonoBuffer {
    private var samples: [Float]

    init(capacity: Int) {
        samples = [Float](repeating: 0, count: capacity)
    }

    /// Averages the channels of the first buffer, which holds all of them when the stream is interleaved.
    func mix(_ list: UnsafePointer<AudioBufferList>, _ body: (UnsafeBufferPointer<Float>) -> Void) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard let first = buffers.first, let data = first.mData else { return }
        let channels = max(Int(first.mNumberChannels), 1)
        let frames = min(Int(first.mDataByteSize) / (MemoryLayout<Float>.size * channels), samples.count)
        guard frames > 0 else { return }
        let input = data.assumingMemoryBound(to: Float.self)
        samples.withUnsafeMutableBufferPointer { mono in
            for frame in 0..<frames {
                var sum: Float = 0
                for channel in 0..<channels { sum += input[frame * channels + channel] }
                mono[frame] = sum / Float(channels)
            }
            body(UnsafeBufferPointer(rebasing: mono[0..<frames]))
        }
    }
}
