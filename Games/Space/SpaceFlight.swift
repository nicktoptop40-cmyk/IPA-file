import simd

struct Planet: Equatable {
    var name: String
    var texture: String
    var position: SIMD3<Float>
    var radius: Float
    var fact: String
}

/// Voo livre e descoberta de planetas, sem dependência visual.
struct SpaceFlight {
    static let planets = [
        Planet(name: "Aurora", texture: "PlanetAurora", position: SIMD3(45, 8, -150), radius: 30,
               fact: "Oceanos sob nuvens de gelo"),
        Planet(name: "Violeta", texture: "PlanetViolet", position: SIMD3(-120, 30, -210), radius: 38,
               fact: "Gigante gasoso com faixas de tempestade"),
        Planet(name: "Brasa", texture: "PlanetEmber", position: SIMD3(-55, -28, -95), radius: 13,
               fact: "Crosta fina e rios de lava"),
        Planet(name: "Marfim", texture: "PlanetIvory", position: SIMD3(150, -20, 30), radius: 24,
               fact: "Nuvens claras que nunca se abrem"),
        Planet(name: "Musgo", texture: "PlanetMoss", position: SIMD3(-60, 18, 140), radius: 20,
               fact: "Florestas rasas à beira do mar")
    ]
    static let cruiseSpeed: Float = 11
    static let maximumSpeed: Float = 42
    /// Longe demais, a nave é levada de volta para perto dos planetas.
    static let border: Float = 380

    private(set) var position = SIMD3<Float>.zero
    private(set) var velocity = SIMD3<Float>.zero
    private(set) var isCruising = true
    private(set) var discovered: Set<String> = []

    var speed: Float { simd_length(velocity) }
    var isComplete: Bool { discovered.count == Self.planets.count }

    mutating func toggleCruise() {
        isCruising.toggle()
    }

    /// `throttle` vai de -1 a 1. Devolve o planeta descoberto neste passo.
    mutating func update(elapsed: Float, direction: SIMD3<Float>, throttle: Float) -> Planet? {
        var goal = isCruising ? Self.cruiseSpeed : 0
        if abs(throttle) > 0.1 {
            goal = throttle > 0 ? Self.maximumSpeed * throttle : Self.cruiseSpeed * throttle
        }
        velocity += (direction * goal - velocity) * min(elapsed * 1.8, 1)
        position += velocity * elapsed

        let distance = simd_length(position)
        if distance > Self.border { position *= Self.border / distance }

        var found: Planet?
        for planet in Self.planets {
            let offset = position - planet.position
            let range = simd_length(offset)
            let surface = planet.radius * 1.25
            if range < surface, range > 0.001 {
                position = planet.position + offset / range * surface
            }
            if range < planet.radius * 2.1, discovered.insert(planet.name).inserted {
                found = planet
            }
        }
        return found
    }

    var nearestUndiscovered: Planet? {
        Self.planets
            .filter { !discovered.contains($0.name) }
            .min { simd_distance($0.position, position) < simd_distance($1.position, position) }
    }
}
