import simd
import WebKit
import XCTest
@testable import VRBoxOS

@MainActor
final class WindowTests: XCTestCase {
    private let page = AppShortcut(id: "a", name: "Exemplo", address: "about:blank", web: "about:blank", symbolName: "book.fill", category: .tools)

    private func pointer(at window: SpatialWindow, _ point: CGPoint, down: Bool, source: Pointer.Source = .hand(.right)) -> Pointer {
        let goal = window.placement.position(of: point, size: window.size)
        return Pointer(source: source, origin: .zero, direction: simd_normalize(goal), isDown: down)
    }

    private func step(_ system: WindowSystem, _ pointers: [Pointer], elapsed: Float = 0.016) {
        system.update(pointers: pointers, scroll: 0, elapsed: elapsed, dwell: 1)
    }

    func testRayHitsThePointItAimsAt() throws {
        let placement = WindowPlacement(yaw: 0.6, pitch: -0.3, distance: 1.5, width: 1.2)
        let size = CGSize(width: 600, height: 400)
        let point = CGPoint(x: 80, y: 330)
        let goal = placement.position(of: point, size: size)
        let origin = SIMD3<Float>(0.2, -0.3, -0.1)
        let hit = try XCTUnwrap(placement.hit(origin: origin, direction: simd_normalize(goal - origin), size: size))
        XCTAssertEqual(hit.point.x, point.x, accuracy: 0.05)
        XCTAssertEqual(hit.point.y, point.y, accuracy: 0.05)
    }

    /// Projeta um ponto e refaz a conta do shader: precisa voltar à mesma direção.
    func testProjectionMatchesLensShader() throws {
        for eye in Eye.allCases {
            let settings = LensSettings(separation: 62, fieldOfView: 90, scale: 0.9, k1: 0.24, k2: 0.12)
            let lens = LensGeometry.uniforms(for: eye, settings: settings, screenWidth: 844, aspect: 422.0 / 390)
            let view = EyeView(
                viewport: CGRect(x: 0, y: 0, width: 422, height: 390),
                worldToCamera: matrix_identity_float4x4, fieldOfView: 90, lens: lens
            )
            let screen = try XCTUnwrap(view.project(SIMD3(0.5, 0.3, -1)))
            let uv = SIMD2(Float(screen.x / 422), Float(screen.y / 390))
            let stretch = SIMD2(lens.aspect, 1)
            let offset = (uv - lens.center) * stretch
            let r2 = simd_dot(offset, offset) * 4
            let source = 0.5 + offset * (1 + lens.k1 * r2 + lens.k2 * r2 * r2) / lens.scale / stretch
            // A 90 graus, a tangente do meio ângulo vale 1.
            XCTAssertEqual((source.x * 2 - 1) * lens.aspect, 0.5, accuracy: 0.002)
            XCTAssertEqual(1 - source.y * 2, 0.3, accuracy: 0.002)
        }
        XCTAssertNil(EyeView(viewport: CGRect(x: 0, y: 0, width: 10, height: 10), worldToCamera: matrix_identity_float4x4, fieldOfView: 90).project(SIMD3(0, 0, 1)))
    }

    func testHomographyReachesCornersAndOtherEye() throws {
        let size = CGSize(width: 660, height: 472)
        let left = [CGPoint(x: 60, y: 70), CGPoint(x: 330, y: 90), CGPoint(x: 340, y: 280), CGPoint(x: 50, y: 300)]
        let right = left.map { CGPoint(x: $0.x + 400, y: $0.y + 3) }
        let first = try XCTUnwrap(Homography(size: size, corners: left))
        let second = try XCTUnwrap(Homography(size: size, corners: right))
        let sources = [CGPoint.zero, CGPoint(x: 660, y: 0), CGPoint(x: 660, y: 472), CGPoint(x: 0, y: 472)]
        let jump = first.transition(to: second)
        for (index, source) in sources.enumerated() {
            let place = first.apply(source)
            XCTAssertEqual(place.x, left[index].x, accuracy: 0.001)
            XCTAssertEqual(place.y, left[index].y, accuracy: 0.001)
            XCTAssertEqual(jump.apply(place).x, right[index].x, accuracy: 0.001)
        }
        let t = first.transform
        let w = 660 * t.m14 + 472 * t.m24 + 1
        XCTAssertEqual((660 * t.m11 + 472 * t.m21 + t.m41) / w, 340, accuracy: 0.001)
    }

