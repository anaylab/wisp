//
//  MeetingAudioCapture.swift
//  leanring-buddy
//
//  The two sides of a meeting, captured separately so the transcript can say who spoke: the
//  microphone through `AVAudioEngine` (*You*) and the meeting app's sound through a Core Audio
//  process tap (*Them*, `AudioHardwareCreateProcessTap`, macOS 14.2+, `NSAudioCaptureUsageDescription`).
//  The tap is on the meeting app's own processes when they can be found, otherwise on every
//  process but Wisp. Audio lives only in `MeetingChannelBuffer` memory until it is transcribed;
//  nothing is written to disk.
//
//  macOS asks once for "System Audio Recording". If the user says no, the tap still starts but
//  delivers silence, so the session watches for a silent *Them* side and says so.
//

import AVFoundation
import CoreAudio
import Foundation

// MARK: - Buffer

/// Mono samples of one side, appended from an audio thread and taken in windows by the
/// transcriber. Lock-guarded; never touched on the main actor while audio runs.
nonisolated final class MeetingChannelBuffer: @unchecked Sendable {
    let speaker: MeetingSpeaker
    private let lock = NSLock()
    private var samples: [Float] = []
    private var sampleRate: Double = 0
    /// Samples already handed to the transcriber, for each window's start offset.
    private var consumedSampleCount = 0
    /// Largest RMS seen, so a side that never made a sound can be reported.
    private var loudestRootMeanSquare: Float = 0

    init(speaker: MeetingSpeaker) {
        self.speaker = speaker
    }

    func append(_ newSamples: UnsafeBufferPointer<Float>, sampleRate newSampleRate: Double) {
        guard !newSamples.isEmpty else { return }
        let energy = MeetingAudioWindowPolicy.rootMeanSquare(newSamples)
        lock.lock()
        if sampleRate == 0 { sampleRate = newSampleRate }
        samples.append(contentsOf: newSamples)
        loudestRootMeanSquare = max(loudestRootMeanSquare, energy)
        lock.unlock()
    }

    struct Window: Sendable {
        let speaker: MeetingSpeaker
        let samples: [Float]
        let sampleRate: Double
        let startOffsetSeconds: Double
        var endOffsetSeconds: Double { startOffsetSeconds + Double(samples.count) / max(sampleRate, 1) }
    }

    /// The next window once a window's worth is buffered (cut at a quiet moment), else nil.
    func takeWindowIfReady() -> Window? {
        lock.lock()
        defer { lock.unlock() }
        guard let cutIndex = MeetingAudioWindowPolicy.cutIndex(sampleCount: samples.count, sampleRate: sampleRate, samples: samples) else {
            return nil
        }
        return removeWindowLocked(count: cutIndex)
    }

    /// Whatever is left, at the end of the meeting.
    func takeRemainder() -> Window? {
        lock.lock()
        defer { lock.unlock() }
        guard sampleRate > 0, samples.count > Int(sampleRate / 2) else { return nil }
        return removeWindowLocked(count: samples.count)
    }

    var hasHeardAnything: Bool {
        lock.lock()
        defer { lock.unlock() }
        return loudestRootMeanSquare >= MeetingLimits.silenceRootMeanSquare
    }

    var bufferedSeconds: Double {
        lock.lock()
        defer { lock.unlock() }
        return sampleRate > 0 ? Double(consumedSampleCount + samples.count) / sampleRate : 0
    }

    private func removeWindowLocked(count: Int) -> Window {
        let windowSamples = Array(samples.prefix(count))
        samples.removeFirst(count)
        let startOffset = Double(consumedSampleCount) / sampleRate
        consumedSampleCount += count
        return Window(speaker: speaker, samples: windowSamples, sampleRate: sampleRate, startOffsetSeconds: startOffset)
    }
}

// MARK: - Microphone

/// The user's side: the default input device, downmixed to mono at its own rate.
nonisolated final class MeetingMicrophoneCapture: @unchecked Sendable {
    private let audioEngine = AVAudioEngine()
    private let buffer: MeetingChannelBuffer

    init(buffer: MeetingChannelBuffer) {
        self.buffer = buffer
    }

    func start() throws {
        let inputNode = audioEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw MeetingCaptureError.noMicrophone
        }
        let channelBuffer = buffer
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { pcmBuffer, _ in
            guard let channelData = pcmBuffer.floatChannelData else { return }
            let frameCount = Int(pcmBuffer.frameLength)
            let channelCount = Int(pcmBuffer.format.channelCount)
            guard frameCount > 0 else { return }
            if channelCount == 1 {
                channelBuffer.append(UnsafeBufferPointer(start: channelData[0], count: frameCount), sampleRate: pcmBuffer.format.sampleRate)
                return
            }
            var mono = [Float](repeating: 0, count: frameCount)
            for channelIndex in 0..<channelCount {
                let channel = channelData[channelIndex]
                for frameIndex in 0..<frameCount { mono[frameIndex] += channel[frameIndex] }
            }
            let scale = 1 / Float(channelCount)
            for frameIndex in 0..<frameCount { mono[frameIndex] *= scale }
            mono.withUnsafeBufferPointer { channelBuffer.append($0, sampleRate: pcmBuffer.format.sampleRate) }
        }
        audioEngine.prepare()
        try audioEngine.start()
    }

    func stop() {
        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()
    }
}

