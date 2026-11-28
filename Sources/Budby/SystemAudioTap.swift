import AudioToolbox
import CoreAudio
import Foundation

/// Захоплення всього звуку системи через Core Audio process tap (macOS 14.2+).
/// Звук нікуди не пишеться: семпли одразу йдуть в аналізатор і забуваються.
final class SystemAudioTap {
    enum TapError: LocalizedError {
        case osStatus(String, OSStatus)
        var errorDescription: String? {
            switch self {
            case let .osStatus(what, st): L("%@ (код %@)", "\(what)", "\(st)")
            }
        }
    }

    /// Викликається на аудіочерзі з моно-семплами.
    var onSamples: ((UnsafeBufferPointer<Float>, Double) -> Void)?

    private let queue = DispatchQueue(label: "budby.audio", qos: .userInteractive)
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var sampleRate: Double = 48_000
    private var mono: [Float] = []
    private var outputListener: AudioObjectPropertyListenerBlock?

    var analysisQueue: DispatchQueue { queue }
    /// Скільки звук «їде» від нас до вух (Bluetooth-навушники — 0,15–0,3 с).
    private(set) var outputLatency: Double = 0

    func start() throws {
        stop()
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        desc.name = "Budby"
        desc.isPrivate = true
        desc.muteBehavior = .unmuted

        var tap = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(desc, &tap), L("Немає доступу до звуку системи"))
        tapID = tap

        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        try check(AudioObjectGetPropertyData(tapID, &addr, 0, nil, &size, &asbd), L("Не вдалось прочитати формат звуку"))
        sampleRate = asbd.mSampleRate > 0 ? asbd.mSampleRate : 48_000

        let outputUID = try Self.defaultOutputUID()
        outputLatency = Self.latency(ofDeviceUID: outputUID)
        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Budby Listener",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: desc.uuid.uuidString,
            ]],
        ]
        var aggID = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggID), L("Не вдалось створити аудіопристрій"))
        aggregateID = aggID

        let rate = sampleRate
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { [weak self] _, input, _, _, _ in
            self?.handle(input, rate: rate)
        }, L("Не вдалось під'єднатися до звуку"))
        try check(AudioDeviceStart(aggregateID, procID), L("Не вдалось почати слухати"))
        watchOutputChanges()
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, procID)
            if let procID { AudioDeviceDestroyIOProcID(aggregateID, procID) }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    deinit { stop() }

    // MARK: - Семпли

    private func handle(_ input: UnsafePointer<AudioBufferList>, rate: Double) {
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let first = list.first, first.mDataByteSize > 0 else { return }
        if list.count >= 2 {
            // окремі канали: усереднюємо
            let n = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            if mono.count < n { mono = [Float](repeating: 0, count: n) }
            for i in 0..<n { mono[i] = 0 }
            for buf in list {
                guard let p = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for i in 0..<n { mono[i] += p[i] }
            }
            let k = 1 / Float(list.count)
            for i in 0..<n { mono[i] *= k }
            mono.withUnsafeBufferPointer { onSamples?(UnsafeBufferPointer(rebasing: $0[0..<n]), rate) }
        } else {
            // переплетені канали
            let ch = max(Int(first.mNumberChannels), 1)
            let total = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let n = total / ch
            guard let p = first.mData?.assumingMemoryBound(to: Float.self) else { return }
            if mono.count < n { mono = [Float](repeating: 0, count: n) }
            for i in 0..<n {
                var s: Float = 0
                for c in 0..<ch { s += p[i * ch + c] }
                mono[i] = s / Float(ch)
            }
            mono.withUnsafeBufferPointer { onSamples?(UnsafeBufferPointer(rebasing: $0[0..<n]), rate) }
        }
    }

    // MARK: - Пристрій виводу (навушники/колонки змінились — перепідключаємось)

    private func watchOutputChanges() {
        guard outputListener == nil else { return }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { try? self?.start() }
        }
        outputListener = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main, block)
    }

    private static func defaultOutputUID() throws -> String {
        var dev = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev),
                  L("Не знайдено пристрій виводу звуку"))
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        addr.mSelector = kAudioDevicePropertyDeviceUID
        try check(AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &uid), L("Не вдалось прочитати пристрій виводу"))
        return uid!.takeRetainedValue() as String
    }

    /// Затримка виводу: затримка пристрою + запас + затримка потоку, у секундах.
    private static func latency(ofDeviceUID uid: String) -> Double {
        var dev = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr
        else { return 0 }
        func u32(_ sel: AudioObjectPropertySelector, _ obj: AudioObjectID) -> UInt32 {
            var v: UInt32 = 0
            var sz = UInt32(MemoryLayout<UInt32>.size)
            var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeOutput,
                                               mElement: kAudioObjectPropertyElementMain)
            return AudioObjectGetPropertyData(obj, &a, 0, nil, &sz, &v) == noErr ? v : 0
        }
        var frames = u32(kAudioDevicePropertyLatency, dev) + u32(kAudioDevicePropertySafetyOffset, dev)
        // затримка першого вихідного потоку
        var streamsSize: UInt32 = 0
        var sa = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput,
                                            mElement: kAudioObjectPropertyElementMain)
        if AudioObjectGetPropertyDataSize(dev, &sa, 0, nil, &streamsSize) == noErr, streamsSize > 0 {
            var streams = [AudioStreamID](repeating: 0, count: Int(streamsSize) / MemoryLayout<AudioStreamID>.size)
            if AudioObjectGetPropertyData(dev, &sa, 0, nil, &streamsSize, &streams) == noErr, let st = streams.first {
                var v: UInt32 = 0
                var sz = UInt32(MemoryLayout<UInt32>.size)
                var la = AudioObjectPropertyAddress(mSelector: kAudioStreamPropertyLatency, mScope: kAudioObjectPropertyScopeGlobal,
                                                    mElement: kAudioObjectPropertyElementMain)
                if AudioObjectGetPropertyData(st, &la, 0, nil, &sz, &v) == noErr { frames += v }
            }
        }
        var rate: Float64 = 0
        var rsz = UInt32(MemoryLayout<Float64>.size)
        var ra = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal,
                                            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(dev, &ra, 0, nil, &rsz, &rate) == noErr, rate > 0 else { return 0 }
        return min(0.5, Double(frames) / rate)
    }

    private func check(_ st: OSStatus, _ what: String) throws { try Self.check(st, what) }
    private static func check(_ st: OSStatus, _ what: String) throws {
        if st != noErr { throw TapError.osStatus(what, st) }
    }
}
