#if DEBUG
import QuartzCore
import simd

/// Mãos de mentira para o CI fotografar os estilos sem câmera: `-maos YES`.
enum DemoHands {
    static func frame(head: HeadPose) -> HandFrame {
        var frame = HandFrame()
        frame.left = hand(.left, curl: [0, 0, 0, 0], gesture: .openPalm, head: head)
        frame.left?.menuProgress = 0.5
        frame.right = hand(.right, curl: [0, 0.9, 1, 1], gesture: .point, head: head)
        return frame
    }

    private static func hand(_ hand: Hand, curl: [Float], gesture: HandGesture, head: HeadPose) -> TrackedHand? {
        var points = [SIMD3<Float>](repeating: .zero, count: 21)
        points[1] = SIMD3(0.026, 0.02, 0)
        points[2] = SIMD3(0.045, 0.045, 0)
        points[3] = SIMD3(0.058, 0.068, 0)
        points[4] = SIMD3(0.07, 0.088, 0)
        for finger in 0..<4 {
            let base = SIMD3<Float>(0.028 - Float(finger) * 0.02, 0.092 - abs(Float(finger) - 1) * 0.006, 0)
            let start = 5 + finger * 4
            let bend = curl[finger]
            points[start] = base
            points[start + 1] = base + SIMD3((1.5 - Float(finger)) * 0.004, 0.042 * (1 - bend * 0.55), -0.03 * bend)
            points[start + 2] = points[start + 1] + SIMD3(0, 0.025 * (1 - 2 * bend), -0.01 * bend)
            points[start + 3] = points[start + 2] + SIMD3(0, 0.022 * (1 - 2.4 * bend), 0)
        }
        // Costas da mão para o usuário: o polegar fica do lado de dentro.
        let place = SIMD3<Float>(hand.side * 0.13, -0.16, -0.42)
        let lean = simd_quatf(angle: -0.5, axis: SIMD3(1, 0, 0))
        let joints = points.map { point in
            head.position + head.orientation.act(lean.act(SIMD3(-hand.side * point.x, point.y, point.z)) + place)
        }
        return HandPose(joints: joints).map { TrackedHand(pose: $0, gesture: gesture, joints: joints) }
    }
}
#endif