// MARK: - Meeting app's sound

/// Everyone else: a process tap on the meeting app (or everything but Wisp) read through a private
/// aggregate device.
nonisolated final class MeetingAppAudioCapture: @unchecked Sendable {
    private let buffer: MeetingChannelBuffer
    private let audioBundleIdentifierPrefix: String?
    private var processTapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private let ioQueue = DispatchQueue(label: "com.wisp.meeting-app-audio", qos: .userInitiated)
    /// Whether the tap is on the meeting app only, or on everything but Wisp.
    private(set) var isTappingWholeSystem = false

    init(buffer: MeetingChannelBuffer, audioBundleIdentifierPrefix: String?) {
        self.buffer = buffer
        self.audioBundleIdentifierPrefix = audioBundleIdentifierPrefix
    }

    func start() throws {
        let tapDescription: CATapDescription
        let appProcessObjects = audioBundleIdentifierPrefix.map { MeetingAudioProcesses.processObjects(withBundleIdentifierPrefix: $0) } ?? []
        if !appProcessObjects.isEmpty {
            tapDescription = CATapDescription(stereoMixdownOfProcesses: appProcessObjects)
        } else {
            // A browser call, or an app whose processes haven't played sound yet: everything
            // except Wisp's own sounds and voice.
            let ownProcessObjects = MeetingAudioProcesses.processObject(forProcessIdentifier: ProcessInfo.processInfo.processIdentifier)
                .map { [$0] } ?? []
            tapDescription = CATapDescription(stereoGlobalTapButExcludeProcesses: ownProcessObjects)
            isTappingWholeSystem = true
        }
        tapDescription.uuid = UUID()
        tapDescription.name = "Wisp meeting notes"
        tapDescription.isPrivate = true
        tapDescription.muteBehavior = .unmuted

        var newTapID = AudioObjectID(kAudioObjectUnknown)
        var status = AudioHardwareCreateProcessTap(tapDescription, &newTapID)
        guard status == noErr else { throw MeetingCaptureError.coreAudio("couldn't create the audio tap", status) }
        processTapID = newTapID

        var tapFormat = AudioStreamBasicDescription()
        var formatAddress = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var formatByteCount = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        status = AudioObjectGetPropertyData(processTapID, &formatAddress, 0, nil, &formatByteCount, &tapFormat)
        guard status == noErr, tapFormat.mSampleRate > 0 else {
            stop()
            throw MeetingCaptureError.coreAudio("couldn't read the audio tap's format", status)
        }

        let outputDeviceUID = MeetingAudioProcesses.defaultOutputDeviceUID()
        var aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Wisp Meeting Tap",
            kAudioAggregateDeviceUIDKey: "com.wisp.meeting-tap." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: tapDescription.uuid.uuidString,
            ]],
        ]
        if let outputDeviceUID {
            aggregateDescription[kAudioAggregateDeviceMainSubDeviceKey] = outputDeviceUID
            aggregateDescription[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: outputDeviceUID]]
        }
        var newAggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
        status = AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &newAggregateDeviceID)
        guard status == noErr else {
            stop()
            throw MeetingCaptureError.coreAudio("couldn't create the capture device", status)
        }
        aggregateDeviceID = newAggregateDeviceID

        let channelBuffer = buffer
        let sampleRate = tapFormat.mSampleRate
        let isFloat = tapFormat.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let isNonInterleaved = tapFormat.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let channelsPerFrame = max(1, Int(tapFormat.mChannelsPerFrame))
        var newIOProcID: AudioDeviceIOProcID?
        status = AudioDeviceCreateIOProcIDWithBlock(&newIOProcID, aggregateDeviceID, ioQueue) { _, inputData, _, _, _ in
            guard isFloat else { return }
            MeetingAppAudioCapture.appendMonoMix(
                of: UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData)),
                isNonInterleaved: isNonInterleaved,
                channelsPerFrame: channelsPerFrame,
                sampleRate: sampleRate,
                to: channelBuffer
            )
        }
        guard status == noErr, let newIOProcID else {
            stop()
            throw MeetingCaptureError.coreAudio("couldn't read from the capture device", status)
        }
        ioProcID = newIOProcID
        status = AudioDeviceStart(aggregateDeviceID, newIOProcID)
        guard status == noErr else {
            stop()
            throw MeetingCaptureError.coreAudio("couldn't start the capture device", status)
        }
    }

    func stop() {
        if aggregateDeviceID != kAudioObjectUnknown, let ioProcID {
            AudioDeviceStop(aggregateDeviceID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateDeviceID, ioProcID)
        }
        ioProcID = nil
        if aggregateDeviceID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
        }
        if processTapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(processTapID)
            processTapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    private static func appendMonoMix(
        of bufferList: UnsafeMutableAudioBufferListPointer,
        isNonInterleaved: Bool,
        channelsPerFrame: Int,
        sampleRate: Double,
        to channelBuffer: MeetingChannelBuffer
    ) {
        if isNonInterleaved {
            // One buffer per channel.
            let channelBuffers = bufferList.compactMap { audioBuffer -> UnsafeBufferPointer<Float>? in
                guard let data = audioBuffer.mData else { return nil }
                return UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self),
                                           count: Int(audioBuffer.mDataByteSize) / MemoryLayout<Float>.size)
            }
            guard let frameCount = channelBuffers.map(\.count).min(), frameCount > 0 else { return }
            var mono = [Float](repeating: 0, count: frameCount)
            for channel in channelBuffers {
                for frameIndex in 0..<frameCount { mono[frameIndex] += channel[frameIndex] }
            }
            let scale = 1 / Float(channelBuffers.count)
            for frameIndex in 0..<frameCount { mono[frameIndex] *= scale }
            mono.withUnsafeBufferPointer { channelBuffer.append($0, sampleRate: sampleRate) }
        } else {
            for audioBuffer in bufferList {
                guard let data = audioBuffer.mData else { continue }
                let channelCount = max(1, Int(audioBuffer.mNumberChannels == 0 ? UInt32(channelsPerFrame) : audioBuffer.mNumberChannels))
                let sampleCount = Int(audioBuffer.mDataByteSize) / MemoryLayout<Float>.size
                let frameCount = sampleCount / channelCount
                guard frameCount > 0 else { continue }
                let interleaved = data.assumingMemoryBound(to: Float.self)
                var mono = [Float](repeating: 0, count: frameCount)
                for frameIndex in 0..<frameCount {
                    var sum: Float = 0
                    for channelIndex in 0..<channelCount { sum += interleaved[frameIndex * channelCount + channelIndex] }
                    mono[frameIndex] = sum / Float(channelCount)
                }
                mono.withUnsafeBufferPointer { channelBuffer.append($0, sampleRate: sampleRate) }
            }
        }
    }
}

