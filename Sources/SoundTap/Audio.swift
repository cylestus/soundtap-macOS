import AppKit
import CoreAudio
import Foundation
import RTMixer
let audioSystem = AudioObjectID(kAudioObjectSystemObject)
func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}
func readValue<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
    var a = address(selector, scope); var value = initial; var size = UInt32(MemoryLayout<T>.size)
    let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(id, &a, 0, nil, &size, UnsafeMutableRawPointer($0)) }
    return status == noErr ? value : nil
}
func readString(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var a = address(selector); var result: Unmanaged<CFString>?; var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &result) == noErr, let result else { return nil }
    return result.takeRetainedValue() as String
}
func readIDs(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
    var a = address(selector, scope); var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
    var result = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    let status = result.withUnsafeMutableBufferPointer { AudioObjectGetPropertyData(id, &a, 0, nil, &size, $0.baseAddress!) }
    return status == noErr ? result : []
}
func defaultOutput() -> AudioObjectID { readValue(audioSystem, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)) ?? 0 }
struct OutputDevice: Identifiable { let id: AudioObjectID; let name: String }
func outputDevices() -> [OutputDevice] {
    readIDs(audioSystem, kAudioHardwarePropertyDevices).compactMap { id in
        guard !readIDs(id, kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput).isEmpty, let name = readString(id, kAudioObjectPropertyName) else { return nil }
    guard !(readString(id, kAudioDevicePropertyDeviceUID)?.hasPrefix("org.soundtap.aggregate.") ?? false) else { return nil }
        return OutputDevice(id: id, name: name)
    }
}
func selectOutput(_ id: AudioObjectID) -> OSStatus {
    var a = address(kAudioHardwarePropertyDefaultOutputDevice); var value = id
    return AudioObjectSetPropertyData(audioSystem, &a, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &value)
}
struct PlayingApp { let id: String; let name: String; let path: String; var processes: [AudioObjectID] }
private var lastDiscoveredAudio = Set<String>()
func playingApps() -> [PlayingApp] {
    var groups: [String: PlayingApp] = [:]
    var discovered = Set<String>()
    for object in readIDs(audioSystem, kAudioHardwarePropertyProcessObjectList) {
        guard readValue(object, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1,
              let pid = readValue(object, kAudioProcessPropertyPID, pid_t(0)), pid > 0, pid != getpid() else { continue }
        let bundleID = readString(object, kAudioProcessPropertyBundleID)
        let executable = processExecutablePath(pid)
        let owner = resolveAudioOwner(pid: pid, bundleID: bundleID, executable: executable)
        let entry = "SoundTap audio pid=\(pid) object=\(object) bundle=\(bundleID ?? "<unknown>") executable=\(executable ?? "<unknown>") owner=\(owner?.name ?? "<unresolved>")"
        discovered.insert(entry)
        guard let owner = owner else { continue }
        if groups[owner.id] == nil {
            groups[owner.id] = PlayingApp(id: owner.id, name: owner.name, path: owner.path, processes: [])
        }
        groups[owner.id]?.processes.append(object)
    }
    for entry in discovered.subtracting(lastDiscoveredAudio).sorted() { NSLog("%@", entry) }
    lastDiscoveredAudio = discovered
    return groups.values.map { app in var a = app; a.processes.sort(); return a }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
}
struct AudioFailure: LocalizedError { let message: String; var errorDescription: String? { message } }
func check(_ status: OSStatus, _ operation: String) throws { if status != noErr { throw AudioFailure(message: "\(operation) failed (\(status)).") } }
func supported(_ format: AudioStreamBasicDescription) -> Bool {
    format.mFormatID == kAudioFormatLinearPCM && format.mBitsPerChannel == 32 && (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0 && (format.mFormatFlags & kAudioFormatFlagIsBigEndian) == 0
}
final class TapSession {
    let processes: [AudioObjectID]
    private let description: CATapDescription
    private var tap: AudioObjectID = 0
    private var aggregate: AudioObjectID = 0
    private var mixer: OpaquePointer?
    var active = false
    var lastCallback: UInt32 = 0
    var stalledTicks = 0
    var waitingTicks = 0
    init(processes: [AudioObjectID], output: AudioObjectID) throws {
        self.processes = processes
        description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.uuid = UUID(); description.isPrivate = true; description.muteBehavior = .unmuted
        do {
            try check(AudioHardwareCreateProcessTap(description, &tap), "Creating process tap")
            guard let uid = readString(output, kAudioDevicePropertyDeviceUID) else { throw AudioFailure(message: "Output device has no UID.") }
            let spec: [String: Any] = [
                kAudioAggregateDeviceNameKey: "SoundTap private output",
                kAudioAggregateDeviceUIDKey: "org.soundtap.aggregate.\(UUID().uuidString)",
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceMainSubDeviceKey: uid,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
                kAudioAggregateDeviceTapAutoStartKey: true
            ]
            try check(AudioHardwareCreateAggregateDevice(spec as CFDictionary, &aggregate), "Creating aggregate device")
            guard let inputFormat = readValue(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription()), supported(inputFormat),
                  let outputFormat = readValue(aggregate, kAudioDevicePropertyStreamFormat, AudioStreamBasicDescription(), scope: kAudioDevicePropertyScopeOutput), supported(outputFormat) else { throw AudioFailure(message: "This output format is not supported safely.") }
            var status: OSStatus = noErr
            mixer = RTMixerCreate(aggregate, 0, &status)
            try check(status, "Creating audio callback")
            guard let mixer else { throw AudioFailure(message: "Could not allocate audio callback.") }
            try check(RTMixerStart(mixer), "Starting audio callback")
        } catch {
            close(); throw error
        }
    }
    func poll(gain: Float) throws -> Float {
        guard let mixer else { return 0 }
        let callbacks = RTMixerCallbacks(mixer); stalledTicks = callbacks == lastCallback ? stalledTicks + 1 : 0; lastCallback = callbacks
        if stalledTicks > 10 { throw AudioFailure(message: "Audio callback stopped. Original audio was restored.") }
        let peak = RTMixerTakePeak(mixer)
        if !active {
            waitingTicks += 1
            if peak > 0.00001 && callbacks > 0 {
                description.muteBehavior = .mutedWhenTapped
                var a = address(kAudioTapPropertyDescription); var ref = Unmanaged.passUnretained(description).toOpaque()
                try check(AudioObjectSetPropertyData(tap, &a, 0, nil, UInt32(MemoryLayout.size(ofValue: ref)), &ref), "Activating tap")
                active = true
            }
        }
        RTMixerSetGain(mixer, active ? gain : 0)
        return peak
    }
    func close() {
        if let mixer { RTMixerDestroy(mixer); self.mixer = nil }
        if aggregate != 0 { AudioHardwareDestroyAggregateDevice(aggregate); aggregate = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }
    deinit { close() }
}
