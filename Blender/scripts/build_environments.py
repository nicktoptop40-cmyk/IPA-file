"""Cenários 360° da Central: oásis ao entardecer, chalé na neve com aurora e estação orbital.

Uso: blender --background --python build_environments.py -- <oasis|chale|estacao> [--previa pasta] [--largura 4096] [--amostras 96]

O usuário fica em (0, 0, 1,6) olhando para +Y. Cada cenário gera dois arquivos:
- <Nome>.jpg, panorama 2:1 com toda a luz calculada pelo Cycles;
- <Nome>Perto.bin, a malha do que está perto. O app projeta o panorama nela, e cada olho vê a profundidade certa.
"""
import math
import random
import sys
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import nature_lib as w
import neon_lib as n

TAU = 2 * math.pi
EYE = Vector((0, 0, 1.6))


def around(degrees, radius, z=0.0):
    """Ponto em volta do usuário. 0 grau é a frente, positivo é a direita."""
    a = math.radians(degrees)
    return Vector((math.sin(a) * radius, math.cos(a) * radius, z))


def sun(direction, color, energy, size):
    data = bpy.data.lights.new("Sun", "SUN")
    data.color, data.energy, data.angle = color, energy, size
    obj = bpy.data.objects.new("Sun", data)
    bpy.context.scene.collection.objects.link(obj)
    obj.rotation_euler = (-Vector(direction)).to_track_quat("-Z", "Y").to_euler()


def point(location, color, energy, radius=.08):
    data = bpy.data.lights.new("Point", "POINT")
    data.color, data.energy, data.shadow_soft_size = color, energy, radius
    obj = bpy.data.objects.new("Point", data)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = location


def image_world(pixels, strength=1.0):
    """Céu pintado em numpy: altura x largura x 3, linear, primeira linha embaixo."""
    height, width, _ = pixels.shape
    image = bpy.data.images.new("Sky", width, height, float_buffer=True)
    image.pixels.foreach_set(np.concatenate([pixels, np.ones((height, width, 1))], 2).astype(np.float32).ravel())
    image.pack()
    world = bpy.data.worlds.new("World")
    world.use_nodes = True
    tree = world.node_tree
    back = next(x for x in tree.nodes if x.type == "BACKGROUND")
    texture = tree.nodes.new("ShaderNodeTexEnvironment")
    texture.image = image
    tree.links.new(texture.outputs[0], back.inputs[0])
    back.inputs[1].default_value = strength
    bpy.context.scene.world = world


def smooth_noise(columns, cells, rng):
    """Ruído 1D periódico, para a emenda do panorama não aparecer."""
    values = rng.random(cells)
    x = np.arange(columns) / columns * cells
    i = x.astype(int)
    t = x - i
    t = t * t * (3 - 2 * t)
    return values[i % cells] * (1 - t) + values[(i + 1) % cells] * t


def sky_grid(width=3072):
    height = width // 2
    azimuth = (np.arange(width) + .5) / width * TAU - math.pi
    elevation = ((np.arange(height) + .5) / height - .5) * math.pi
    return np.meshgrid(azimuth, elevation)


def add_stars(sky, rng, count, lowest=0.0, power=1.0):
    height, width, _ = sky.shape
    z = rng.uniform(math.sin(lowest), 1, count)
    rows = ((np.arcsin(z) / math.pi + .5) * height).astype(int).clip(0, height - 1)
    columns = rng.integers(0, width, count)
    shine = rng.pareto(2.2, count).clip(0, 14) * .35 + .15
    tint = np.stack([rng.uniform(.75, 1, count), rng.uniform(.82, 1, count), np.ones(count)], 1)
    for dy, dx, k in ((0, 0, 1), (0, 1, .35), (1, 0, .35), (0, -1, .35), (-1, 0, .35)):
        np.add.at(sky, ((rows + dy).clip(0, height - 1), (columns + dx) % width), tint * shine[:, None] * k * power)


# MARK: Oásis

def adobe_arch(name, width, height, border, thick, mat, center, turn, top=1.0, near=True):
    """Arco de barro: abertura em ferradura, borda grossa e cantos arredondados à mão."""
    half = width / 2
    spring = max(height - half, .2)
    steps = 40
    inner, outer = [], []
    for i in range(7):
        z = spring * i / 7
        inner.append((-half, z))
        outer.append((-half - border * (1.25 - .25 * i / 7), z))
    for i in range(steps + 1):
        t = math.pi * (1 - i / steps)
        inner.append((half * math.cos(t), spring + half * math.sin(t)))
        outer.append(((half + border) * math.cos(t), spring + (half + border * top) * math.sin(t)))
    for i in range(6, -1, -1):
        z = spring * i / 7
        inner.append((half, z))
        outer.append((half + border * (1.25 - .25 * i / 7), z))
    cross = 14
    verts, faces = [], []
    for (ix, iz), (ox, oz) in zip(inner, outer):
        for k in range(cross):
            t = TAU * k / cross
            c, s = math.cos(t), math.sin(t)
            u = .5 + .5 * math.copysign(abs(c) ** .55, c)
            y = thick / 2 * math.copysign(abs(s) ** .55, s)
            x, z = ix + (ox - ix) * u, iz + (oz - iz) * u
            dent = w.fbm(x + center[0], z + center[1], .9, 4) * .05
            verts.append((x + dent * c, y + dent, z + (dent * c if z > .05 else 0)))
    for i in range(len(inner) - 1):
        for k in range(cross):
            m = (k + 1) % cross
            faces.append((i * cross + k, i * cross + m, (i + 1) * cross + m, (i + 1) * cross + k))
    return w.obj_from(name, verts, faces, mat, near, location=(*center[:2], center[2] if len(center) > 2 else -.1), rotation=(0, 0, turn))


def paving(radius, mat, grout, rng, step=.44):
    """Piso de lajes em anéis, cada uma com tamanho, altura e giro próprios."""
    w.lathe("Grout", [(.01, -.012), (radius + .1, -.012), (radius + .25, -.10), (radius + .28, -.3)], grout, 72)
    r = .46
    w.obj_bm("Slab", disc(.43, .05), mat, location=(0, 0, -.022))
    while r < radius:
        depth = step * rng.uniform(.85, 1.15)
        count = max(int(TAU * (r + depth / 2) / (step * 1.35)), 6)
        phase = rng.random()
        for k in range(count):
            a0, a1 = (k + phase) / count * TAU, (k + 1 + phase) / count * TAU
            gap = .012
            bm = bmesh.new()
            inner, outer = r + gap, r + depth - gap
            corners = []
            for radius_, angles in ((inner, (a0, (a0 + a1) / 2, a1)), (outer, (a1, (a0 + a1) / 2, a0))):
                for index, a in enumerate(angles):
                    trim = gap / radius_ * (1 if a == min(a0, a1) else -1 if a == max(a0, a1) else 0)
                    corners.append(bm.verts.new((radius_ * math.cos(a + trim), radius_ * math.sin(a + trim), 0)))
            face = bm.faces.new(corners)
            lift = bmesh.ops.extrude_face_region(bm, geom=[face])
            bmesh.ops.translate(bm, vec=(0, 0, .05), verts=[v for v in lift["geom"] if isinstance(v, bmesh.types.BMVert)])
            bmesh.ops.bevel(bm, geom=bm.edges[:], offset=.008, segments=2, profile=.5, affect="EDGES")
            w.obj_bm("Slab", bm, mat, location=(0, 0, -.022 + rng.uniform(-.006, .008)), rotation_euler=(rng.uniform(-.004, .004),) * 2 + (0,))
        r += depth


