// 改动记录：2026-12-24 新建赛车声效：引擎轰鸣随速度升调、氮气呼啸、超车风声、撞车闷响
import AVFoundation

final class SoundEngine {
    static let shared = SoundEngine()
    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private let fxPlayer = AVAudioPlayerNode()
    private var phase: Double = 0
    var speedRatio: Double = 0
    var nitroOn = false
    var running = false
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList in
            guard let self else { return noErr }
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let sr = 44100.0
            let freq = 55 + self.speedRatio * 190
            let gain: Float = self.running ? Float(0.05 + self.speedRatio * 0.1) : 0
            for frame in 0..<Int(frameCount) {
                self.phase += freq / sr
                if self.phase > 1 { self.phase -= 1 }
                let t = self.phase * 2 * Double.pi
                var sample = sin(t) * 0.6 + sin(t * 2) * 0.3 + sin(t * 3.01) * 0.18
                if self.nitroOn { sample += Double.random(in: -0.35...0.35) }
                let value = Float(sample) * gain
                for buffer in abl {
                    let ptr = buffer.mData!.assumingMemoryBound(to: Float.self)
                    ptr[frame] = value
                }
            }
            return noErr
        }
        sourceNode = node
        engine.attach(node)
        engine.attach(fxPlayer)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.connect(fxPlayer, to: engine.mainMixerNode, format: format)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        try? engine.start()
        fxPlayer.play()
    }

    private func playNoise(duration: Double, volume: Float, lowpass: Bool) {
        start()
        let sr = 44100.0
        let frames = AVAudioFrameCount(sr * duration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!,
                                            frameCapacity: frames) else { return }
        buffer.frameLength = frames
        let ptr = buffer.floatChannelData![0]
        var last: Float = 0
        for i in 0..<Int(frames) {
            let env = Float(1 - Double(i) / Double(frames))
            var v = Float.random(in: -1...1)
            if lowpass { last = last * 0.92 + v * 0.08; v = last * 6 }
            ptr[i] = v * env * volume
        }
        fxPlayer.scheduleBuffer(buffer, at: nil, options: [])
        if !fxPlayer.isPlaying { fxPlayer.play() }
    }

    func whoosh() { playNoise(duration: 0.35, volume: 0.25, lowpass: false) }
    func crash() { playNoise(duration: 0.7, volume: 0.7, lowpass: true) }
    func beep() { playNoise(duration: 0.12, volume: 0.15, lowpass: true) }
}
