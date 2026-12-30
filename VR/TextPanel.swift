import SceneKit
import UIKit

/// Painel de texto na cena. A imagem só é redesenhada quando o texto muda.
@MainActor
final class TextPanel {
    let node: SCNNode
    private let plane: SCNPlane
    private let fontSize: CGFloat
    private let hasBackground: Bool
    private let color: UIColor
    private var lastText: String?

    /// `width` e `height` em metros.
    init(width: CGFloat, height: CGFloat, fontSize: CGFloat = 44, hasBackground: Bool = true, color: UIColor = .white) {
        plane = SCNPlane(width: width, height: height)
        self.fontSize = fontSize
        self.hasBackground = hasBackground
        self.color = color
        node = SCNNode(geometry: plane)
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        plane.materials = [material]
        node.renderingOrder = 50
        node.castsShadow = false
    }

    func show(_ text: String) {
        guard text != lastText else { return }
        lastText = text
        node.isHidden = text.isEmpty
        plane.firstMaterial?.diffuse.contents = draw(text)
    }

    private func draw(_ text: String) -> UIImage {
        let width: CGFloat = 768
        let size = CGSize(width: width, height: width * plane.height / plane.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            if hasBackground {
                let frame = CGRect(origin: .zero, size: size).insetBy(dx: 5, dy: 5)
                let shape = UIBezierPath(roundedRect: frame, cornerRadius: min(size.height * 0.28, 48))
                UIColor(red: 0.04, green: 0.06, blue: 0.16, alpha: 0.82).setFill()
                shape.fill()
                UIColor(red: 0.3, green: 0.8, blue: 1, alpha: 0.9).setStroke()
                shape.lineWidth = 4
                shape.stroke()
            }
            let limit = CGSize(width: size.width - 48, height: .greatestFiniteMagnitude)
            let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
            // Reduz a letra até cada linha caber inteira e o bloco caber na altura.
            var points = fontSize
            var content = attributed(text, points: points)
            while points > 18, content.size().width > limit.width || content.size().height > size.height - 20 {
                points *= 0.94
                content = attributed(text, points: points)
            }
            let height = content.boundingRect(with: limit, options: options, context: nil).height
            content.draw(
                with: CGRect(x: 24, y: max((size.height - height) / 2, 0), width: limit.width, height: height),
                options: options, context: nil
            )
        }
    }

    private func attributed(_ text: String, points: CGFloat) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 6
        let content = NSMutableAttributedString()
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            // A primeira linha é o título.
            let font = index == 0
                ? UIFont.systemFont(ofSize: points, weight: .heavy)
                : UIFont.systemFont(ofSize: points * 0.72, weight: .medium)
            content.append(NSAttributedString(
                string: (index == 0 ? "" : "\n") + line,
                attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
            ))
        }
        return content
    }
}