def disc(radius, height, sides=48):
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=sides, radius1=radius, radius2=radius, depth=height)
    bm.transform(Matrix.Translation((0, 0, height / 2)))
    bmesh.ops.bevel(bm, geom=bm.edges[:], offset=.008, segments=2, profile=.5, affect="EDGES")
    return bm


def pot(location, size, mat, soil):
    shape = [(.30, 0), (.42, .05), (.55, .28), (.60, .50), (.54, .72), (.42, .86), (.44, .93), (.48, .96), (.46, 1.0), (.40, .97), (.38, .86)]
    w.lathe("Pot", [(r * size, z * size) for r, z in shape], mat, 40, location=location)
    w.lathe("Soil", [(.001, 0), (.40 * size, 0)], soil, 24, location=Vector(location) + Vector((0, 0, size * .88)))


def cushion(location, size, mat, turn=0.0, tilt=0.0):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1)
    bmesh.ops.subdivide_edges(bm, edges=bm.edges[:], cuts=7, use_grid_fill=True)
    for v in bm.verts:
        x, y = v.co.x * 2, v.co.y * 2
        v.co.z *= max((1 - abs(x) ** 3.2) * (1 - abs(y) ** 3.2), .05) ** .5
        v.co.x *= 1 - .07 * (1 - abs(y) ** 2)
        v.co.y *= 1 - .07 * (1 - abs(x) ** 2)
    bm.transform(Matrix.Diagonal((*size, 1)))
    return w.obj_bm("Cushion", bm, mat, angle=80, location=location, rotation_euler=(tilt, 0, turn))


def lantern(location, height, metal, glow):
    """Lanterna de metal vazado com vela acesa."""
    base, r = Vector(location), height * .26
    w.lathe("LanternBase", [(r * 1.1, 0), (r * 1.15, .02), (r, .05), (.001, .05)], metal, 24, location=base)
    w.lathe("LanternTop", [(r * 1.15, 0), (r * .9, height * .08), (r * .3, height * .22), (.012, height * .24), (.012, height * .3)], metal, 24,
            location=base + Vector((0, 0, height * .7)))
    for k in range(8):
        t = k * TAU / 8
        p = base + Vector((math.cos(t) * r, math.sin(t) * r, .03))
        w.tube("LanternBar", [p, p + Vector((0, 0, height * .69))], [.006, .006], metal, 6)
    w.lathe("Flame", [(.004, 0), (.028, .03), (.022, .07), (.004, .13)], glow, 14, location=base + Vector((0, 0, height * .18)))
    point(base + Vector((0, 0, height * .4)), (1, .48, .16), 9, .04)