    func testPinchOnButtonOpensAppWindow() throws {
        let system = WindowSystem(shortcuts: [page], initialURL: nil)
        let launcher = try XCTUnwrap(system.windows.first { $0.kind == .launcher })
        launcher.view.layoutIfNeeded()
        let button = try XCTUnwrap(launcher.content.subviews.first as? UIButton)
        let target = CGPoint(x: launcher.content.frame.minX + button.frame.midX, y: launcher.content.frame.minY + button.frame.midY)
        step(system, [pointer(at: launcher, target, down: false)])
        step(system, [pointer(at: launcher, target, down: true)])
        XCTAssertTrue(system.webWindows.isEmpty)
        step(system, [pointer(at: launcher, target, down: false)])
        XCTAssertEqual(system.webWindows.count, 1)
        XCTAssertNil(system.windows.first { $0.kind == .launcher })
    }

    func testPinchDragMovesWindow() throws {
        let system = WindowSystem(shortcuts: [page], initialURL: URL(string: "about:blank"))
        let window = try XCTUnwrap(system.webWindows.first)
        let handle = CGPoint(x: window.size.width / 2, y: window.size.height - 10)
        let start = window.placement
        let grab = pointer(at: window, handle, down: true)
        step(system, [grab])
        let turn = simd_quatf(angle: 0.5, axis: SIMD3(0, 1, 0))
        var moved = grab
        moved.direction = turn.act(grab.direction)
        step(system, [moved])
        XCTAssertEqual(window.placement.yaw, start.yaw + 0.5, accuracy: 0.02)
        moved.isDown = false
        step(system, [moved])
        moved.direction = grab.direction
        step(system, [moved])
        XCTAssertEqual(window.placement.yaw, start.yaw + 0.5, accuracy: 0.02, "solta, a janela fica onde está")
    }

    func testTwoPinchesResizeWindow() throws {
        let system = WindowSystem(shortcuts: [page], initialURL: URL(string: "about:blank"))
        let window = try XCTUnwrap(system.webWindows.first)
        let width = window.placement.width
        func hands(_ spread: Float) -> [Pointer] {
            [(Hand.left, CGFloat(40)), (Hand.right, window.size.width - 40)].map { hand, x in
                let origin = SIMD3<Float>(hand.side * spread, -0.2, -0.3)
                let goal = window.placement.position(of: CGPoint(x: x, y: window.size.height - 6), size: window.size)
                return Pointer(source: .hand(hand), origin: origin, direction: simd_normalize(goal - origin), isDown: true)
            }
        }
        step(system, hands(0.1))
        step(system, hands(0.1))
        step(system, hands(0.15))
        XCTAssertEqual(window.placement.width, width * 1.5, accuracy: 0.05)
    }

    func testFistDragsFromAnywhereAndChangesDistance() throws {
        let system = WindowSystem(shortcuts: [page], initialURL: URL(string: "about:blank"))
        let window = try XCTUnwrap(system.webWindows.first)
        let start = window.placement
        let goal = window.placement.position(of: CGPoint(x: window.size.width / 2, y: window.size.height / 2), size: window.size)
        let ray = simd_normalize(goal)
        func fist(_ reach: Float, closed: Bool) -> Pointer {
            Pointer(source: .hand(.right), origin: ray * reach, direction: ray, isDown: false, isGrabbing: closed)
        }
        step(system, [fist(0.4, closed: false)])
        step(system, [fist(0.4, closed: true)])
        step(system, [fist(0.3, closed: true)])
        XCTAssertLessThan(window.placement.distance, start.distance - 0.3, "puxar aproxima")
        step(system, [fist(0.55, closed: true)])
        XCTAssertGreaterThan(window.placement.distance, start.distance + 0.3, "empurrar afasta")
        XCTAssertEqual(window.placement.yaw, start.yaw, accuracy: 0.02)
        step(system, [fist(0.55, closed: false)])
        XCTAssertEqual(system.webWindows.count, 1, "o punho não clica")
    }

    func testFistNeverPressesSystemBar() throws {
        let system = WindowSystem(shortcuts: [page], initialURL: nil)
        var exits = 0
        system.onExit = { exits += 1 }
        let dock = try XCTUnwrap(system.windows.first { $0.kind == .dock })
        dock.view.layoutIfNeeded()
        let buttons = CGPoint(x: dock.size.width - 40, y: dock.size.height / 2)
        XCTAssertNotNil(dock.button(at: buttons))
        var fist = pointer(at: dock, buttons, down: false)
        fist.isGrabbing = true
        step(system, [fist])
        fist.isGrabbing = false
        step(system, [fist])
        XCTAssertEqual(exits, 0)
        step(system, [pointer(at: dock, buttons, down: true)])
        step(system, [pointer(at: dock, buttons, down: false)])
        XCTAssertEqual(exits, 1)
    }

