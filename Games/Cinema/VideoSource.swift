import AVFoundation
import CoreVideo
import Metal
import QuartzCore

/// Reproduz um vídeo e entrega cada quadro como textura Metal, sem cópia.
@MainActor
final class VideoSource {
    private let player: AVPlayer
    private let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferMetalCompatibilityKey as String: true
    ])
    private var cache: CVMetalTextureCache?
    /// O CoreVideo recicla a memória quando o CVMetalTexture é liberado.
    private var frames: [CVMetalTexture] = []
    private let url: URL
    private let hasAccess: Bool

    init(url: URL, volume: Double) {
        self.url = url
        hasAccess = url.startAccessingSecurityScopedResource()
        let item = AVPlayerItem(url: url)
        item.add(output)
        player = AVPlayer(playerItem: item)
        player.volume = Float(volume)
        if let device = MTLCreateSystemDefaultDevice() {
            CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player.play()
    }

    var isPlaying: Bool { player.rate > 0 }

    func togglePlayback() {
        if isPlaying {
            player.pause()
            return
        }
        if let item = player.currentItem, item.duration.isNumeric, item.currentTime() >= item.duration {
            player.seek(to: .zero)
        }
        player.play()
    }

    /// Largura dividida pela altura do vídeo, quando já conhecida.
    var aspect: Double? {
        guard let size = player.currentItem?.presentationSize, size.width > 0, size.height > 0 else { return nil }
        return size.width / size.height
    }

    func nextTexture() -> MTLTexture? {
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        guard output.hasNewPixelBuffer(forItemTime: time),
              let pixels = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil),
              let cache else { return nil }
        var frame: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            nil, cache, pixels, nil, .bgra8Unorm_srgb,
            CVPixelBufferGetWidth(pixels), CVPixelBufferGetHeight(pixels), 0, &frame
        )
        guard let frame else { return nil }
        frames.append(frame)
        if frames.count > 4 { frames.removeFirst() }
        return CVMetalTextureGetTexture(frame)
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        if hasAccess { url.stopAccessingSecurityScopedResource() }
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
    }
}