def oasis():
    rng = random.Random(11)
    clay = w.surface("Clay", [(.24, .105, .05), (.42, .205, .10), (.54, .29, .15)], .92, .8, .7, .035, 7)
    stone = w.surface("Stone", [(.15, .088, .055), (.27, .17, .11), (.38, .26, .175)], .62, 2.5, .6, .014, 16, vary=.30)
    grout = w.surface("Grout", [(.20, .13, .08), (.32, .22, .14)], .95, 6, .4, .01)
    sand = w.surface("Sand", [(.36, .18, .08), (.50, .275, .135)], .95, .15, .5, .05, 3.0)
    cliff = w.surface("Cliff", [(.24, .075, .035), (.42, .155, .07), (.54, .25, .125)], .95, .02, .6, 1.5, .12, stretch=(1, 1, 5))
    boulder = w.surface("Boulder", [(.20, .13, .09), (.40, .27, .18), (.52, .38, .27)], .88, 1.8, .7, .05, 7, vary=.12)
    bark = w.surface("Bark", [(.14, .08, .045), (.30, .19, .11)], .95, 9, .8, .03, 30, stretch=(1, 1, .3))
    palm_leaf = w.leaf("PalmLeaf", (.016, .055, .008), (.075, .165, .022), .40)
    dry_leaf = w.leaf("DryLeaf", (.25, .14, .04), (.42, .27, .09), .3, .7)
    broad = w.leaf("BroadLeaf", (.010, .060, .010), (.055, .185, .024), .42, .28)
    soft = w.leaf("FernLeaf", (.014, .065, .008), (.075, .20, .022), .45)
    grass = w.leaf("GrassLeaf", (.16, .17, .03), (.42, .36, .11), .4, .6)
    terracotta = w.surface("Terracotta", [(.38, .13, .06), (.55, .22, .11)], .7, 5, .2, .01, 40)
    soil = w.surface("Soil", [(.03, .018, .01), (.07, .04, .022)], 1, 20, .8, .03)
    brass = w.surface("Brass", [(.35, .20, .07), (.62, .40, .15)], .32, 12, .1, .004, metal=1)
    glow = w.emit("Candle", (1, .55, .18), 40)
    fabrics = [w.surface(f"Fabric{i}", [tuple(c * .8 for c in color), color], .95, 30, .5, .004, 260) for i, color in
               enumerate([(.62, .13, .07), (.80, .52, .20), (.07, .25, .28), (.78, .68, .54)])]

    paving(4.3, stone, grout, rng)

    def ground(x, y):
        r = math.hypot(x, y)
        near = -.24 + .10 * w.fbm(x, y, .5, 4)
        pond = -1.1 * math.exp(-((x / 2.9) ** 2 + ((y - 7.1) / 1.75) ** 2) ** 1.6)
        far = min(max((r - 11) / 50, 0), 1)
        return near + pond + far * (w.fbm(x, y, .018, 4, 3) * 9 - 1.5) + min(far * .6, 1) * w.fbm(x, y, .06, 3) * 1.4

    w.ring_terrain("SandNear", 4.0, 14, 44, 110, ground, sand, True)
    w.ring_terrain("SandFar", 13.9, 900, 90, 260, ground, sand)
    # Mesas de arenito no horizonte, em degraus como erosão de verdade.
    for k, (angle, distance, size, tall) in enumerate([(-34, 330, 75, 78), (-14, 520, 120, 95), (17, 420, 60, 92), (30, 600, 150, 88), (62, 380, 90, 70),
                                                       (-72, 420, 110, 84), (112, 450, 130, 80), (180, 500, 170, 100), (-128, 430, 110, 75)]):
        c = around(angle, distance)

        def mesa(x, y, c=c, size=size, tall=tall, k=k):
            d = math.hypot(x - c.x, (y - c.y) * 1.2) / size + w.fbm(x, y, .03, 5, k) * .30
            wall = 1 / (1 + math.exp((d - .55) * 26))
            skirt = .42 * math.exp(-max(d - .5, 0) * 3.4)
            level = max(wall * (.86 + .1 * w.fbm(x, y, .05, 3, k)), skirt)
            return -12 + tall * (level * .8 + .2 * math.floor(level * 6) / 6)
        w.terrain("Mesa", size * 3.2, 110, mesa, cliff, c[:2])

    # Arcos: um grande à frente emoldura o deserto, e outros fecham o pátio dos lados e atrás.
    adobe_arch("ArchFront", 9.6, 5.9, 1.5, 1.5, clay, (.4, 10.6, -.4), 0, 1.0)
    for angle, width, tall in ((-66, 2.5, 3.1), (68, 2.5, 3.1), (118, 2.3, 2.9), (-116, 2.3, 2.9), (180, 2.7, 3.3)):
        adobe_arch("Arch", width, tall, 1.55, 1.15, clay, (*around(angle, 6.1)[:2], -.25), -math.radians(angle), 1.1)
    for angle in (-91, 93, 149, -148):
        c = around(angle, 6.25)
        adobe_arch("Wall", .8, 1.7, 1.75, 1.0, clay, (*c[:2], -.3), -math.radians(angle), .7)

    # Espelho d'água com margem de pedras.
    pond = w.water("Water", (.02, .10, .09), 9, .10)
    w.lathe("Pond", [(.01, 0), (1, 0)], pond, 64, location=(0, 7.1, -.40)).scale = (2.75, 1.65, 1)
    for k in range(34):
        t = k / 34 * TAU + rng.uniform(-.06, .06)
        place = (math.cos(t) * rng.uniform(2.55, 2.85), 7.1 + math.sin(t) * rng.uniform(1.5, 1.75), -.36)
        w.rock(place, rng.uniform(.16, .40), boulder, k + 1, detail=3)
    for k, (angle, r, size) in enumerate([(-38, 6.0, .75), (-44, 6.9, 1.1), (41, 5.9, .65), (47, 7.0, 1.2), (-90, 5.1, .45), (88, 5.0, .5), (150, 5.2, .7),
                                          (-150, 5.3, .6)]):
        w.rock(around(angle, r, -.15), size, boulder, 60 + k)

    trees = (bark, palm_leaf, dry_leaf)
    for k, (angle, r, tall, lean, way) in enumerate([(-41, 6.6, 5.0, 1.1, 20), (45, 6.9, 5.6, 1.3, 160), (-31, 11.5, 6.6, .9, 200), (34, 12.5, 7.2, 1.0, 10),
                                                    (-97, 7.9, 6.0, .8, 40), (97, 8.0, 5.6, .9, 140), (150, 8.0, 6.2, .7, 90), (-152, 8.2, 5.4, .8, 60)]):
        w.palm(around(angle, r, -.3), tall, trees, k + 3, 18 if r < 8 else 14, 2.5, lean, r < 9, math.radians(way))
    for k, (angle, r) in enumerate([(-20, 16), (-24, 19), (22, 17), (27, 21), (-48, 20), (52, 18), (12, 26), (-9, 30)]):
        w.palm(around(angle, r, -.4), 5.5 + k % 3, trees, 40 + k, 12, 2.3, .8, False, k)
    for k, (angle, r, size) in enumerate([(-47, 5.5, 1.7), (52, 5.5, 1.8), (-83, 5.3, 1.5), (84, 5.3, 1.6), (134, 5.4, 1.7), (-133, 5.4, 1.6), (163, 5.5, 1.3), (-31, 5.3, 1.5), (34, 5.4, 1.6), (-58, 4.9, 1.9), (61, 4.9, 2.0), (-99, 4.9, 1.9),
                                          (101, 4.9, 1.8), (146, 4.9, 2.0), (-149, 4.9, 1.9)]):
        w.banana(around(angle, r, -.2), broad, bark, 20 + k, 9, size * 1.15)
    for k in range(44):
        angle = rng.choice((-1, 1)) * rng.uniform(26, 176) if k > 19 else [-36, -56, 37, 58, -76, 79, -100, 102, 126, -126, 142, -142, 167, -166, -31, 32, 93, -93, 156, -159][k]
        w.fern(around(angle, rng.uniform(4.75, 5.4), -.2), soft, 30 + k, 11, rng.uniform(.5, 1.0))
    for k in range(110):
        angle = rng.choice((-1, 1)) * rng.uniform(19, 178)
        w.tuft(around(angle, rng.uniform(4.6, 9.5), -.25), grass, k, 34, rng.uniform(.25, .55))
    for k in range(26):
        t = rng.uniform(0, TAU)
        w.tuft((math.cos(t) * 2.9, 7.1 + math.sin(t) * 1.85, -.35), soft if k % 3 else grass, 90 + k, 30, rng.uniform(.3, .6))

    # Trepadeiras que descem pelos arcos do pátio.
    for k in range(34):
        arch = (-66, 68, 118, -116, 180)[k % 5]
        off = rng.uniform(-22, 22)
        top = around(arch + off, 5.45, rng.uniform(3.1, 4.3) - abs(off) * .045)
        parts, p = [], Vector(top)
        for step in range(rng.randint(10, 22)):
            p = p + Vector((rng.uniform(-.03, .03), rng.uniform(-.03, .03), -.085))
            for side in (-1, 1):
                v, f = w.blade(rng.uniform(.09, .15), .045, (.3, -.7), 2, .3, base=.2)
                parts.append((v, f, Matrix.Translation(p) @ Matrix.Rotation(rng.uniform(0, TAU), 4, "Z")))
        w.obj_from("Vine", *w.gather(parts), soft if k % 3 else broad)

    # Recanto: vasos, tapete, almofadas, mesa baixa e lanternas.
    for angle, r, size in ((-58, 3.9, .62), (60, 3.9, .55), (-145, 3.9, .6), (141, 3.8, .5)):
        pot(around(angle, r), size, terracotta, soil)
        w.fern(around(angle, r, size * .9), soft, int(angle), 13, .55)
    for angle, r, size, color in ((-74, 3.3, .72, 0), (-88, 3.5, .62, 1), (-101, 3.3, .7, 2), (76, 3.35, .72, 1), (92, 3.5, .66, 3), (106, 3.3, .6, 0)):
        cushion(around(angle, r, .13), (size, size, .26), fabrics[color], math.radians(-angle + 12))
    for angle in (-88, 91):
        c = around(angle, 2.75)
        w.lathe("Table", [(.02, .30), (.36, .30), (.38, .315), (.38, .335), (.36, .35), (.001, .35)], brass, 48, location=c)
        w.tube("TableLeg", [c, c + Vector((0, 0, .31))], [.10, .05], bark, 12)
        w.lathe("Bowl", [(.05, 0), (.13, .05), (.16, .11), (.15, .11), (.11, .05), (.001, .03)], terracotta, 32, location=c + Vector((0, 0, .35)))
    for angle, r, tall in ((-50, 4.0, .52), (-53.5, 3.75, .36), (51, 4.0, .5), (155, 3.8, .5), (-165, 3.9, .55)):
        lantern(around(angle, r), tall, brass, glow)

    world = bpy.data.worlds.new("World")
    world.use_nodes = True
    tree = world.node_tree
    sky = tree.nodes.new("ShaderNodeTexSky")
    sky.sky_type = "MULTIPLE_SCATTERING"
    sky.sun_elevation, sky.sun_rotation = math.radians(6.5), math.radians(40)
    sky.sun_disc, sky.aerosol_density = True, 2.4
    sky.sun_size = math.radians(1.1)
    back = next(x for x in tree.nodes if x.type == "BACKGROUND")
    tree.links.new(sky.outputs[0], back.inputs[0])
    back.inputs[1].default_value = .42
    bpy.context.scene.world = world
    return dict(name="Oasis", exposure=.02)


# MARK: Chalé na neve

