import SceneKit
import XCTest
@testable import VRBoxOS

@MainActor
final class GorillaTests: XCTestCase {
    private typealias Triangle = CollisionWorld.Triangle

    /// Chão de 40 m com uma parede em X = 3. Fechada, tem parede também nas outras bordas: em 20 s de saltos dá para chegar nelas.
    private func room(isClosed: Bool = false) -> CollisionWorld {
        let s: Float = 20
        let corners: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3(-s, 0, -s), SIMD3(-s, 0, s)), (SIMD3(-s, 0, -s), SIMD3(s, 0, -s)), (SIMD3(-s, 0, s), SIMD3(s, 0, s))
        ]
        let up = SIMD3<Float>(0, 30, 0)
        let walls = isClosed ? corners.flatMap { [Triangle(a: $0, b: $1, c: $1 + up), Triangle(a: $0, b: $1 + up, c: $0 + up)] } : []
        return CollisionWorld(triangles: walls + [
            Triangle(a: SIMD3(-s, 0, -s), b: SIMD3(-s, 0, s), c: SIMD3(s, 0, s)),
            Triangle(a: SIMD3(-s, 0, -s), b: SIMD3(s, 0, s), c: SIMD3(s, 0, -s)),
            Triangle(a: SIMD3(3, 0, -s), b: SIMD3(3, 0, s), c: SIMD3(3, 8, s)),
            Triangle(a: SIMD3(3, 0, -s), b: SIMD3(3, 8, s), c: SIMD3(3, 8, -s))
        ])
    }

    private func context(_ name: String = #function) -> ExperienceContext {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return ExperienceContext(
            services: AppServices(), store: SettingsStore(defaults: defaults), library: LibraryStore(defaults: defaults)
        )
    }

    private func standing(in world: CollisionWorld) -> GorillaLocomotion {
        var body = GorillaLocomotion(position: SIMD3(0, 1.2, 0))
        for _ in 0..<60 { _ = body.update(elapsed: 1 / 60, input: .init(), world: world) }
        return body
    }

    func testNearestAndSweepStopAtSurfaces() throws {
        let world = room()
        let contact = try XCTUnwrap(world.nearest(to: SIMD3(0, 0.3, 0), within: 0.5))
        XCTAssertEqual(contact.distance, 0.3, accuracy: 0.001)
        XCTAssertEqual(contact.normal.y, 1, accuracy: 0.001)
        XCTAssertNil(world.nearest(to: SIMD3(0, 2, 0), within: 0.5))
        let sweep = world.sweep(from: SIMD3(0, 1, 0), to: SIMD3(6, 1, 0), radius: 0.1)
        XCTAssertNotNil(sweep.contact)
        XCTAssertEqual(sweep.position.x, 2.87, accuracy: 0.06)
        XCTAssertEqual(world.floors(x: 1, z: 1), [0])
    }

    func testIndexChannelsKeepOnlyPositions() {
        XCTAssertEqual(CollisionWorld.vertexIndices([1, 2, 3], header: 0, channels: 1, isInterleaved: false), [1, 2, 3])
        XCTAssertEqual(CollisionWorld.vertexIndices([1, 9, 2, 8, 3, 7], header: 0, channels: 2, isInterleaved: true), [1, 2, 3])
        XCTAssertEqual(CollisionWorld.vertexIndices([3, 1, 2, 3, 9, 8, 7], header: 1, channels: 2, isInterleaved: false), [3, 1, 2, 3])
    }

    func testBodyFallsAndStandsOnTheFloor() {
        let body = standing(in: room())
        XCTAssertTrue(body.isGrounded)
        XCTAssertEqual(body.position.y, GorillaLocomotion.bodyDrop + GorillaLocomotion.bodyRadius, accuracy: 0.02)
        XCTAssertEqual(simd_length(body.velocity), 0, accuracy: 0.3)
    }

    /// Mão no chão puxada para trás leva o corpo para a frente, na mesma medida.
    func testPullingTheFloorMovesForward() {
        let world = room()
        var body = standing(in: world)
        let start = body.position
        func hand(_ z: Float, _ y: Float) -> GorillaLocomotion.Input { .init(hands: [SIMD3(-0.3, y, z), nil]) }
        for _ in 0..<5 { _ = body.update(elapsed: 1 / 60, input: hand(-0.6, -0.4), world: world) }
        _ = body.update(elapsed: 1 / 60, input: hand(-0.6, -0.78), world: world)
        XCTAssertTrue(body.hands[0].isTouching)
        for step in 0...20 {
            _ = body.update(elapsed: 1 / 60, input: hand(-0.6 + Float(step) * 0.04, -0.78), world: world)
        }
        XCTAssertEqual(body.position.z, start.z - 0.8, accuracy: 0.12)
        // Ao soltar, o embalo continua.
        let events = body.update(elapsed: 1 / 60, input: hand(0.2, -0.3), world: world)
        XCTAssertTrue(events.contains(.launched))
        XCTAssertLessThan(body.velocity.z, -1.5)
    }

    func testPushingDownWithBothHandsJumps() {
        let world = room()
        var body = standing(in: world)
        func hands(_ y: Float) -> GorillaLocomotion.Input { .init(hands: [SIMD3(-0.3, y, -0.3), SIMD3(0.3, y, -0.3)]) }
        for step in 0...12 { _ = body.update(elapsed: 1 / 60, input: hands(-0.55 - Float(step) * 0.06), world: world) }
        _ = body.update(elapsed: 1 / 60, input: hands(-0.4), world: world)
        var top = body.position.y
        for _ in 0..<60 {
            _ = body.update(elapsed: 1 / 60, input: hands(-0.4), world: world)
            top = max(top, body.position.y)
        }
        XCTAssertGreaterThan(top, 1.3)
        XCTAssertLessThan(top, 5)
    }

    /// Um erro enorme do rastreamento não atravessa a parede nem arremessa o jogador.
    func testTrackingGlitchesStayInsideTheRoom() {
        let world = room(isClosed: true)
        var body = standing(in: world)
        var generator = SeededGenerator(seed: 9)
        for _ in 0..<1200 {
            func jitter() -> SIMD3<Float> {
                SIMD3(.random(in: -2...2, using: &generator), .random(in: -2...1, using: &generator), .random(in: -2...2, using: &generator))
            }
            _ = body.update(elapsed: 1 / 60, input: .init(hands: [jitter(), jitter()]), world: world)
            XCTAssertLessThan(body.position.x, 3)
            XCTAssertGreaterThan(body.position.y, 0.15)
            XCTAssertLessThanOrEqual(simd_length(body.velocity), GorillaLocomotion.maximumSpeed * 2.01)
        }
    }

    func testButtonsWalkAndJump() {
        let world = room()
        var body = standing(in: world)
        for _ in 0..<60 {
            _ = body.update(elapsed: 1 / 60, input: .init(drive: SIMD3(0, 0, -GorillaLocomotion.walkSpeed)), world: world)
        }
        XCTAssertLessThan(body.position.z, -3)
        XCTAssertEqual(body.update(elapsed: 1 / 60, input: .init(isJumping: true), world: world), [.jumped])
    }

    func testMatchInfectsScoresAndEnds() {
        var match = TagMatch(playerCount: 3, seed: 4)
        let hunter = match.players.firstIndex(where: \.isInfected)!
        let others = [0, 1, 2].filter { $0 != hunter }
        XCTAssertEqual(match.update(elapsed: 5, touches: [(hunter, others[0])]), [.started])
        XCTAssertEqual(match.freeCount, 2)
        XCTAssertEqual(match.update(elapsed: 0.1, touches: [(hunter, others[0])]), [.tagged(by: hunter, victim: others[0])])
        // Quem acabou de ser pego espera antes de pegar.
        XCTAssertEqual(match.update(elapsed: 0.1, touches: [(others[0], others[1])]), [])
        _ = match.update(elapsed: 2, touches: [])
        XCTAssertEqual(
            match.update(elapsed: 0.1, touches: [(others[0], others[1])]),
            [.tagged(by: others[0], victim: others[1]), .roundEnded(survivors: 0)]
        )
        XCTAssertGreaterThan(match.players[others[1]].points, 0)
        XCTAssertEqual(match.update(elapsed: 7, touches: []), [.nextRound])
        XCTAssertEqual(match.round, 2)
        XCTAssertFalse(match.players[hunter].isInfected)
        var last: [TagMatch.Event] = []
        for _ in 0..<400 where match.phase != .finished { last = match.update(elapsed: 1, touches: []) }
        XCTAssertEqual(last, [.finished])
    }

    func testArmReachesTargetsNearAndFar() {
        for target in [SIMD3<Float>(0.2, -0.3, -0.3), SIMD3(0.4, 0.5, -0.4), SIMD3(0, -2, 0), SIMD3(0.27, 0.13, 0.001)] {
            let shoulder = SIMD3<Float>(0.27, 0.13, 0)
            let (elbow, stretch) = ArmSolver.solve(
                shoulder: shoulder, target: target, upper: 0.33, lower: 0.33, pole: SIMD3(0.7, 0.1, 0.8)
            )
            XCTAssertFalse(elbow.x.isNaN || elbow.y.isNaN || elbow.z.isNaN)
            XCTAssertEqual(simd_distance(shoulder, elbow), 0.33 * stretch, accuracy: 0.01)
            if simd_distance(shoulder, target) > 0.05 {
                XCTAssertEqual(simd_distance(elbow, target), 0.33 * stretch, accuracy: 0.02)
            }
        }
    }

    func testAvatarHasArmsFurAndLava() {
        let avatar = GorillaAvatar(color: .red)
        XCTAssertEqual(avatar.armCount, 2)
        // Tronco, cabeça e dois ossos em cada braço.
        XCTAssertEqual(avatar.furCount, 6)
        avatar.setInfected(true)
        XCTAssertTrue(avatar.isInfected)
    }

    /// Cada mapa do app tem chão, área ligada e lugar para todos.
    func testMapsArePlayable() {
        for map in GorillaMap.allCases {
            let arena = GorillaArena(assetName: map.assetName)
            XCTAssertGreaterThan(arena.world.triangles.count, 5000, map.title)
            arena.node.enumerateHierarchy { node, _ in
                for element in node.geometry?.elements ?? [] {
                    print("DIAGNOSTICO", map.title, node.name ?? "-", element.primitiveType.rawValue, element.primitiveCount,
                          element.data.count / max(element.bytesPerIndex, 1), element.bytesPerIndex, element.indicesChannelCount,
                          element.hasInterleavedIndicesChannels, node.geometry?.sources(for: .vertex).map(\.vectorCount) ?? [])
                }
            }
            print("DIAGNOSTICO", map.title, arena.world.triangles.count, arena.nav.nodes.count, arena.nav.pieces.prefix(4))
            XCTAssertGreaterThan(arena.nav.nodes.count, 250, map.title)
            let field = arena.nav.distances(from: [0])
            XCTAssertFalse(field.contains(NavGraph.unreachable), map.title)
            let spawns = arena.nav.spawns(count: GorillaExperience.playerCount)
            XCTAssertEqual(Set(spawns).count, GorillaExperience.playerCount, map.title)
            XCTAssertNotNil(SceneAssets.image(map.previewName, "jpg"))
            // Ninguém nasce dentro de uma pedra nem cai do mapa.
            for spawn in spawns {
                var body = GorillaLocomotion(position: arena.nav.nodes[spawn] + SIMD3(0, 0.25, 0))
                let height = body.position.y
                for _ in 0..<60 { _ = body.update(elapsed: 1 / 60, input: .init(), world: arena.world) }
                XCTAssertEqual(body.position.y, height, accuracy: 1, "\(map.title) \(spawn)")
            }
        }
    }

    /// Sem ninguém no comando, os caçadores alcançam os outros.
    func testHuntersCatchRunners() {
        let nav = GorillaArena(assetName: GorillaMap.caves.assetName).nav
        var generator = SeededGenerator(seed: 3)
        let spawns = nav.spawns(count: 2)
        var hunter = GorillaBot(node: spawns[0], nav: nav, pace: 1)
        let prey = nav.distances(from: [spawns[1]])
        var closest = Float.infinity
        for _ in 0..<1800 {
            hunter.update(elapsed: 1 / 60, isHunter: true, threat: prey, prey: prey, nav: nav, generator: &generator)
            closest = min(closest, simd_distance(hunter.position + SIMD3(0, NavGraph.lift, 0), nav.nodes[spawns[1]]))
        }
        XCTAssertLessThan(closest, 0.2)
    }

    func testChoosingAMapStartsTheRound() throws {
        let session = ExperienceSession(kind: .gorilla, isStereo: true, context: context())
        let game = try XCTUnwrap(session.experience as? GorillaExperience)
        XCTAssertNil(game.match)
        XCTAssertEqual(game.gazeTargets.count, 3)
        XCTAssertTrue(game.showsControllers)
        game.start(.caves)
        for _ in 0..<400 { session.step(elapsed: 1 / 60, interface: .landscapeRight) }
        XCTAssertEqual(game.match?.phase, .playing)
        XCTAssertFalse(game.showsControllers)
        let chest = game.locomotion.position
        XCTAssertFalse(chest.x.isNaN || chest.y.isNaN || chest.z.isNaN)
        session.close()
    }

    func testPackRecognizesFileNames() {
        func name(_ file: String) -> String? { GorillaPack.name(for: URL(fileURLWithPath: "/x/" + file)) }
        XCTAssertEqual(name("GorilaCanyon.usdz"), "GorilaCanyon")
        XCTAssertEqual(name("GorilaCavernas 2.USDZ"), "GorilaCavernas")
        XCTAssertNil(name("Outro.usdz"))
        XCTAssertNil(name("GorilaCanyon.zip"))
    }
}
