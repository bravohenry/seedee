import AVFoundation

/// 主界面的操作音效。全部在自己的队列上做，不会拖慢界面；面板关上后音频引擎也停掉。
final class PanelSounds: @unchecked Sendable {
    private enum Sound: String, CaseIterable {
        case press, release, knob, disc, on, off, open, close
        var count: Int {
            switch self {
            case .press: 3
            case .knob: 8
            case .disc: 6
            default: 1
            }
        }
    }

    private struct Voice { var player: AVAudioPlayerNode; var pitch: AVAudioUnitVarispeed }

    private let queue = DispatchQueue(label: "Seedee.sounds", qos: .userInteractive)
    // 下面的都只在 `queue` 上读写。
    private let engine = AVAudioEngine()
    private var clips: [Sound: [AVAudioPCMBuffer]] = [:]
    private var voices: [Voice] = []
    private var nextVoice = 0
    private var last: [Sound: Int] = [:]
    /// 0 表示关着。
    private var gain: Float = 0
    /// 每次开关加一。关上后等声音放完才停引擎，其间又打开就不停。
    private var generation = 0
    private var door: Voice?
    private var knobReady: TimeInterval = 0
    private var turning = (travelled: 0.0, ready: 0.0, movedAt: 0.0)

    init(directory: URL?) {
        // 先解好码，第一下才不会迟到。
        queue.async { [self] in
            guard let directory else { return }
            for sound in Sound.allCases {
                clips[sound] = (1...sound.count).compactMap { index in
                    let name = sound.rawValue + (sound.count > 1 ? "\(index)" : "")
                    guard let file = try? AVAudioFile(forReading: directory.appending(path: name + ".wav")),
                          let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
                          (try? file.read(into: buffer)) != nil else { return nil }
                    return buffer
                }
            }
        }
    }

    func update(isOn: Bool, volume: Double) {
        queue.async { [self] in gain = isOn ? Float(pow(volume / 80, 2)) : 0 }
    }

    func panelOpened() {
        queue.async { [self] in
            generation += 1
            turnDoor(.open)
        }
    }

    func panelClosed() {
        queue.async { [self] in
            generation += 1
            let current = generation
            turnDoor(.close)
            queue.asyncAfter(deadline: .now() + 1) { [self] in if generation == current { engine.stop() } }
        }
    }

    /// 开到一半反悔时，前一声先收住。
    private func turnDoor(_ sound: Sound) {
        door?.player.volume = 0
        door = play(sound)
    }

    func press() { queue.async { [self] in play(.press) } }
    func release() { queue.async { [self] in play(.release) } }
    func toggle(_ isOn: Bool) { queue.async { [self] in play(isOn ? .on : .off) } }

    /// 每格一下，一次转过多格时最多响三下。
    func knob(steps: Int) {
        queue.async { [self] in
            let now = CACurrentMediaTime()
            guard steps > 0, now >= knobReady else { return }
            let count = min(3, steps)
            for index in 0..<count { queue.asyncAfter(deadline: .now() + Double(index) * 0.022) { [self] in play(.knob) } }
            knobReady = now + 0.012 + Double(count - 1) * 0.022
        }
    }

    /// 每转 6 度一下，转得慢时轻一些。
    func disc(degrees: Double) {
        queue.async { [self] in
            let now = CACurrentMediaTime()
            let speed = abs(degrees) / min(max(now - turning.movedAt, 0.008), 0.1)
            turning.movedAt = now
            turning.travelled += abs(degrees)
            guard turning.travelled >= 6 else { return }
            turning.travelled.formTruncatingRemainder(dividingBy: 6)
            guard now >= turning.ready else { return }
            turning.ready = now + 0.026
            play(.disc, gain: Float(0.7 + 0.3 * min(1, speed / 240)))
        }
    }

    func discReleased() { queue.async { [self] in (turning.travelled, turning.movedAt) = (0, 0) } }

    /// 按方向键一下跳很多度，摊到约四分之一秒里响。
    func discSkipped(degrees: Double) {
        for index in 0..<9 {
            queue.asyncAfter(deadline: .now() + Double(index) * 0.03) { [self] in disc(degrees: degrees / 9) }
        }
    }

    @discardableResult
    private func play(_ sound: Sound, gain extra: Float = 1) -> Voice? {
        guard gain > 0, let options = clips[sound], !options.isEmpty else { return nil }
        var index = Int.random(in: options.indices)
        if options.count > 1, index == last[sound] { index = (index + 1) % options.count }
        last[sound] = index
        // 音高和音量每次略有不同，听起来才不机械。
        let variation = Float.random(in: -1...1)
        guard start(options[index].format), let buffer = scaled(options[index], by: gain * extra * pow(10, variation / 20)) else { return nil }
        let voice = voices[nextVoice]
        nextVoice = (nextVoice + 1) % voices.count
        voice.player.stop()
        voice.player.volume = 1
        voice.pitch.rate = 1 + variation * 0.015
        voice.player.scheduleBuffer(buffer)
        voice.player.play()
        return voice
    }

    private func start(_ format: AVAudioFormat) -> Bool {
        if voices.isEmpty {
            voices = (0..<10).map { _ in
                let voice = Voice(player: AVAudioPlayerNode(), pitch: AVAudioUnitVarispeed())
                engine.attach(voice.player)
                engine.attach(voice.pitch)
                engine.connect(voice.player, to: voice.pitch, format: format)
                engine.connect(voice.pitch, to: engine.mainMixerNode, format: format)
                return voice
            }
        }
        // 换了输出设备时引擎会自己停下，下一声再启动。没有输出设备就不响。
        if !engine.isRunning { try? engine.start() }
        return engine.isRunning
    }

    /// 音量可以调到比录音更响，节点自己的音量最大只有 1。
    private func scaled(_ source: AVAudioPCMBuffer, by gain: Float) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength),
              let from = source.floatChannelData, let to = copy.floatChannelData else { return nil }
        copy.frameLength = source.frameLength
        for channel in 0..<Int(source.format.channelCount) {
            for frame in 0..<Int(source.frameLength) { to[channel][frame] = min(max(from[channel][frame] * gain, -1), 1) }
        }
        return copy
    }
}