def aurora_sky():
    rng = np.random.default_rng(5)
    a, e = sky_grid()
    up = np.clip(np.sin(e), 0, 1)
    sky = np.array([.004, .010, .028]) + np.stack([.010 * (1 - up) ** 3, .030 * (1 - up) ** 3, .060 * (1 - up) ** 3], 2)
    # Via Láctea tênue, inclinada.
    band = np.exp(-((e - .75 - .45 * np.sin(a + 2.2)) / .20) ** 2)[..., None]
    sky += band * np.array([.010, .012, .022])
    add_stars(sky, rng, 9000, .02, .55)
    width = a.shape[1]
    for base, sway, tall, power, seed in ((.30, .10, .34, 1.0, 1), (.44, .15, .42, .75, 2), (.20, .05, .22, .7, 3), (.66, .16, .40, .4, 4)):
        r = np.random.default_rng(seed)
        fold = base + sway * np.sin(2 * a[0] + seed * 1.7) + sway * .55 * np.sin(5 * a[0] + seed) + sway * .22 * np.sin(13 * a[0] + seed * 2)
        rays = .30 + .70 * smooth_noise(width, 190, r) * (.55 + .45 * smooth_noise(width, 620, r))
        patch = np.clip(smooth_noise(width, 9, r) * 1.7 - .30, 0, 1)
        d = e - fold[None]
        shape = np.where(d > 0, np.exp(-d / (tall * (.45 + .55 * rays[None]))), np.exp(d / .022))
        glow = (shape * (rays * patch)[None] * power)[..., None]
        high = np.clip(d / (tall * .9), 0, 1)[..., None]
        sky += glow * ((1 - high) * np.array([.06, .95, .42]) + high * np.array([.42, .10, .85])) * .62
    return sky