nonisolated enum MeetingCaptureError: LocalizedError {
    case noMicrophone
    case coreAudio(String, OSStatus)

    var errorDescription: String? {
        switch self {
        case .noMicrophone: return "No microphone is available."
        case .coreAudio(let what, let status): return "Wisp \(what) (error \(status))."
        }
    }
}

// MARK: - Core Audio lookups

nonisolated enum MeetingAudioProcesses {
    /// Core Audio's process objects whose bundle identifier starts with the prefix (an app and its
    /// helpers). Only processes that have used audio are listed by Core Audio.
    static func processObjects(withBundleIdentifierPrefix prefix: String) -> [AudioObjectID] {
        allProcessObjects().filter { bundleIdentifier(ofProcessObject: $0).hasPrefix(prefix) }
    }

    static func processObject(forProcessIdentifier processIdentifier: pid_t) -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var qualifier = processIdentifier
        var processObjectID = AudioObjectID(kAudioObjectUnknown)
        var byteCount = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address,
            UInt32(MemoryLayout<pid_t>.size), &qualifier, &byteCount, &processObjectID
        )
        return status == noErr && processObjectID != kAudioObjectUnknown ? processObjectID : nil
    }

    static func defaultOutputDeviceUID() -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var byteCount = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &byteCount, &deviceID) == noErr,
              deviceID != kAudioObjectUnknown else { return nil }
        var uidAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uid: Unmanaged<CFString>?
        var uidByteCount = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(deviceID, &uidAddress, 0, nil, &uidByteCount, &uid) == noErr, let uid else { return nil }
        return uid.takeRetainedValue() as String
    }

    private static func allProcessObjects() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var byteCount: UInt32 = 0
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &byteCount) == noErr, byteCount > 0 else { return [] }
        var processObjects = [AudioObjectID](repeating: 0, count: Int(byteCount) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(systemObject, &address, 0, nil, &byteCount, &processObjects) == noErr else { return [] }
        return processObjects
    }

    private static func bundleIdentifier(ofProcessObject processObject: AudioObjectID) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var bundleIdentifier: Unmanaged<CFString>?
        var byteCount = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(processObject, &address, 0, nil, &byteCount, &bundleIdentifier) == noErr,
              let bundleIdentifier else { return "" }
        return bundleIdentifier.takeRetainedValue() as String
    }
}
