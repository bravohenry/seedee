import AudioToolbox
import CoreAudio
import Observation

/// Mac 当前输出设备的音量，和键盘音量键调的是同一个。
@MainActor
@Observable
final class SystemVolume {
    /// 0 到 1，静音时是 0。nil 表示这个设备不归 Mac 调，比如有些外接显示器。
    private(set) var level: Double?

    @ObservationIgnored private var device = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var listener: AudioObjectPropertyListenerBlock?
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let output = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
    private static let volume = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    private static let mute = address(kAudioDevicePropertyMute)

    init() {
        var output = Self.output
        AudioObjectAddPropertyListenerBlock(Self.system, &output, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.follow() }
        }
        follow()
    }

    func set(_ new: Double) {
        guard level != nil else { return }
        let new = min(max(new, 0), 1)
        // 静音时往上拧，和按音量键一样会恢复出声。
        if new > 0, read(Self.mute, UInt32(0)) == 1 { write(Self.mute, UInt32(0)) }
        write(Self.volume, Float32(new))
        // 设备稍后才通知，连着拧时下一格要从这里接着算。
        level = new
    }

    /// 换到当前的输出设备。
    private func follow() {
        if let listener {
            for var address in [Self.volume, Self.mute] { AudioObjectRemovePropertyListenerBlock(device, &address, .main, listener) }
        }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.refresh() } }
        self.listener = listener
        device = Self.read(Self.system, Self.output, AudioObjectID(kAudioObjectUnknown)) ?? AudioObjectID(kAudioObjectUnknown)
        for var address in [Self.volume, Self.mute] where AudioObjectHasProperty(device, &address) {
            AudioObjectAddPropertyListenerBlock(device, &address, .main, listener)
        }
        refresh()
    }

    private func refresh() {
        var (address, isSettable) = (Self.volume, DarwinBoolean(false))
        let canSet = AudioObjectHasProperty(device, &address)
            && AudioObjectIsPropertySettable(device, &address, &isSettable) == noErr && isSettable.boolValue
        let new = canSet ? read(Self.volume, Float32(0)).map { read(Self.mute, UInt32(0)) == 1 ? 0 : Double($0) } : nil
        if level != new { level = new }
    }

    // MARK: 读写属性

    private static func address(
        _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<Value: BitwiseCopyable>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ initial: Value) -> Value? {
        var (address, value, size) = (address, initial, UInt32(MemoryLayout<Value>.size))
        guard AudioObjectHasProperty(object, &address),
              AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private func read<Value: BitwiseCopyable>(_ address: AudioObjectPropertyAddress, _ initial: Value) -> Value? {
        Self.read(device, address, initial)
    }

    private func write<Value: BitwiseCopyable>(_ address: AudioObjectPropertyAddress, _ value: Value) {
        var (address, value) = (address, value)
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Value>.size), &value)
    }
}