def chalet():
    rng = random.Random(4)
    wood = w.surface("Wood", [(.075, .035, .016), (.17, .085, .040), (.24, .13, .065)], .62, 2.2, .5, .006, 22, stretch=(9, .7, 9), vary=.28)
    log = w.surface("Log", [(.09, .042, .018), (.20, .10, .045), (.28, .16, .08)], .7, 2.0, .6, .012, 16, stretch=(.6, 9, 9), vary=.18)
    post = w.surface("Post", [(.08, .038, .018), (.19, .10, .048)], .7, 2.0, .6, .01, 16, stretch=(9, 9, .6), vary=.15)
    snow = w.surface("Snow", [(.70, .78, .88), (.86, .90, .95)], .55, .6, .35, .03, 9)
    flake = w.surface("SnowBranch", [(.72, .80, .90), (.88, .92, .97)], .7, 4, .2, .01)
    bark = w.surface("PineBark", [(.05, .03, .02), (.12, .075, .045)], .95, 8, .7, .02)
    needles = w.leaf("Needles", (.006, .028, .016), (.022, .065, .030), .15, .6)
    iron = w.surface("Iron", [(.015, .014, .014), (.05, .045, .04)], .55, 10, .2, .004, metal=.8)
    stone = w.surface("FireStone", [(.07, .065, .065), (.20, .19, .185)], .85, 4, .6, .02, 14, vary=.2)
    cloth = [w.surface(f"Blanket{i}", [tuple(c * .7 for c in color), color], .97, 40, .6, .004, 220) for i, color in
             enumerate([(.42, .05, .04), (.55, .50, .42), (.06, .11, .16)])]
    bulb, flame, ember = w.emit("Bulb", (1, .58, .22), 32), w.emit("Fire", (1, .33, .05), 26), w.emit("Ember", (1, .14, .02), 9)
    window = w.emit("Window", (1, .50, .18), 1.1)
    rock = w.surface("Mountain", [(.045, .05, .065), (.11, .115, .135)], .95, .03, .8, 3, .15)

    # Montanha: pedra nas encostas íngremes, neve no resto.
    tree = rock.node_tree
    shader = next(x for x in tree.nodes if x.type == "BSDF_PRINCIPLED")
    color = shader.inputs["Base Color"].links[0].from_socket
    geometry = tree.nodes.new("ShaderNodeNewGeometry")
    axes = tree.nodes.new("ShaderNodeSeparateXYZ")
    tree.links.new(geometry.outputs["Normal"], axes.inputs[0])
    cover = w.ramp(tree, axes.outputs[2], [(.50, (0, 0, 0)), (.68, (1, 1, 1))])
    mix = tree.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    tree.links.new(cover.outputs[0], mix.inputs[0])
    tree.links.new(color, mix.inputs[6])
    mix.inputs[7].default_value = (.72, .80, .92, 1)
    tree.links.new(mix.outputs[2], shader.inputs["Base Color"])

    # Deque de tábuas, uma a uma.
    w.block("UnderDeck", (0, .35, -.09), (8.4, 7.3, .05), iron, 0)
    x = -4.2
    while x < 4.2:
        size = rng.uniform(.135, .165)
        cut = rng.uniform(-1.6, 2.2)
        for y0, y1 in ((-3.3, cut), (cut, 4.0)):
            w.block("Plank", (x + size / 2, (y0 + y1) / 2, -.02 + rng.uniform(-.003, .003)), (size - .008, y1 - y0 - .006, .04), wood, .004)
        x += size
    w.block("DeckEdge", (0, 4.03, -.10), (8.5, .06, .24), wood, .008)
    for side in (-1, 1):
        w.block("DeckEdge", (side * 4.24, .35, -.10), (.06, 7.4, .24), wood, .008)

    def cap(center, size):
        bm = bmesh.new()
        bmesh.ops.create_cube(bm, size=1)
        bmesh.ops.subdivide_edges(bm, edges=bm.edges[:], cuts=5, use_grid_fill=True)
        bm.transform(Matrix.Diagonal((*size, 1)))
        bmesh.ops.bevel(bm, geom=[e for e in bm.edges if e.is_boundary], offset=.01, affect="EDGES")
        for v in bm.verts:
            if v.co.z > 0:
                edge = (1 - abs(v.co.x / size[0] * 2) ** 6) * (1 - abs(v.co.y / size[1] * 2) ** 6)
                p = v.co + Vector(center)
                v.co.z = -size[2] / 2 + size[2] * (.35 + .65 * edge) * (1 + .35 * w.fbm(p.x, p.y, 2.3, 3))
        w.obj_bm("SnowCap", bm, snow, angle=80, location=center)

    # Guarda-corpo com neve. À frente ele é baixo, para não cobrir a vista.
    def rail(a, b, tall):
        a, b = Vector(a), Vector(b)
        way = b - a
        turn = math.atan2(way.y, way.x)
        count = max(round(way.length / 1.4), 1)
        for i in range(count + 1):
            p = a + way * i / count
            w.block("Post", (p.x, p.y, tall / 2), (.10, .10, tall), post, .008)
            cap((p.x, p.y, tall + .075), (.14, .14, .07))
        middle = (a + b) / 2
        w.block("Rail", (middle.x, middle.y, tall + .02), (way.length, .13, .045), log, .008, rotation=(0, 0, turn))
        size = (way.length * .97, .12, .07) if abs(way.x) > abs(way.y) else (.12, way.length * .97, .07)
        cap((middle.x, middle.y, tall + .077), size)
        for k in range(3):
            z = tall * (.22 + .24 * k)
            w.tube("Cable", [(a.x, a.y, z), (b.x, b.y, z)], [.006, .006], iron, 6)
    rail((-4.1, 3.9, 0), (4.1, 3.9, 0), .82)
    rail((-4.15, -2.9, 0), (-4.15, 3.9, 0), .95)
    rail((4.15, -2.9, 0), (4.15, 3.9, 0), .95)

    # Parede de toras atrás, com porta e janelas acesas.
    for i in range(15):
        z = .12 + i * .215
        parts = [(-5.2, 5.2)] if z > 2.35 else [(-5.2, -3.0), (-1.5, -.62), (.62, 1.5), (3.0, 5.2)] if z > .9 else [(-5.2, -.62), (.62, 5.2)]
        for a, b in parts:
            bm = bmesh.new()
            bmesh.ops.create_cone(bm, cap_ends=True, segments=16, radius1=.118, radius2=.118, depth=b - a)
            w.obj_bm("Log", bm, log, location=((a + b) / 2, -3.45, z), rotation_euler=(0, math.pi / 2, 0))
    for c in (-2.25, 2.25):
        w.block("Glass", (c, -3.47, 1.63), (1.48, .02, 1.42), window, 0)
        for dx, dz, sx, sz in ((0, .73, 1.66, .10), (0, -.73, 1.74, .12), (-.78, 0, .10, 1.5), (.78, 0, .10, 1.5), (0, 0, .045, 1.42), (0, .1, 1.5, .04)):
            w.block("Frame", (c + dx, -3.36, 1.63 + dz), (sx, .10, sz), post, .008)
        cap((c, -3.28, .885), (1.7, .16, .08))
        point((c, -3.0, 1.6), (1, .52, .2), 26, .5)
    w.block("Door", (0, -3.44, 1.12), (1.14, .08, 2.24), wood, .01)
    for dx in (-.28, .28):
        w.block("DoorPane", (dx, -3.395, 1.55), (.38, .02, .8), window, 0)
    w.block("DoorTop", (0, -3.37, 2.30), (1.5, .14, .14), post, .01)

    # Beiral com vigas, neve no alto e cordões de luz.
    for x in (-4.0, -2.4, -.8, .8, 2.4, 4.0):
        w.block("Beam", (x, -2.0, 3.28), (.14, 3.2, .20), post, .012, rotation=(-.10, 0, 0))
    for i in range(11):
        w.block("RoofBoard", (0, -3.4 + i * .29, 3.55 - i * .029), (9.2, .275, .035), wood, .004, rotation=(-.10, 0, 0))
    for x in (-4.05, 4.05):
        w.block("Pillar", (x, -.55, 1.56), (.17, .17, 3.12), post, .012)
    for side in (-1, 1):
        for a, b, dip in (((side * 4.05, -.5, 3.05), (side * 4.1, 3.9, 2.55), .45), ((side * 4.1, 3.9, 2.55), (0, 3.9, 2.55), .30)):
            a, b = Vector(a), Vector(b)
            line = [a.lerp(b, u / 24) - Vector((0, 0, dip * 4 * (u / 24) * (1 - u / 24))) for u in range(25)]
            w.tube("Cord", line, [.005] * 25, iron, 5)
            for p in line[2:-1:3]:
                w.lathe("Bulb", [(.001, -.085), (.022, -.075), (.032, -.05), (.022, -.02), (.010, -.005)], bulb, 12, location=p)
                point(p - Vector((0, 0, .05)), (1, .55, .2), 1.1, .03)
        w.block("LightPost", (side * 4.1, 3.9, 1.3), (.07, .07, 2.6), post, .008)

    # Fogueira à direita, com lenha e chamas em camadas.
    fire = Vector((3.05, 2.35, 0))
    for ring in range(3):
        for k in range(13):
            t = (k + ring * .5) / 13 * TAU
            p = fire + Vector((math.cos(t) * .46, math.sin(t) * .46, .07 + ring * .115))
            w.block("FireStone", p, (.115, .215, .105), stone, .022, rotation=(0, 0, t), segments=3)
    w.lathe("Coals", [(.001, .30), (.38, .27)], ember, 24, location=fire)
    for k in range(6):
        t = k * TAU / 6 + .2
        w.tube("Firewood", [fire + Vector((math.cos(t) * .30, math.sin(t) * .30, .30)), fire + Vector((math.cos(t + .4) * .03, math.sin(t + .4) * .03, .58))],
               [.045, .035], bark, 9)
    for k in range(11):
        t, r = k * 2.4, .035 * math.sqrt(k) * 1.4
        tall = .62 * (1 - k * .05) * rng.uniform(.8, 1.15)
        bend = [(math.sin(u * 5 + k) * .045 * u, math.cos(u * 4 + k * 2) * .045 * u, u * tall) for u in (0, .15, .3, .45, .6, .75, .9, 1)]
        w.tube("Flame", [fire + Vector((math.cos(t) * r, math.sin(t) * r, .33)) + Vector(p) for p in bend],
               [.035, .062, .066, .055, .040, .025, .011, .002], flame, 9)
    point(fire + Vector((0, 0, .75)), (1, .42, .12), 190, .16)

    # Banco com manta e almofadas à esquerda.
    for dx in (-.55, .55):
        w.block("BenchLeg", (-3.35, 1.7 + dx * 1.3, .21), (.55, .09, .42), post, .01)
    for k in range(4):
        w.block("BenchSeat", (-3.58 + k * .15, 1.7, .44), (.14, 1.9, .045), wood, .008)
    for k in range(3):
        w.block("BenchBack", (-3.72 - k * .03, 1.7, .62 + k * .15), (.035, 1.9, .13), wood, .008, rotation=(0, -.18, 0))
    cushion((-3.40, 1.15, .55), (.46, .46, .17), cloth[0], .1)
    cushion((-3.40, 2.25, .55), (.46, .46, .17), cloth[2], -.15)
    cushion((-3.60, 1.15, .78), (.42, .42, .15), cloth[1], 1.57, 1.2)

    def slope(x, y):
        r = math.hypot(x, y)
        shore = min(max((r - 5) / 26, 0), 1)
        lake = math.exp(-((x / 120) ** 2 + ((y - 125) / 88) ** 2) ** 3)
        hills = w.fbm(x, y, .02, 4, 8) * 4 * min(max((r - 16) / 50, 0), 1)
        return -.45 - 8.5 * shore * (.6 + .4 * max(y / max(r, 1), -1)) + .25 * w.fbm(x, y, .25, 4) + hills - 6 * lake + max(0, r - 190) * .10

    w.ring_terrain("SnowNear", 4.3, 16, 36, 110, slope, snow, True)
    w.ring_terrain("SnowFar", 15.9, 420, 80, 240, slope, snow)
    ice = w.water("Lake", (.006, .018, .030), .6, .03, .05)
    w.lathe("Lake", [(.1, 0), (1, 0)], ice, 96, False, location=(0, 125, -12.2)).scale = (150, 110, 1)

    def peaks(x, y):
        r = math.hypot(x, y)
        rise = min(max((r - 330) / 420, 0), 1)
        ridge = w.ridged(x, y, .0019, 7, 2.3)
        front = .70 + .30 * abs(x) / max(r, 1)
        return -18 + rise ** 1.15 * (95 + 215 * ridge) * front
    w.ring_terrain("Peaks", 320, 1500, 120, 520, peaks, rock)

    # Floresta: modelos detalhados perto e cópias até as montanhas.
    near = [w.pine(f"Pine{k}", 5.5 + k * .8, needles, bark, flake, k, True, 15, 9) for k in range(2)]
    far = [w.pine(f"FarPine{k}", 7.5 + k, needles, bark, flake, 9 + k, False, 11, 7) for k in range(2)]
    for k, (angle, r) in enumerate([(-50, 7.6), (-62, 9.2), (52, 8.0), (66, 9.6), (-86, 8.4), (88, 8.6)]):
        c = around(angle, r)
        w.scatter(near[k % 2], (c.x, c.y, slope(c.x, c.y) - .1), k * 1.7, rng.uniform(.85, 1.1))
    placed = 0
    while placed < 1100:
        angle, r = rng.uniform(-180, 180), 11 + 240 * rng.random() ** 1.5
        c = around(angle, r)
        lake = (c.x / 135) ** 2 + ((c.y - 125) / 98) ** 2
        if lake < 1 or (abs(angle) < 42 and r < 34) or w.fbm(c.x, c.y, .03, 3, 5) < -.25:
            continue
        w.scatter(far[placed % 2], (c.x, c.y, slope(c.x, c.y) - .2), rng.uniform(0, TAU), rng.uniform(.7, 1.5))
        placed += 1
    for group in near + far:
        for item in group:
            bpy.data.objects.remove(item)

    image_world(aurora_sky(), 1.0)
    sun((-.55, .35, .62), (.55, .70, 1), .55, .02)
    return dict(name="Chale", exposure=.75)


