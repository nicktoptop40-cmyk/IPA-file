import SceneKit
import UIKit

/// Mapas dos rounds.
enum GorillaMap: String, CaseIterable {
    case canyon, caves, forest

    var title: String {
        switch self {
        case .canyon: "Cânion"
        case .caves: "Cavernas"
        case .forest: "Floresta"
        }
    }

    var assetName: String {
        switch self {
        case .canyon: "GorilaCanyon"
        case .caves: "GorilaCavernas"
        case .forest: "GorilaFloresta"
        }
    }

    var previewName: String { "mapa_\(rawValue)" }

    /// A partida passa pelos três, começando pelo escolhido.
    func following(_ steps: Int) -> GorillaMap {
        let all = Self.allCases
        return all[((all.firstIndex(of: self) ?? 0) + steps) % all.count]
    }

    fileprivate var sky: (top: UIColor, horizon: UIColor) {
        switch self {
        case .canyon: (UIColor(red: 0.30, green: 0.58, blue: 0.93, alpha: 1), UIColor(red: 1, green: 0.83, blue: 0.62, alpha: 1))
        case .caves: (UIColor(red: 0.03, green: 0.03, blue: 0.08, alpha: 1), UIColor(red: 0.07, green: 0.06, blue: 0.15, alpha: 1))
        case .forest: (UIColor(red: 0.25, green: 0.60, blue: 0.95, alpha: 1), UIColor(red: 0.80, green: 0.94, blue: 0.96, alpha: 1))
        }
    }

    /// Céu, neblina e luzes do mapa.
    @MainActor
    func light(_ scene: SCNScene, in holder: SCNNode) {
        let colors = sky
        let size = CGSize(width: 16, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        scene.background.contents = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 256), format: format).image { context in
            let shades = [colors.top.cgColor, colors.horizon.cgColor, colors.horizon.cgColor] as CFArray
            guard let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: shades, locations: [0, 0.5, 1]
            ) else { return }
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
        scene.fogColor = colors.horizon
        scene.fogStartDistance = self == .caves ? 14 : 35
        scene.fogEndDistance = self == .caves ? 60 : 130
        scene.lightingEnvironment.contents = nil

        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = self == .caves ? 620 : 560
        ambient.color = self == .caves
            ? UIColor(red: 0.72, green: 0.76, blue: 1, alpha: 1) : UIColor(red: 0.86, green: 0.91, blue: 1, alpha: 1)
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        holder.addChildNode(ambientNode)

        let sun = SCNLight()
        sun.type = .directional
        sun.intensity = self == .caves ? 330 : 800
        sun.color = self == .caves
            ? UIColor(red: 0.66, green: 0.62, blue: 1, alpha: 1) : UIColor(red: 1, green: 0.95, blue: 0.84, alpha: 1)
        let sunNode = SCNNode()
        sunNode.light = sun
        sunNode.simdEulerAngles = SIMD3(-0.95, 0.6, 0)
        holder.addChildNode(sunNode)
    }
}

/// Mapa pronto para jogar: malha, colisão e caminhos.
@MainActor
final class GorillaArena {
    static let lobbyName = "GorilaLobby"

    let node: SCNNode
    let world: CollisionWorld
    let nav: NavGraph

    /// `needsPaths` é falso na sala inicial, onde ninguém corre.
    init(assetName: String, needsPaths: Bool = true) {
        node = SceneAssets.model(assetName)
        node.enumerateHierarchy { child, _ in
            child.geometry?.materials.forEach { material in
                // Texturas simples, sem reflexo: leve o bastante para desenhar duas vezes por quadro.
                material.lightingModel = material.name?.contains("Brilho") == true ? .constant : .lambert
                material.diffuse.mipFilter = .linear
                material.diffuse.maxAnisotropy = 4
            }
        }
        world = CollisionWorld(node: node)
        nav = needsPaths ? NavGraph(world: world) : NavGraph(world: CollisionWorld(triangles: []))
    }

    /// Chão embaixo da origem, ou zero.
    var originFloor: Float {
        world.floors(x: 0, z: 0).min { abs($0) < abs($1) } ?? 0
    }
}

/// Modelos trazidos pelo usuário no lugar dos originais. Ficam só neste aparelho.
enum GorillaPack {
    static let names = GorillaMap.allCases.map(\.assetName) + ["GorilaLobby", "GorilaJogador"]

    static var folder: URL { URL.applicationSupportDirectory.appending(path: "Gorila", directoryHint: .isDirectory) }

    static func url(for name: String) -> URL? {
        guard names.contains(name) else { return nil }
        let url = folder.appending(path: name + ".usdz")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static var installed: [String] { names.filter { url(for: $0) != nil } }

    /// Nome do modelo para um arquivo. O iPhone pode renomear cópias para "GorilaCanyon 2.usdz".
    static func name(for file: URL) -> String? {
        guard file.pathExtension.lowercased() == "usdz" else { return nil }
        let stem = file.deletingPathExtension().lastPathComponent
        return names.first { stem.hasPrefix($0) }
    }

    /// Copia os arquivos reconhecidos e devolve quantos entraram.
    @MainActor
    static func install(_ files: [URL]) -> Int {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var count = 0
        for file in files {
            guard let name = name(for: file) else { continue }
            let isScoped = file.startAccessingSecurityScopedResource()
            defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: file),
                  (try? data.write(to: folder.appending(path: name + ".usdz"), options: .atomic)) != nil else { continue }
            SceneAssets.forget(name)
            count += 1
        }
        return count
    }

    @MainActor
    static func remove() {
        try? FileManager.default.removeItem(at: folder)
        names.forEach { SceneAssets.forget($0) }
    }
}
