import SceneKit

/// Corpo e cabeça do usuário na cena, com uma câmera central e uma por olho.
@MainActor
final class ViewerRig {
    /// Categorias de nós visíveis: 1 para todos, 2 só no olho esquerdo ou em tela cheia, 4 só no direito.
    static let leftOnly = 2
    static let rightOnly = 4

    /// Move o usuário pelo mundo. A origem fica na altura dos olhos.
    let body = SCNNode()
    let head = SCNNode()
    let centerCamera = SCNNode()
    let leftCamera = SCNNode()
    let rightCamera = SCNNode()

    init(farPlane: Double = 400) {
        body.addChildNode(head)
        for (node, mask) in [
            (centerCamera, 1 | Self.leftOnly), (leftCamera, 1 | Self.leftOnly), (rightCamera, 1 | Self.rightOnly)
        ] {
            let camera = SCNCamera()
            camera.projectionDirection = .vertical
            camera.zNear = 0.05
            camera.zFar = farPlane
            camera.categoryBitMask = mask
            node.camera = camera
            head.addChildNode(node)
        }
    }

    func configure(lens: LensSettings, monoFieldOfView: Double = 65) {
        let half = Float(lens.separation) / 2000
        leftCamera.simdPosition.x = -half
        rightCamera.simdPosition.x = half
        leftCamera.camera?.fieldOfView = lens.fieldOfView
        rightCamera.camera?.fieldOfView = lens.fieldOfView
        centerCamera.camera?.fieldOfView = monoFieldOfView
    }

    func apply(_ pose: HeadPose) {
        head.simdOrientation = pose.orientation
        head.simdPosition = pose.position
    }

    /// Do espaço do corpo para o da câmera, sem passar pela posição no mundo.
    func bodyToCamera(_ camera: SCNNode) -> simd_float4x4 {
        (head.simdTransform * camera.simdTransform).inverse
    }

    var eyePosition: SIMD3<Float> { head.simdWorldPosition }
    var gaze: SIMD3<Float> { head.simdWorldFront }
}
