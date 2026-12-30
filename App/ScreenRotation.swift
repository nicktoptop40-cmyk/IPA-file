import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        ScreenRotation.allowed
    }
}

/// Trava a tela deitada dentro das cenas, mesmo com a rotação do iPhone bloqueada.
@MainActor
enum ScreenRotation {
    private(set) static var allowed: UIInterfaceOrientationMask = .allButUpsideDown

    static func lockLandscape() { request(allowed: .landscapeRight, now: .landscapeRight) }
    static func unlock() { request(allowed: .allButUpsideDown, now: .portrait) }

    private static func request(allowed mask: UIInterfaceOrientationMask, now: UIInterfaceOrientationMask) {
        allowed = mask
        Task {
            // Durante a animação de abertura o iOS recusa o pedido: repete até a tela girar.
            for _ in 0..<12 {
                guard allowed == mask, !apply(now) else { return }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    /// Devolve true quando todas as janelas já estão na orientação pedida.
    private static func apply(_ mask: UIInterfaceOrientationMask) -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let pending = scenes.filter { scene in
            mask == .portrait ? !scene.interfaceOrientation.isPortrait : scene.interfaceOrientation != .landscapeRight
        }
        for scene in pending {
            for window in scene.windows {
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        }
        return pending.isEmpty
    }
}
