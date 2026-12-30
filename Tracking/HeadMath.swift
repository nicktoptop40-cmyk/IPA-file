import simd
import UIKit

struct HeadAngles: Equatable {
    /// Radianos. Positivo: esquerda, cima, inclinação à esquerda.
    var yaw: Float = 0
    var pitch: Float = 0
    var roll: Float = 0
}

struct HeadPose: Equatable {
    var orientation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    /// Metros em relação ao ponto de calibração. Sempre zero em 3DOF.
    var position = SIMD3<Float>.zero
}

/// Conversões entre os sensores e a câmera do SceneKit (Y para cima, olhando para -Z).
enum HeadMath {
    static let identity = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

    static func rotation(_ angle: Float, _ x: Float, _ y: Float, _ z: Float) -> simd_quatf {
        simd_quatf(angle: angle, axis: SIMD3(x, y, z))
    }

    /// `attitude` leva vetores do aparelho para a referência do CoreMotion, que tem Z para cima.
    static func cameraOrientation(attitude: simd_quatf, interface: UIInterfaceOrientation) -> simd_quatf {
        let zUpToYUp = rotation(-.pi / 2, 1, 0, 0)
        return zUpToYUp * attitude * rotation(screenAngle(interface), 0, 0, 1)
    }

    /// A câmera do ARKit usa a tela em paisagem com o botão Início à direita como referência.
    static func cameraOrientation(arCamera: simd_quatf, interface: UIInterfaceOrientation) -> simd_quatf {
        arCamera * rotation(screenAngle(interface) + .pi / 2, 0, 0, 1)
    }

    private static func screenAngle(_ interface: UIInterfaceOrientation) -> Float {
        switch interface {
        case .landscapeRight: -.pi / 2
        case .landscapeLeft: .pi / 2
        case .portraitUpsideDown: .pi
        default: 0
        }
    }

    static func angles(of orientation: simd_quatf) -> HeadAngles {
        let forward = orientation.act(SIMD3(0, 0, -1))
        let right = orientation.act(SIMD3(1, 0, 0))
        let up = orientation.act(SIMD3(0, 1, 0))
        return HeadAngles(
            yaw: atan2(-forward.x, -forward.z),
            pitch: asin(min(max(forward.y, -1), 1)),
            roll: atan2(right.y, up.y)
        )
    }

    static func orientation(_ angles: HeadAngles) -> simd_quatf {
        rotation(angles.yaw, 0, 1, 0) * rotation(angles.pitch, 1, 0, 0) * rotation(angles.roll, 0, 0, 1)
    }

    /// Amplia ou reduz o giro. Em 1.0 devolve a leitura sem alteração.
    static func scaled(_ orientation: simd_quatf, sensitivity: Float) -> simd_quatf {
        guard abs(sensitivity - 1) > 0.001 else { return orientation }
        var angles = Self.angles(of: orientation)
        angles.yaw *= sensitivity
        angles.pitch = min(max(angles.pitch * sensitivity, -.pi / 2 + 0.01), .pi / 2 - 0.01)
        return Self.orientation(angles)
    }

    /// Fração a avançar até a nova leitura, independente da taxa de quadros.
    static func blend(smoothing: Float, elapsed: Float) -> Float {
        guard smoothing > 0.001 else { return 1 }
        return 1 - exp(-elapsed / (smoothing * 0.12))
    }
}
