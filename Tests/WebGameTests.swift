import WebKit
import XCTest
@testable import VRBoxOS

@MainActor
final class WebGameTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func makeContext(_ name: String = #function) -> ExperienceContext {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return ExperienceContext(
            services: AppServices(), store: SettingsStore(defaults: defaults), library: LibraryStore(defaults: defaults)
        )
    }

    private func reply(_ path: String, range: String? = nil) -> WebGameFiles.Reply {
        var request = URLRequest(url: URL(string: "vrbox://jogo" + path)!)
        if let range { request.setValue(range, forHTTPHeaderField: "Range") }
        return WebGameFiles.reply(to: request, in: folder)
    }

    func testFilesAreServedOnlyFromTheGameFolder() throws {
        try Data("<html>".utf8).write(to: folder.appendingPathComponent("index.html"))
        try Data("0123456789".utf8).write(to: folder.appendingPathComponent("mapa.bin"))
        XCTAssertEqual(reply("/").response.statusCode, 200)
        XCTAssertEqual(reply("/index.html").response.value(forHTTPHeaderField: "Content-Type"), "text/html; charset=utf-8")
        XCTAssertEqual(reply("/nada.png").response.statusCode, 404)
        XCTAssertEqual(reply("/../../../../etc/hosts").response.statusCode, 404)
        XCTAssertEqual(reply("/%2e%2e/%2e%2e/etc/hosts").response.statusCode, 404)
        let rest = reply("/mapa.bin?v=1", range: "bytes=4-")
        XCTAssertEqual(rest.response.statusCode, 206)
        XCTAssertEqual(rest.response.value(forHTTPHeaderField: "Content-Range"), "bytes 4-9/10")
        XCTAssertEqual(String(decoding: rest.data, as: UTF8.self), "456789")
    }

    func testFeedStretchesArmsAndKeepsPadHands() {
        var frame = FrameContext(elapsed: 1 / 60)
        frame.hands.right = TrackedHand(pose: HandPose(position: SIMD3(0.2, -0.6, -0.4)))
        frame.input.right.grip = 1
        let size = CGSize(width: 852, height: 393)
        let feed = WebGameFeed(frame: frame, lens: LensSettings(), size: size, hasPad: false)
        XCTAssertNil(feed.hands[0], "mão que a câmera não vê não aparece")
        XCTAssertEqual(feed.hands[1]?.position[1] ?? 1, 0.08, accuracy: 0.01, "a mão alcança o chão")
        XCTAssertEqual(feed.hands[1]?.buttons[1], 1)
        XCTAssertEqual(feed.lens[0].center[0] + feed.lens[1].center[0], 1, accuracy: 0.001)
        XCTAssertNotNil(WebGameFeed(frame: frame, lens: LensSettings(), size: size, hasPad: true).hands[0])
    }

    /// Uma página com a API WebXR, como a de qualquer jogo, no WebKit de verdade.
    func testPageEntersVRAndReceivesHands() async throws {
        let page = """
        <!doctype html><body><button id="playBtn">JOGAR</button><script>
        window.result = {};
        document.getElementById('playBtn').onclick = async () => {
          const canvas = document.body.appendChild(document.createElement('canvas'));
          const gl = canvas.getContext('webgl2', { xrCompatible: true });
          const session = await navigator.xr.requestSession('immersive-vr', { optionalFeatures: ['local-floor'] });
          const layer = new XRWebGLLayer(session, gl);
          canvas.width = layer.framebufferWidth; canvas.height = layer.framebufferHeight;
          session.updateRenderState({ baseLayer: layer });
          const space = await session.requestReferenceSpace('local-floor');
          const draw = (time, frame) => {
            session.requestAnimationFrame(draw);
            const pose = frame.getViewerPose(space);
            gl.bindFramebuffer(gl.FRAMEBUFFER, layer.framebuffer);
            if (!window.result.frames) gl.enable(gl.SCISSOR_TEST);
            for (const view of pose.views) {
              const area = layer.getViewport(view);
              gl.viewport(area.x, area.y, area.width, area.height);
              gl.scissor(area.x, area.y, area.width, area.height);
              view.eye === 'left' ? gl.clearColor(1, 0, 0, 1) : gl.clearColor(0, 0, 1, 1);
              gl.clear(gl.COLOR_BUFFER_BIT);
            }
            // O quadro anterior já passou pela lente quando este começa.
            if (window.result.frames > 3) return;
            const source = session.inputSources.find(item => item.handedness === 'right');
            window.result = {
              frames: (window.result.frames || 0) + 1, error: gl.getError(),
              eyes: pose.views[1].transform.position.x - pose.views[0].transform.position.x,
              hand: source ? frame.getPose(source.gripSpace, space).transform.position.x : null,
              trigger: source ? source.gamepad.buttons[0].pressed : null,
              scissor: gl.isEnabled(gl.SCISSOR_TEST),
            };
          };
          session.requestAnimationFrame(draw);
          const present = layer.present.bind(layer);
          layer.present = () => {
            present();
            const color = x => { const p = new Uint8Array(4); gl.bindFramebuffer(gl.FRAMEBUFFER, null);
              gl.readPixels(Math.round(canvas.width * x), canvas.height >> 1, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, p); return [...p]; };
            window.result.left = color(0.25); window.result.right = color(0.75);
          };
        };
        </script></body>
        """
        try Data(page.utf8).write(to: folder.appendingPathComponent("index.html"))
        let game = WebGameExperience(context: makeContext(), title: "Teste", folder: folder)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        // Sem uma janela visível o WebKit não desenha.
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.windowLevel = .alert
        window.isHidden = false
        let webView = try XCTUnwrap(game.webView)
        webView.frame = window.bounds
        window.rootViewController?.view.addSubview(webView)

        var frame = FrameContext(elapsed: 1 / 60)
        frame.hands.right = TrackedHand(pose: HandPose(position: SIMD3(0.2, -0.3, -0.4)))
        frame.input.right.trigger = 1
        XCTAssertFalse(game.coversScene)
        for _ in 0..<900 where !game.isPresenting {
            game.update(frame)
            try await Task.sleep(for: .milliseconds(33))
        }
        XCTAssertTrue(game.isPresenting, "a página entrou em VR sozinha")
        XCTAssertTrue(game.coversScene)
        for _ in 0..<30 {
            game.update(frame)
            try await Task.sleep(for: .milliseconds(33))
        }
        let text = try await webView.evaluateJavaScript("JSON.stringify(window.result)") as? String
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(XCTUnwrap(text).utf8)) as? [String: Any], text ?? "")
        XCTAssertEqual(result["error"] as? Int, 0)
        XCTAssertEqual(result["eyes"] as? Double ?? 0, LensSettings().separation / 1000, accuracy: 0.001)
        XCTAssertEqual(result["hand"] as? Double ?? 0, 0.34, accuracy: 0.01)
        XCTAssertEqual(result["trigger"] as? Bool, true)
        XCTAssertEqual(result["scissor"] as? Bool, true, "a lente devolve o estado que o jogo deixou")
        XCTAssertEqual(result["left"] as? [Int], [255, 0, 0, 255])
        XCTAssertEqual(result["right"] as? [Int], [0, 0, 255, 255])

        frame.hands.left = TrackedHand(pose: HandPose(), menuProgress: 0.9)
        frame.hands.right?.menuProgress = 0.9
        game.update(frame)
        XCTAssertEqual(game.nextKind, .home)
        game.stop()
        window.isHidden = true
    }

    func testRobloxButtonOpensFullScreen() throws {
        let roblox = try XCTUnwrap(AppShortcut.catalog.first { $0.id == "roblox" })
        let router = AppRouter()
        router.openInVR(roblox, hasPC: true)
        XCTAssertEqual(router.launched, ExperienceLaunch(kind: .pc, isStereo: true))
        router.launched = nil
        router.openInVR(roblox, hasPC: false)
        XCTAssertNil(router.launched)
        XCTAssertEqual(router.section, .roblox)
        router.openInVR(AppShortcut.catalog[0], hasPC: true)
        XCTAssertEqual(router.launched?.kind, .apps)
    }
}