    func testLastTouchedWindowComesToFront() throws {
        let system = WindowSystem(shortcuts: [page], initialURL: nil)
        let first = system.open(URL(string: "about:blank")!)
        let second = system.open(URL(string: "about:blank")!)
        second.placement = first.placement
        let center = CGPoint(x: first.size.width / 2, y: first.size.height / 2)
        XCTAssertTrue(system.hit(pointer(at: first, center, down: false))?.window === second)
        second.placement.distance += 1
        step(system, [pointer(at: first, center, down: true)])
        step(system, [pointer(at: first, center, down: false)])
        second.placement = first.placement
        XCTAssertTrue(system.hit(pointer(at: first, center, down: false))?.window === first)
    }

    func testPinnedWindowStaysAndLooseWindowFollows() throws {
        let system = WindowSystem(shortcuts: [page], initialURL: URL(string: "about:blank"))
        let window = try XCTUnwrap(system.webWindows.first)
        let head = HeadPose(orientation: simd_quatf(angle: 1.2, axis: SIMD3(0, 1, 0)), position: SIMD3(1, 0, 0))
        func wait() { for _ in 0..<200 { system.update(pointers: [], scroll: 0, elapsed: 0.016, dwell: 1, head: head) } }
        step(system, [])
        wait()
        XCTAssertEqual(window.placement.yaw, 0, accuracy: 0.001, "fixa no espaço")
        system.update(pointers: [], scroll: 0, elapsed: 0.016, dwell: 1)
        system.togglePin(window)
        wait()
        XCTAssertEqual(window.placement.yaw, 1.2, accuracy: 0.05)
        XCTAssertEqual(window.placement.origin.x, 1, accuracy: 0.02)
    }

    func testLauncherPagesTurnAndStopAtTheEnds() throws {
        let system = WindowSystem(shortcuts: Array(repeating: page, count: 10), initialURL: nil)
        let panel = try XCTUnwrap(system.windows.first { $0.kind == .launcher }?.content as? LauncherPanel)
        XCTAssertEqual(panel.pageCount, 3, "duas de apps e uma de experiências")
        XCTAssertFalse(system.turnLauncherPage(by: -1))
        XCTAssertTrue(system.turnLauncherPage(by: 1))
        XCTAssertTrue(system.turnLauncherPage(by: 1))
        XCTAssertEqual(panel.page, 2)
        XCTAssertFalse(system.turnLauncherPage(by: 1))
    }

    func testSettingsWindowChangesPreferences() throws {
        let name = "ajustes.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        let system = WindowSystem(shortcuts: [page], initialURL: nil)
        system.toggleSettings()
        XCTAssertNil(system.windows.first { $0.kind == .settings }, "sem preferências não há o que mostrar")
        system.store = store
        system.toggleSettings()
        let window = try XCTUnwrap(system.windows.first { $0.kind == .settings })
        XCTAssertNil(system.windows.first { $0.kind == .launcher })
        let panel = try XCTUnwrap(window.content as? SettingsPanel)
        window.view.layoutIfNeeded()
        // A primeira linha de Geral é a dos sons, com a chave encostada à direita.
        let target = CGPoint(x: SettingsPanel.size.width - 58, y: 49)
        XCTAssertTrue(window.button(at: target) is SwitchButton)
        step(system, [pointer(at: window, target, down: true)])
        step(system, [pointer(at: window, target, down: false)])
        XCTAssertFalse(store.settings.soundEnabled)
        for item in SettingsPanel.Page.allCases {
            panel.open(item)
            XCTAssertEqual(panel.page, item)
        }
        system.toggleSettings()
        XCTAssertNil(system.windows.first { $0.kind == .settings })
    }

    func testPadButtonsWorkAtTheHandPointer() {
        let hand = Pointer(source: .hand(.right), origin: .zero, direction: SIMD3(0, 0, -1), isDown: false)
        let left = ControllerInput(left: HandInput(trigger: 1), right: HandInput())
        XCTAssertTrue(hand.pressed(by: left, isOnlyHand: true).isDown)
        XCTAssertFalse(hand.pressed(by: left, isOnlyHand: false).isDown)
        XCTAssertTrue(hand.pressed(by: ControllerInput(left: HandInput(), right: HandInput(grip: 1)), isOnlyHand: false).isGrabbing)
    }