# MARK: Estação orbital

def space_sky():
    rng = np.random.default_rng(9)
    a, e = sky_grid()
    x, y, z = np.cos(e) * np.sin(a), np.cos(e) * np.cos(a), np.sin(e)
    sky = np.zeros((*a.shape, 3)) + np.array([.0012, .0016, .004])
    # Faixa da galáxia: soma de ondas no espaço 3D, sem emenda nem polo.
    axis = np.array([.35, .30, .89])
    d = x * axis[0] + y * axis[1] + z * axis[2]
    cloud = np.zeros_like(a)
    for octave in range(6):
        f = 2.2 * 1.9 ** octave
        for _ in range(4):
            v = rng.normal(size=3)
            v /= np.linalg.norm(v)
            cloud += np.sin((x * v[0] + y * v[1] + z * v[2]) * f * 2 + rng.uniform(0, TAU)) * .55 ** octave / 4
    lane = np.exp(-((d + cloud * .10) / .20) ** 2) * np.clip(.55 + cloud * .9, 0, 2)
    dust = np.exp(-((d + cloud * .16) / .045) ** 2) * .75
    sky += (lane * (1 - dust))[..., None] * np.array([.055, .045, .075])
    sky += (np.exp(-((d - .05) / .09) ** 2) * np.clip(cloud, 0, 1))[..., None] * np.array([.10, .035, .05])
    add_stars(sky, rng, 16000, -math.pi / 2 + .01, .9)
    return sky


def planet_material():
    """Oceano, terra, gelo e nuvens em um só material."""
    mat, tree, shader = w.nodes_of("Planet")
    land = w.noise_node(tree, 2.1, 12, .58, space="Generated")
    dry = w.noise_node(tree, 5.5, 8, .6, space="Generated")
    clouds = w.noise_node(tree, 3.2, 14, .62, stretch=(1, 1, 2.3), space="Generated")
    clouds.inputs["Distortion"].default_value = .9
    sea = w.ramp(tree, land.outputs[0], [(.44, (.004, .020, .075)), (.525, (.010, .085, .16))]).outputs[0]
    ground = w.ramp(tree, dry.outputs[0], [(.35, (.035, .075, .022)), (.52, (.13, .12, .045)), (.68, (.30, .20, .10))]).outputs[0]
    shore = w.ramp(tree, land.outputs[0], [(.528, (0, 0, 0)), (.536, (1, 1, 1))]).outputs[0]
    cover = w.ramp(tree, clouds.outputs[0], [(.50, (0, 0, 0)), (.68, (.95, .95, .95))]).outputs[0]
    previous = sea
    for factor, color in ((shore, ground), (cover, None)):
        mix = tree.nodes.new("ShaderNodeMix")
        mix.data_type = "RGBA"
        tree.links.new(factor, mix.inputs[0])
        tree.links.new(previous, mix.inputs[6])
        if color:
            tree.links.new(color, mix.inputs[7])
        else:
            mix.inputs[7].default_value = (.86, .90, .95, 1)
        previous = mix.outputs[2]
    tree.links.new(previous, shader.inputs["Base Color"])
    shader.inputs["Roughness"].default_value = .6
    # Atmosfera: a borda do disco fica azul.
    edge = tree.nodes.new("ShaderNodeLayerWeight")
    edge.inputs[0].default_value = .22
    haze = w.ramp(tree, edge.outputs["Facing"], [(.25, (0, 0, 0)), (1, (.16, .42, 1))]).outputs[0]
    tree.links.new(haze, shader.inputs["Emission Color"])
    shader.inputs["Emission Strength"].default_value = .32
    return mat


def display(name, color, strength):
    """Tela acesa com barras e linhas de dados, em vez de uma cor lisa."""
    mat, tree, shader = w.nodes_of(name)
    bars = w.noise_node(tree, 7, 2, .5, (9, 9, .6))
    rows = w.noise_node(tree, 30, 1, .5, (.25, .25, 1.6))
    both = tree.nodes.new("ShaderNodeMath")
    both.operation = "MULTIPLY"
    tree.links.new(w.ramp(tree, bars.outputs[0], [(.50, (.10,) * 3), (.53, (1, 1, 1))]).outputs[0], both.inputs[0])
    tree.links.new(w.ramp(tree, rows.outputs[0], [(.49, (.05,) * 3), (.52, (1, 1, 1))]).outputs[0], both.inputs[1])
    tint = w.ramp(tree, both.outputs[0], [(0, tuple(c * .05 for c in color)), (1, color)])
    shader.inputs["Base Color"].default_value = (.005, .006, .008, 1)
    shader.inputs["Roughness"].default_value = .12
    tree.links.new(tint.outputs[0], shader.inputs["Emission Color"])
    shader.inputs["Emission Strength"].default_value = strength
    return mat


