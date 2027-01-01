import CoreGraphics
import QuartzCore
import simd

/// Posição de uma janela em volta do usuário. Ela sempre fica de frente para os olhos.
struct WindowPlacement: Equatable {
    /// Radianos. Positivo: esquerda e cima.
    var yaw: Float
    var pitch: Float
    /// Metros.
    var distance: Float
    var width: Float
    /// Ponto em volta do qual a janela fica. Só muda em 6DOF, nas janelas que acompanham o usuário.
    var origin = SIMD3<Float>.zero

    static let distanceRange: ClosedRange<Float> = 0.7...4
    static let pitchLimit: Float = 1.0
    static let widthRange: ClosedRange<Float> = 0.5...3.2

    var orientation: simd_quatf { HeadMath.orientation(HeadAngles(yaw: yaw, pitch: pitch)) }
    var center: SIMD3<Float> { origin + orientation.act(SIMD3(0, 0, -distance)) }

    /// Ponto 3D de uma posição da janela, em pontos do UIKit, com Y para baixo.
    func position(of point: CGPoint, size: CGSize) -> SIMD3<Float> {
        let scale = width / Float(size.width)
        let x = Float(point.x - size.width / 2) * scale
        let y = Float(size.height / 2 - point.y) * scale
        return center + orientation.act(SIMD3(x, y, 0))
    }

    /// Onde o raio toca o plano da janela, mesmo fora das bordas.
    func hit(origin: SIMD3<Float>, direction: SIMD3<Float>, size: CGSize) -> (point: CGPoint, distance: Float)? {
        let normal = orientation.act(SIMD3(0, 0, 1))
        let slope = simd_dot(direction, normal)
        guard abs(slope) > 0.0001 else { return nil }
        let along = simd_dot(center - origin, normal) / slope
        guard along > 0 else { return nil }
        let local = orientation.inverse.act(origin + direction * along - center)
        let scale = Float(size.width) / width
        return (CGPoint(
            x: size.width / 2 + CGFloat(local.x * scale), y: size.height / 2 - CGFloat(local.y * scale)
        ), along)
    }
}

/// Câmera de um olho e a região da tela onde ele aparece.
struct EyeView {
    var viewport: CGRect
    /// Leva do espaço do corpo para o da câmera.
    var worldToCamera: simd_float4x4
    /// Campo de visão vertical, em graus.
    var fieldOfView: Double
    var lens = LensUniforms()

    /// Ponto da tela onde a lente mostra um ponto 3D. É o inverso exato de Lens.metal.
    func project(_ point: SIMD3<Float>) -> CGPoint? {
        let local = worldToCamera * SIMD4(point, 1)
        guard local.z < -0.05 else { return nil }
        let aspect = Float(viewport.width / viewport.height)
        let reach = tan(Float(fieldOfView) * .pi / 360)
        let stretch = SIMD2(aspect, 1)
        // Metade da altura vale 0,5, como no shader.
        let source = SIMD2(local.x, -local.y) / (-local.z * reach) * 0.5 * lens.scale
        let bent = LensGeometry.undistort(source, k1: lens.k1, k2: lens.k2)
        let place = lens.center + bent / stretch
        return CGPoint(
            x: viewport.minX + CGFloat(place.x) * viewport.width,
            y: viewport.minY + CGFloat(place.y) * viewport.height
        )
    }
}

/// Transformação projetiva 2D (3x3), que o Core Animation aplica na GPU.
struct Homography {
    var matrix: simd_double3x3

    /// Leva o retângulo de origem zero e tamanho `size` aos quatro cantos: cima-esquerda, cima-direita,
    /// baixo-direita, baixo-esquerda.
    init?(size: CGSize, corners: [CGPoint]) {
        guard corners.count == 4, size.width > 0, size.height > 0 else { return nil }
        let p = corners.map { SIMD2(Double($0.x), Double($0.y)) }
        let d1 = p[1] - p[2], d2 = p[3] - p[2]
        let s = p[0] - p[1] + p[2] - p[3]
        let divisor = d1.x * d2.y - d2.x * d1.y
        guard abs(divisor) > 0.000001 else { return nil }
        let g = (s.x * d2.y - d2.x * s.y) / divisor
        let h = (d1.x * s.y - s.x * d1.y) / divisor
        let unit = simd_double3x3(
            SIMD3(p[1].x - p[0].x + g * p[1].x, p[1].y - p[0].y + g * p[1].y, g),
            SIMD3(p[3].x - p[0].x + h * p[3].x, p[3].y - p[0].y + h * p[3].y, h),
            SIMD3(p[0].x, p[0].y, 1)
        )
        matrix = unit * simd_double3x3(diagonal: SIMD3(1 / Double(size.width), 1 / Double(size.height), 1))
        guard abs(matrix.determinant) > 0.000000001 else { return nil }
    }

    private init(matrix: simd_double3x3) {
        self.matrix = matrix
    }

    /// Transformação que leva a imagem desta à imagem da outra.
    func transition(to other: Homography) -> Homography {
        let result = other.matrix * matrix.inverse
        return Homography(matrix: result * (1 / result.columns.2.z))
    }

    func apply(_ point: CGPoint) -> CGPoint {
        let v = matrix * SIMD3(Double(point.x), Double(point.y), 1)
        return CGPoint(x: v.x / v.z, y: v.y / v.z)
    }

    var transform: CATransform3D {
        var t = CATransform3DIdentity
        let m = matrix * (1 / matrix.columns.2.z)
        t.m11 = m.columns.0.x; t.m12 = m.columns.0.y; t.m14 = m.columns.0.z
        t.m21 = m.columns.1.x; t.m22 = m.columns.1.y; t.m24 = m.columns.1.z
        t.m41 = m.columns.2.x; t.m42 = m.columns.2.y
        return t
    }
}