    func testWindowLimitClosesOldest() {
        let system = WindowSystem(shortcuts: [page], initialURL: nil)
        let first = system.open(URL(string: "about:blank")!)
        for _ in 0..<3 { system.open(URL(string: "about:blank")!) }
        XCTAssertEqual(system.webWindows.count, WindowSystem.maximumWebWindows)
        XCTAssertFalse(system.windows.contains { $0 === first })
    }

    func testAddressBarResolvesSitesAndSearches() {
        XCTAssertEqual(WebAddress.resolve("youtube.com")?.absoluteString, "https://youtube.com")
        XCTAssertEqual(WebAddress.resolve("https://a.com/b")?.absoluteString, "https://a.com/b")
        XCTAssertEqual(WebAddress.resolve("gatos & cães")?.host(), "www.google.com")
        XCTAssertEqual(WebAddress.resolve("a&b")?.query(), "q=a%26b")
        XCTAssertNil(WebAddress.resolve("  "))
    }

    /// Clique, foco, digitação e envio em uma página real do WebKit.
    func testWebPageReceivesClickAndTyping() async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let web = WebWindow(url: URL(string: "about:blank")!)
        web.frame = window.bounds
        window.addSubview(web)
        window.isHidden = false
        web.layoutIfNeeded()
        web.webView.loadHTMLString("""
        <meta name=viewport content="width=device-width"><body style="margin:0">
        <button style="position:absolute;left:0;top:0;width:200px;height:100px" onclick="window.hits=(window.hits||0)+1">ok</button>
        <form onsubmit="window.sent=document.getElementById('q').value;return false">
        <input id=q style="position:absolute;left:0;top:150px;width:200px;height:60px"></form></body>
        """, baseURL: nil)
        func value(_ script: String) async -> String {
            let result = try? await web.webView.evaluateJavaScript("String(\(script))")
            return result as? String ?? ""
        }
        func wait(_ script: String, _ goal: String) async {
            for _ in 0..<100 {
                if await value(script) == goal { return }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        await wait("!!document.getElementById('q')", "true")
        web.click(at: CGPoint(x: 50, y: 50))
        await wait("window.hits", "1")
        let hits = await value("window.hits")
        XCTAssertEqual(hits, "1")

        let focused = expectation(description: "campo de texto")
        web.onTextField = { focused.fulfill() }
        web.click(at: CGPoint(x: 50, y: 180))
        await fulfillment(of: [focused], timeout: 10)
        web.type(.text("aé\"b"))
        web.type(.delete)
        await wait("document.getElementById('q').value", "aé\"")
        web.type(.enter)
        await wait("window.sent", "aé\"")
        let sent = await value("window.sent")
        XCTAssertEqual(sent, "aé\"")
    }

    func testRobloxLinks() {
        XCTAssertEqual(RobloxPlace.placeID(from: "https://www.roblox.com/games/4924922222/Brookhaven"), 4_924_922_222)
        XCTAssertEqual(RobloxPlace.placeID(from: "https://www.roblox.com/pt/games/920587237"), 920_587_237)
        XCTAssertEqual(RobloxPlace.placeID(from: "https://www.roblox.com/games/start?placeId=142823291"), 142_823_291)
        XCTAssertEqual(RobloxPlace.placeID(from: " 606849621 "), 606_849_621)
        XCTAssertNil(RobloxPlace.placeID(from: "https://falso-roblox.com/games/1"))
        XCTAssertNil(RobloxPlace.placeID(from: "https://www.roblox.com/users/1/profile"))
        XCTAssertEqual(RobloxPlace.popular[0].launchURL?.absoluteString, "roblox://placeId=4924922222")
    }

    func testRobloxListPersists() {
        let defaults = UserDefaults(suiteName: #function)!
        defaults.removePersistentDomain(forName: #function)
        let store = LibraryStore(defaults: defaults)
        XCTAssertEqual(store.robloxPlaces, RobloxPlace.popular)
        store.addRobloxPlace(RobloxPlace(id: 5, name: "Teste"))
        store.removeRobloxPlace(RobloxPlace.popular[0])
        XCTAssertEqual(LibraryStore(defaults: defaults).robloxPlaces.map(\.id), [5] + RobloxPlace.popular.dropFirst().map(\.id))
    }

    func testHeadsetPresetsStayInsideSliders() {
        for lens in HeadsetModel.allCases.compactMap(\.lens) {
            XCTAssertTrue((50...76).contains(lens.separation))
            XCTAssertTrue((60...110).contains(lens.fieldOfView))
            XCTAssertTrue((0...0.6).contains(lens.k1))
            XCTAssertTrue((0...0.4).contains(lens.k2))
        }
    }
}
