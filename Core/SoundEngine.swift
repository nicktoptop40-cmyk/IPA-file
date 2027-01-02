import AVFoundation

enum SoundEffect: CaseIterable {
    case select, collect, jump, crash, discover, step, intro, portal

    /// Notas em hertz, tocadas em sequência, e a duração de cada uma em segundos.
    var notes: (frequencies: [Double], length: Double) {
        switch self {
        case .select: ([880, 1320], 0.05)
        case .collect: ([1175, 1568], 0.06)
        case .jump: ([392, 523, 659], 0.04)
        case .crash: ([196, 147, 98], 0.12)
        case .step: ([150, 95], 0.035)
        case .intro: ([131, 196, 262, 392], 0.32)
        case .portal: ([392, 523, 784, 1047, 1568], 0.13)
        case .discover: ([523, 659, 784, 1047], 0.11)
        }
    }
}

/// Efeitos sintetizados em memória: o app não precisa de arquivos de áudio.
@MainActor
final class SoundEngine {
    private let engine = AVAudioEngine()
    private var players: [SoundEffect: AVAudioPlayerNode] = [:]
    private var buffers: [SoundEffect: AVAudioPCMBuffer] = [:]
    private var isPrepared = false

    func play(_ effect: SoundEffect, settings: AppSettings) {
        guard settings.soundEnabled, settings.volume > 0 else { return }
        prepare()
        if !engine.isRunning { try? engine.start() }
        guard engine.isRunning, let player = players[effect], let buffer = buffers[effect] else { return }
        player.volume = Float(settings.volume)
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        player.play()
    }

    func stop() {
        engine.stop()
    }

    private func prepare() {
        guard !isPrepared, let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return }
        isPrepared = true
        for effect in SoundEffect.allCases {
            guard let buffer = Self.synthesize(effect, format: format) else { continue }
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            players[effect] = player
            buffers[effect] = buffer
        }
        engine.prepare()
    }

    static func synthesize(_ effect: SoundEffect, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let (frequencies, length) = effect.notes
        let perNote = Int(length * format.sampleRate)
        let count = perNote * frequencies.count
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        for index in 0..<count {
            let progress = Double(index % perNote) / Double(perNote)
            // Envelope em arco: começa e termina em zero, sem estalos.
            let envelope = sin(progress * .pi)
            let phase = 2 * Double.pi * frequencies[index / perNote] * Double(index) / format.sampleRate
            samples[index] = Float(sin(phase) * envelope * 0.4)
        }
        return buffer
    }
}