def station():
    rng = random.Random(2)
    white = w.surface("Panel", [(.50, .49, .47), (.64, .63, .60)], .34, 2, .08, .003, 60, vary=.07, coat=.3)
    grey = w.surface("PanelGrey", [(.14, .15, .17), (.21, .22, .25)], .42, 3, .12, .003, 60, vary=.14)
    dark = w.surface("PanelDark", [(.020, .022, .028), (.045, .048, .058)], .35, 4, .1, .002, 80)
    metal = w.surface("Steel", [(.38, .40, .43), (.58, .60, .63)], .28, 8, .06, .002, 90, metal=1)
    floor_ = w.surface("Floor", [(.055, .060, .070), (.10, .108, .125)], .22, 3, .05, .002, 90, vary=.12, coat=.5)
    seat = w.surface("Seat", [(.10, .13, .20), (.16, .20, .29)], .85, 40, .5, .003, 240)
    accent = w.surface("Accent", [(.50, .16, .03), (.66, .25, .06)], .45, 6, .05, .002)
    soil = w.surface("Soil", [(.03, .018, .01), (.07, .04, .022)], 1, 20, .8, .03)
    bark = w.surface("Bark", [(.10, .06, .035), (.20, .13, .08)], .95, 9, .8, .02, 30)
    broad = w.leaf("BroadLeaf", (.016, .10, .016), (.08, .26, .05), .35, .28)
    soft = w.leaf("FernLeaf", (.025, .12, .02), (.11, .30, .05), .40)
    cool, warm = w.emit("Cool", (.22, .60, 1), 5), w.emit("Warm", (1, .50, .18), 7)
    screen = [display(f"Screen{i}", c, p) for i, (c, p) in enumerate([((.06, .42, .85), 2.2), ((.10, .75, .62), 1.8), ((.95, .42, .12), 1.9)])]
    R, TOP = 4.6, 3.5

    def sector(name, r0, r1, a0, a1, z0, z1, mat, bevel=.008, cuts=3, gap=.006):
        """Bloco curvo em volta do centro. Ângulos em graus, 0 à frente."""
        bm = bmesh.new()
        rows = []
        for i in range(cuts + 1):
            row = []
            for r, z in ((r0 + gap, z0), (r1 - gap, z0), (r1 - gap, z1), (r0 + gap, z1)):
                trim = math.degrees(gap / r)
                a = (a0 + trim) + (a1 - a0 - 2 * trim) * i / cuts
                row.append(bm.verts.new(around(a, r, z)))
            rows.append(row)
        for p, q in zip(rows, rows[1:]):
            for k in range(4):
                m = (k + 1) % 4
                bm.faces.new((p[k], p[m], q[m], q[k]))
        bm.faces.new(rows[0])
        bm.faces.new(rows[-1])
        if bevel:
            sharp = [e for e in bm.edges if len(e.link_faces) == 2 and e.calc_face_angle(0) > .8]
            bmesh.ops.bevel(bm, geom=sharp, offset=bevel, segments=2, profile=.5, affect="EDGES")
        return w.obj_bm(name, bm, mat)

    def strut(points, width, depth, mat):
        """Viga que segue os pontos, com a face voltada para o centro."""
        verts, faces = [], []
        for p in points:
            p = Vector(p)
            out = Vector((p.x, p.y, 0)).normalized()
            side = Vector((out.y, -out.x, 0))
            for s, o in ((-1, 0), (-.72, -.35), (.72, -.35), (1, 0), (1, 1), (-1, 1)):
                verts.append(p + side * s * width / 2 + out * o * depth)
        for i in range(len(points) - 1):
            for k in range(6):
                m = (k + 1) % 6
                faces.append((i * 6 + k, i * 6 + m, (i + 1) * 6 + m, (i + 1) * 6 + k))
        return w.obj_from("Strut", verts, faces, mat, smooth=False)

    # Piso em anéis de placas, com filetes de luz.
    w.lathe("FloorCore", [(.01, 0), (.62, 0), (.64, -.01), (.64, -.05)], dark, 64)
    w.lathe("UnderFloor", [(.01, -.05), (R + .6, -.05)], dark, 64)
    for r0, r1, count in ((.70, 1.75, 12), (1.75, 3.0, 20), (3.06, 4.0, 28)):
        for k in range(count):
            a0, a1 = k * 360 / count, (k + 1) * 360 / count
            sector("FloorPlate", r0, r1, a0, a1, -.04, rng.choice((0, 0, .0015)), floor_, .006, 3)
    w.lathe("FloorLight", [(.645, .001), (.685, .001)], cool, 96)
    w.lathe("FloorLight", [(3.012, .001), (3.048, .001)], cool, 128)

    # Degrau e consoles em volta da janela.
    for k in range(20):
        a0 = -90 + k * 9
        sector("Step", 4.0, 4.35, a0, a0 + 9, -.04, .14, grey, .012)
        sector("Console", 4.35, 5.05, a0, a0 + 9, -.04, .62, white, .03)
        sector("ConsoleTop", 4.30, 5.10, a0, a0 + 9, .62, .67, dark, .012)
        if k % 2:
            sector("Screen", 4.42, 4.72, a0 + 1.2, a0 + 7.8, .671, .674, screen[k // 2 % 3], 0)
            for j in range(5):
                sector("Key", 4.80, 4.84, a0 + 1.4 + j * 1.3, a0 + 2.3 + j * 1.3, .67, .684, metal if j % 2 else accent, .002, 1, .001)
    sector("StepLight", 3.985, 4.0, -90, 90, .05, .065, warm, 0, 60, 0)

    # Janela panorâmica: montantes curvos até o teto.
    arc = [(5.0, .64 + u) for u in np.linspace(0, 1.9, 7)] + \
          [(5.0 - 1.9 * (1 - math.cos(t)), 2.54 + 1.95 * math.sin(t)) for t in np.linspace(0, math.pi / 2, 14)[1:]]
    for k in range(7):
        strut([around(-90 + k * 30, r, z) for r, z in arc], .15, .17, white)
    for r, z, size in ((5.0, 2.56, .035), (3.12, 4.46, .07)):
        w.tube("WindowRing", [around(a, r, z) for a in np.linspace(-90, 90, 90)], [size] * 90, metal, 8)

    # Meia parede de trás: painéis, luzes, dutos e armários.
    for k in range(15):
        a0 = 90 + k * 12
        for z0, z1, mat, depth in ((0, .55, grey, 0), (.58, 1.62, white, .02), (1.65, 2.55, white if k % 4 else dark, 0), (2.60, 3.3, grey, -.14), (3.32, 4.5, dark, -.30)):
            sector("WallPanel", 4.55 + depth, 4.95, a0, a0 + 12, z0, z1, mat, .018)
        sector("WallLight", 4.52, 4.56, a0 + .3, a0 + 11.7, 2.56, 2.59, cool, 0)
        if k % 4 == 0:
            for j in range(4):
                sector("WallScreen", 4.535, 4.545, a0 + 1.5 + j % 2 * 4.7, a0 + 5.8 + j % 2 * 4.7, 1.72 + j // 2 * .40, 2.06 + j // 2 * .40, screen[(j + k) % 3], 0, 2, 0)
        if k % 3 == 1:
            sector("Handle", 4.52, 4.56, a0 + 4.6, a0 + 7.4, .96, 1.0, accent, .006)
            for dz in (.16, .24, .32, .40):
                sector("Vent", 4.535, 4.56, a0 + 2, a0 + 10, dz, dz + .035, dark, .004)
    for z, r in ((3.05, .05), (3.16, .035), (2.93, .03)):
        w.tube("Pipe", [around(a, 4.60, z) for a in np.linspace(92, 268, 90)], [r] * 90, metal, 10)
    sector("DoorFrame", 4.40, 4.60, 169, 191, 0, 2.45, dark, .03, 6)
    for a0, a1 in ((170.5, 179.8), (180.2, 189.5)):
        sector("Door", 4.36, 4.42, a0, a1, .02, 2.3, white, .02, 4)
        sector("DoorStripe", 4.352, 4.362, a0 + 1, a1 - 1, 1.05, 1.13, accent, 0, 4)

    # Teto escuro com anel de luz. À frente a janela sobe até ele.
    w.lathe("Ceiling", [(.01, 4.62), (1.1, 4.62), (1.14, 4.56), (1.9, 4.54), (1.95, 4.48), (3.20, 4.44)], dark, 96)
    w.lathe("CeilingLight", [(1.26, 4.535), (1.33, 4.535)], warm, 96)
    w.lathe("CeilingLight", [(2.05, 4.47), (2.11, 4.47)], cool, 96)
    w.lathe("CeilingRing", [(2.50, 4.46), (2.53, 4.38), (2.72, 4.38), (2.75, 4.46)], metal, 96)
    for k in range(9):
        sector("CeilingBack", 3.15, 4.8, 90 + k * 20, 110 + k * 20, 4.40, 4.52, grey, .02, 5)
        strut([around(100 + k * 20, r, z) for r, z in ((2.7, 4.42), (3.5, 4.38), (4.3, 4.36))], .12, .07, white)
        w.lathe("Spot", [(.001, 0), (.055, 0), (.07, .02), (.07, .05)], warm, 20, location=around(100 + k * 20, 3.55, 4.33))

    # Sofá curvo dos dois lados, mesa e jardim.
    for side in (-1, 1):
        for k in range(4):
            a0 = side * 104 + side * k * 13
            a, b = sorted((a0, a0 + side * 13))
            sector("SofaBase", 3.42, 4.25, a, b, 0, .22, dark, .02)
            sector("SofaSeat", 3.36, 4.15, a, b, .22, .46, seat, .05, 4, .01)
            sector("SofaBack", 4.02, 4.34, a, b, .42, .95, seat, .06, 4, .01)
        sector("SofaLight", 3.44, 3.46, *sorted((side * 104, side * 156)), .03, .05, warm, 0, 24, 0)
        c = around(side * 92, 3.5)
        pot_ = [(.30, 0), (.36, .03), (.38, .50), (.36, .53), (.33, .53), (.32, .46)]
        w.lathe("Planter", pot_, white, 48, location=c)
        w.lathe("Soil", [(.001, 0), (.33, 0)], soil, 24, location=c + Vector((0, 0, .47)))
        w.banana(c + Vector((0, 0, .44)), broad, bark, 5 + side, 9, 1.35)
        for k in range(3):
            w.fern(c + Vector((math.cos(k * 2.1) * .2, math.sin(k * 2.1) * .2, .46)), soft, k + side, 9, .38)
    for side in (-1, 1):
        c = around(side * 128, 2.45)
        w.lathe("Table", [(.16, 0), (.18, .02), (.05, .05), (.045, .36), (.10, .39), (.42, .40), (.44, .415), (.43, .43), (.001, .43)], metal, 48, location=c)
        w.fern(c + Vector((0, 0, .42)), soft, 50 + side, 9, .26)

    # O planeta ocupa a janela, com a noite de um lado, e uma lua ao longe.
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=256, v_segments=128, radius=330)
    w.obj_bm("Planet", bm, planet_material(), False, location=around(-16, 455, -95), rotation_euler=(.5, .35, 1.1))
    moon = w.surface("Moon", [(.12, .115, .11), (.34, .33, .32)], .95, 2.2, .9, 1.2, 7, space="Generated")
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=6, radius=17)
    w.obj_bm("Moon", bm, moon, False, location=around(44, 420, 120))
    image_world(space_sky(), 1.0)
    sun((.86, -.05, .50), (1, .93, .84), 6.5, .009)
    point((0, -.6, 4.1), (.55, .75, 1), 16, .6)
    for side in (-1, 1):
        point(around(side * 122, 3.3, 3.2), (1, .62, .32), 46, .25)
    return dict(name="Estacao", exposure=.55)


# MARK: Saída

def export_near(name, limit):
    """Une a malha próxima em uma peça, sem materiais nem UV: o app projeta o panorama nela. Já nos eixos do SceneKit."""
    graph = bpy.context.evaluated_depsgraph_get()
    verts, faces, count = [], [], 0
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH" or not obj.get("perto"):
            continue
        mesh = obj.evaluated_get(graph).to_mesh()
        mesh.calc_loop_triangles()
        if mesh.loop_triangles:
            points = np.empty(len(mesh.vertices) * 3, np.float32)
            mesh.vertices.foreach_get("co", points)
            points = points.reshape(-1, 3)
            matrix = np.array(obj.matrix_world, np.float32)
            verts.append(points @ matrix[:3, :3].T + matrix[:3, 3])
            index = np.empty(len(mesh.loop_triangles) * 3, np.int32)
            mesh.loop_triangles.foreach_get("vertices", index)
            faces.append(index.reshape(-1, 3) + count)
            count += len(points)
        obj.evaluated_get(graph).to_mesh_clear()
    points, index = np.concatenate(verts), np.concatenate(faces)
    # Ficam os triângulos que ocupam mais do campo de visão. No lugar dos outros aparece o panorama, com a mesma cor.
    a, b, c = (points[index[:, k]] for k in range(3))
    area = np.linalg.norm(np.cross(b - a, c - a), axis=1) / 2
    away = np.linalg.norm((a + b + c) / 3 - np.array(EYE), axis=1)
    total = len(index)
    index = index[np.sort(np.argsort(-area / away ** 2)[:limit])]
    used, index = np.unique(index, return_inverse=True)
    place = points[used][:, [0, 2, 1]] * np.array([1, 1, -1], np.float32)
    path = n.ASSETS / "Environments" / f"{name}.bin"
    with open(path, "wb") as out:
        out.write(b"CEN1" + np.array([len(place), len(index.ravel()) // 3], "<u4").tobytes())
        out.write(place.astype("<f4").tobytes() + index.ravel().astype("<u4").tobytes())
    print("PERTO_OK", name, total, "->", len(index.ravel()) // 3, path.stat().st_size)


def setup(samples, exposure):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples, scene.cycles.use_denoising = samples, True
    scene.cycles.use_adaptive_sampling, scene.cycles.adaptive_threshold = True, .02
    scene.cycles.max_bounces, scene.cycles.transparent_max_bounces = 5, 4
    scene.cycles.sample_clamp_indirect = 4
    scene.cycles.caustics_reflective = scene.cycles.caustics_refractive = False
    scene.view_settings.view_transform = "AgX"
    looks = [i.identifier for i in scene.view_settings.bl_rna.properties["look"].enum_items]
    for look in ("AgX - Punchy", "AgX - Medium High Contrast"):
        try:
            scene.view_settings.look = look
            break
        except TypeError:
            print("looks", looks)
    scene.view_settings.exposure = exposure


def camera(panorama, turn=0.0, lens=18.0, pitch=0.0):
    data = bpy.data.cameras.new("Eye")
    data.clip_start, data.clip_end = .02, 5000
    if panorama:
        data.type, data.panorama_type = "PANO", "EQUIRECTANGULAR"
    data.lens = lens
    obj = bpy.data.objects.new("Eye", data)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = EYE
    obj.rotation_euler = (math.pi / 2 + math.radians(pitch), 0, -math.radians(turn))
    bpy.context.scene.camera = obj


def shoot(path, width, height):
    render = bpy.context.scene.render
    render.resolution_x, render.resolution_y, render.resolution_percentage = width, height, 100
    render.image_settings.file_format, render.image_settings.quality = "JPEG", 93
    render.filepath = str(path)
    bpy.ops.render.render(write_still=True)
    print("RENDER_OK", path)


BUILDERS = {"oasis": oasis, "chale": chalet, "estacao": station}

if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:]

    def option(key, fallback):
        return type(fallback)(args[args.index(key) + 1]) if key in args else fallback

    n.reset()
    info = BUILDERS[args[0]]()
    setup(option("--amostras", 96), info["exposure"])
    print("CENA", info["name"], "tris", n.triangles())
    preview = option("--previa", "")
    if preview:
        camera(True)
        shoot(Path(preview) / f"{args[0]}.jpg", option("--largura", 1024), option("--largura", 1024) // 2)
    else:
        camera(True)
        width = option("--largura", 4096)
        if "--so-malha" not in args:
            shoot(n.ASSETS / "Environments" / f"{info['name']}.jpg", width, width // 2)
        if "--salvar" in args:
            bpy.ops.wm.save_as_mainfile(filepath=option("--salvar", ""), copy=True)
        export_near(info["name"] + "Perto", option("--triangulos", 220000))
