"""Modela o gorila articulado e os três mapas do Apple Gorilla Z. Tudo aqui é arte própria.

Uso: blender --background --factory-startup --python build_gorilla.py -- <jogador|canyon|cavernas|floresta|todos>

Metros, chão perto de Z = 0, origem em terreno livre: é ali que os jogadores nascem.
Objetos `Mapa_*` têm colisão. Objetos `Deco_*` são só visuais. Materiais `Brilho*` ignoram a luz.
"""
import math
import random
import sys
import tempfile
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import neon_lib as n

TEMP = Path(tempfile.mkdtemp(prefix="gorila_"))


# ---------- Texturas repetíveis ----------

def noise(size, cells, seed):
    """Ruído suave que emenda nas bordas."""
    grid = np.random.default_rng(seed).random((cells, cells))
    t = np.arange(size) * cells / size
    i = t.astype(int)
    f = t - i
    f = f * f * (3 - 2 * f)
    j = (i + 1) % cells
    rows = grid[i] * (1 - f)[:, None] + grid[j] * f[:, None]
    return rows[:, i] * (1 - f) + rows[:, j] * f


def fractal(size, cells, seed, octaves=4):
    total = sum(noise(size, cells * 2 ** k, seed + k) * 0.5 ** k for k in range(octaves))
    return (total - total.min()) / (total.max() - total.min())


def ramp(values, stops):
    points = [s[0] for s in stops]
    return np.stack([np.interp(values, points, [s[1][c] for s in stops]) for c in range(3)], -1)


def texture(name, rgb):
    size = rgb.shape[0]
    pixels = np.ones((size, size, 4), np.float32)
    pixels[..., :3] = np.clip(rgb, 0, 1)
    image = bpy.data.images.new(name, size, size)
    image.pixels.foreach_set(pixels.ravel())
    image.filepath_raw = str(TEMP / f"{name}.png")
    image.file_format = "PNG"
    image.save()
    return image


def rows(size):
    return np.repeat(np.arange(size)[:, None] / size, size, 1)


def make_sand(s=256):
    v = fractal(s, 6, 1) * .7 + noise(s, 64, 9) * .3
    return ramp(v, [(0, (.72, .49, .28)), (.5, (.86, .64, .39)), (1, (.95, .77, .52))])


def make_strata(s=512):
    y = (rows(s) + (fractal(s, 4, 3) - .5) * .09) % 1
    bands = np.interp(y * 9 % 1, [0, .12, .2, .85, 1], [.25, .9, .7, .55, .25])
    hue = np.random.default_rng(5).random(9)[(y * 9).astype(int) % 9]
    v = bands * .55 + hue * .45
    return ramp(v, [(0, (.42, .17, .12)), (.4, (.70, .33, .19)), (.75, (.87, .52, .29)), (1, (.95, .70, .45))]) \
        * (.85 + .3 * fractal(s, 16, 7)[..., None])


def make_rock(s=512):
    v = fractal(s, 5, 11, 5)
    crack = np.abs(fractal(s, 6, 21) - .5) < .012
    return ramp(v, [(0, (.17, .17, .26)), (.5, (.31, .30, .43)), (1, (.50, .47, .62))]) * np.where(crack, .6, 1)[..., None]


def make_dirt(s=256):
    v = fractal(s, 7, 31) * .7 + noise(s, 48, 33) * .3
    return ramp(v, [(0, (.24, .17, .20)), (.6, (.42, .31, .31)), (1, (.58, .45, .41))])


def make_grass(s=256):
    v = fractal(s, 6, 41) * .5 + noise(s, 64, 43) * .5
    return ramp(v, [(0, (.13, .36, .13)), (.5, (.27, .56, .19)), (1, (.55, .77, .29))])


def make_bark(s=256):
    x = np.repeat(np.arange(s)[None] / s, s, 0) + (fractal(s, 4, 51) - .5) * .12
    v = np.abs(np.sin(x * math.pi * 10)) * .6 + fractal(s, 8, 53) * .4
    return ramp(v, [(0, (.17, .10, .07)), (.5, (.39, .25, .16)), (1, (.57, .40, .26))])


def make_wood(s=256):
    y = rows(s)
    plank = (y * 4).astype(int)
    grain = noise(s, 4, 61) * .3 + np.sin((y * 60 + noise(s, 4, 63) * 5)) * .12
    v = .45 + grain + np.random.default_rng(3).random(4)[plank] * .25
    v = np.where((y * 4 % 1) < .05, .05, v)
    return ramp(v, [(0, (.20, .11, .06)), (.5, (.60, .38, .20)), (1, (.82, .60, .36))])


def make_leaves(s=256):
    v = fractal(s, 12, 71) * .6 + noise(s, 40, 73) * .4
    return ramp(v, [(0, (.09, .30, .12)), (.5, (.21, .55, .18)), (1, (.58, .82, .30))])


def make_fur(s=256):
    v = noise(s, 64, 81) * .35 + fractal(s, 10, 83) * .4 + noise(s, 24, 85) * .25
    return ramp(v, [(0, (.52, .52, .55)), (.5, (.78, .78, .80)), (1, (1, 1, 1))])


def make_skin(s=128):
    v = fractal(s, 6, 91)
    return ramp(v, [(0, (.33, .27, .29)), (1, (.47, .39, .40))])


def make_lava(s=512):
    v = np.abs(fractal(s, 5, 101, 4) - .5) * 2
    return ramp(v, [(0, (1, .93, .45)), (.07, (1, .62, .08)), (.17, (.93, .22, .03)), (.32, (.27, .05, .04)), (1, (.10, .04, .05))])


MAKERS = {
    "Areia": make_sand, "Estratos": make_strata, "Rocha": make_rock, "Terra": make_dirt, "Grama": make_grass,
    "Casca": make_bark, "Madeira": make_wood, "Folhas": make_leaves, "Pelo": make_fur, "Pele": make_skin,
    "BrilhoLava": make_lava,
}
FLAT = {
    "BrilhoCristalAzul": (.25, .85, 1), "BrilhoCristalRoxo": (.72, .38, 1), "BrilhoLampiao": (1, .78, .35),
    "BrilhoOlho": (1, 1, 1), "Pupila": (.02, .02, .03), "Maca": (.86, .08, .10), "FolhaMaca": (.32, .78, .22),
}


def surface(name):
    if name in bpy.data.materials:
        return bpy.data.materials[name]
    mat = bpy.data.materials.new(name)
    if mat.node_tree is None:
        mat.use_nodes = True
    shader = next(x for x in mat.node_tree.nodes if x.type == "BSDF_PRINCIPLED")
    shader.inputs["Roughness"].default_value = .95
    if name in FLAT:
        shader.inputs["Base Color"].default_value = (*(c ** 2.2 for c in FLAT[name]), 1)
    else:
        node = mat.node_tree.nodes.new("ShaderNodeTexImage")
        node.image = texture(name, MAKERS[name]())
        mat.node_tree.links.new(node.outputs["Color"], shader.inputs["Base Color"])
    return mat


# ---------- Malhas ----------

def box_uv(bm, scale):
    """Projeta a textura pelos eixos, em metros, sem emendas abertas à mão."""
    layer = bm.loops.layers.uv.verify()
    for face in bm.faces:
        a = [abs(c) for c in face.normal]
        axis = a.index(max(a))
        for loop in face.loops:
            p = loop.vert.co
            uv = (p.x, p.y) if axis == 2 else ((p.x, p.z) if axis == 1 else (p.y, p.z))
            loop[layer].uv = (uv[0] / scale, uv[1] / scale)


def add(name, bm, mat, scale=3.0, pivot=(0, 0, 0), smooth=False, fix=True):
    if fix:
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.normal_update()
    box_uv(bm, scale)
    bm.transform(Matrix.Translation(-Vector(pivot)))
    mesh = bpy.data.meshes.new(name + "_Mesh")
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(surface(mat))
    if smooth:
        mesh.shade_smooth()
    obj = bpy.data.objects.new(name, mesh)
    obj.location = pivot
    bpy.context.scene.collection.objects.link(obj)
    return obj


def field_mesh(field, origin, voxel, target):
    """Superfície do campo (positivo = pedra), por redes de superfície, com as faces viradas para o ar."""
    solid = field > 0
    corner = np.zeros(tuple(s - 1 for s in field.shape), np.int32)
    total = np.zeros(corner.shape + (3,), np.float32)
    count = np.zeros(corner.shape, np.float32)
    base = np.stack(np.meshgrid(*[np.arange(s) for s in corner.shape], indexing="ij"), -1).astype(np.float32)

    def cut(o):
        return tuple(slice(o[k], field.shape[k] - 1 + o[k]) for k in range(3))
    for axis in range(3):
        others = [k for k in range(3) if k != axis]
        for a in (0, 1):
            for b in (0, 1):
                low = [0, 0, 0]
                low[others[0]], low[others[1]] = a, b
                high = list(low)
                high[axis] = 1
                f0, f1 = field[cut(low)], field[cut(high)]
                cross = (f0 > 0) != (f1 > 0)
                t = np.where(cross, f0 / np.where(cross, f0 - f1, 1), 0)
                point = base + np.array(low, np.float32)
                point[..., axis] += t
                total += point * cross[..., None]
                count += cross
    active = count > 0
    corner[active] = np.arange(active.sum())
    verts = (total[active] / count[active][:, None]) * voxel + np.array(origin)

    quads = []
    for axis in range(3):
        u, v = (axis + 1) % 3, (axis + 2) % 3
        low = [slice(1, -1)] * 3
        low[axis] = slice(0, -1)
        high = list(low)
        high[axis] = slice(1, None)
        a, b = solid[tuple(low)], solid[tuple(high)]
        for flip, mask in ((False, a & ~b), (True, ~a & b)):
            idx = np.argwhere(mask)
            idx[:, u] += 1
            idx[:, v] += 1
            ring = []
            for du, dv in ((1, 1), (0, 1), (0, 0), (1, 0)):
                p = idx.copy()
                p[:, u] -= du
                p[:, v] -= dv
                ring.append(corner[p[:, 0], p[:, 1], p[:, 2]])
            quad = np.stack(ring, 1)
            quads.append(quad[:, ::-1] if flip else quad)
    faces = np.concatenate(quads)

    mesh = bpy.data.meshes.new("campo")
    mesh.from_pydata(verts.tolist(), [], faces.tolist())
    obj = bpy.data.objects.new("campo", mesh)
    bpy.context.scene.collection.objects.link(obj)
    modifier = obj.modifiers.new("reduz", "DECIMATE")
    modifier.ratio = min(1, target / (len(faces) * 2))
    modifier.use_collapse_triangulate = True
    result = bpy.data.meshes.new_from_object(obj.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    bm = bmesh.new()
    bm.from_mesh(result)
    bpy.data.objects.remove(obj)
    bm.normal_update()
    return bm


def split_by_slope(bm, floor, wall, limit=.72, wall_scale=9, floor_scale=5):
    """Chão e parede recebem materiais diferentes."""
    parts = [bm, bm.copy()]
    for part, keeps_floor in zip(parts, (True, False)):
        drop = [f for f in part.faces if (f.normal.z > limit) != keeps_floor]
        bmesh.ops.delete(part, geom=drop, context="FACES")
    add(f"Mapa_{floor}", parts[0], floor, floor_scale, fix=False)
    add(f"Mapa_{wall}", parts[1], wall, wall_scale, fix=False)


def coordinates(low, high, voxel):
    axes = [np.arange(a, b + voxel / 2, voxel, np.float32) for a, b in zip(low, high)]
    return np.meshgrid(*axes, indexing="ij")


def wobble(x, y, z, scale, seed):
    """Ruído 3D barato, feito de senos girados."""
    rng = np.random.default_rng(seed)
    total = 0
    for k in range(5):
        d = rng.normal(size=3)
        d /= np.linalg.norm(d)
        total = total + np.sin((x * d[0] + y * d[1] + z * d[2]) * (1 + k * .55) / scale + rng.random() * 6.28) / (1 + k * .5)
    return total / 2.6


def box_bm(center, size, turn=0.0, tilt=0.0):
    return n.box(center, size, 0, 1, (tilt, 0, turn))


def trunk(path, radii, sides=8, seed=0):
    """Tubo por uma sequência de pontos."""
    rng = random.Random(seed)
    bm = bmesh.new()
    rings = []
    for i, (p, r) in enumerate(zip(path, radii)):
        p = Vector(p)
        ahead = Vector(path[min(i + 1, len(path) - 1)]) - Vector(path[max(i - 1, 0)])
        frame = ahead.to_track_quat("Z", "Y").to_matrix()
        rings.append([bm.verts.new(p + frame @ Vector((
            math.cos(2 * math.pi * k / sides) * r * rng.uniform(.9, 1.1),
            math.sin(2 * math.pi * k / sides) * r * rng.uniform(.9, 1.1), 0))) for k in range(sides)])
    for a, b in zip(rings, rings[1:]):
        for k in range(sides):
            m = (k + 1) % sides
            bm.faces.new((a[k], a[m], b[m], b[k]))
    bm.faces.new(rings[0][::-1])
    bm.faces.new(rings[-1])
    return bm


def blob(center, radius, seed, squash=.75):
    rng = random.Random(seed)
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=2, radius=1)
    for v in bm.verts:
        v.co = Vector((v.co.x, v.co.y, v.co.z * squash)) * radius * rng.uniform(.82, 1.12) + Vector(center)
    return bm


def crystal(center, height, radius, lean, turn):
    bm = bmesh.new()
    low = [bm.verts.new((math.cos(k * math.pi / 3) * radius, math.sin(k * math.pi / 3) * radius, -.3)) for k in range(6)]
    mid = [bm.verts.new((v.co.x * 1.1, v.co.y * 1.1, height * .72)) for v in low]
    top = bm.verts.new((0, 0, height))
    for k in range(6):
        m = (k + 1) % 6
        bm.faces.new((low[k], low[m], mid[m], mid[k]))
        bm.faces.new((mid[k], mid[m], top))
    bm.transform(Matrix.Translation(center) @ Matrix.Rotation(turn, 4, "Z") @ Matrix.Rotation(lean, 4, "X"))
    return bm


def bridge(a, b, width=1.6, step=.5):
    """Tábuas entre dois pontos, com uma barriga leve."""
    a, b = Vector(a), Vector(b)
    length = (b - a).length
    turn = math.atan2(b.y - a.y, b.x - a.x)
    count = max(int(length / step), 1)
    planks = []
    for i in range(count + 1):
        t = i / count
        p = a.lerp(b, t)
        p.z -= math.sin(t * math.pi) * length * .03
        planks.append(box_bm(p, (step * .92, width, .12), turn))
    return n.merge(planks)


def cliff_ring(x, y, z, radius, seed, height):
    """Paredão irregular em volta do mapa, com degraus de rocha."""
    angle = np.arctan2(y, x)
    edge = radius + 3.2 * np.sin(angle * 3 + seed) + 2.0 * np.sin(angle * 5 + seed * 2) + 1.1 * np.sin(angle * 9)
    ledge = .9 * np.sin(np.floor(z / 2.2) * 2.4 + seed) + z * .10
    return np.minimum(np.hypot(x, y) - edge - ledge, height + np.sin(angle * 4) * 1.5 - z)


# ---------- Mapas ----------

def canyon():
    x, y, z = coordinates((-34, -34, -3), (34, 34, 18), .5)
    ground = .35 * np.sin(x * .22) * np.cos(y * .19) + .2 * np.sin(x * .5 + y * .4)
    # Uma encosta leva da arena para o fundo do cânion.
    ground = ground + 2.6 / (1 + np.exp(-(y - 14) * .7)) - 1.4 / (1 + np.exp((y + 15) * .7))
    field = np.maximum(ground - z, cliff_ring(x, y, z, 26, 1.3, 13))
    step = .55 * np.sin(np.floor(z / 1.7) * 2.1)
    for cx, cy, rx, ry, top in (
            (-11, 7, 3.6, 5.2, 7.5), (10, 9, 4.6, 3.4, 5.5), (12, -8, 3.2, 5.0, 8.5), (-9, -11, 5.0, 3.2, 4.5),
            (0, 17, 2.4, 2.4, 9), (-19, -3, 2.6, 2.6, 6), (1.5, -20, 3.4, 2.6, 6.5)):
        body = (1 - np.sqrt(((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2)) * min(rx, ry) + step - z * .05
        field = np.maximum(field, np.minimum(body, top - z))
    # Arcos de pedra entre os morros.
    for (ax, ay), (bx, by), h, r in (((-11, 7), (0, 17), 6.2, 1.1), ((12, -8), (1.5, -20), 5.6, 1.0)):
        t = np.clip(((x - ax) * (bx - ax) + (y - ay) * (by - ay)) / ((bx - ax) ** 2 + (by - ay) ** 2), 0, 1)
        d = np.sqrt((x - ax - t * (bx - ax)) ** 2 + (y - ay - t * (by - ay)) ** 2 + (z - h - np.sin(t * np.pi) * 1.2) ** 2)
        field = np.maximum(field, r - d)
    # Túnel que atravessa o morro maior.
    field = np.minimum(field, np.hypot((y + 8) * .9, z - 1.6) - 1.7 + np.where(np.abs(x - 12) < 6, 0, 99))
    field = field + wobble(x, y, z, 1.6, 4) * .22
    split_by_slope(field_mesh(field, (-34, -34, -3), .5, 15000), "Areia", "Estratos")

    wood = [bridge((10, 9, 5.7), (12, -5, 8.4)), bridge((-9, -9.5, 4.7), (-18, -3.5, 6.1)), bridge((-9.5, 5, 7.4), (-9, -9, 4.7))]
    for cx, cy, h in ((4.5, 4.5, 2.4), (-4.5, -4, 1.8), (6, -15, 2.6)):
        wood.append(box_bm((cx, cy, h), (3, 3, .18), .3))
        for sx in (-1.2, 1.2):
            for sy in (-1.2, 1.2):
                wood.append(box_bm((cx + sx, cy + sy, h / 2 - .4), (.22, .22, h + .8), .3))
    rng = random.Random(8)
    for _ in range(16):
        a, r = rng.uniform(0, 6.28), rng.uniform(5, 21)
        s = rng.uniform(.6, 1.0)
        wood.append(box_bm((math.cos(a) * r, math.sin(a) * r, s / 2 - .1), (s, s, s), a))
    add("Mapa_Madeira", n.merge(wood), "Madeira", 1.6)

    cactus = []
    for k in range(14):
        a, r = rng.uniform(0, 6.28), rng.uniform(7, 22)
        p = Vector((math.cos(a) * r, math.sin(a) * r, -.4))
        h = rng.uniform(1.4, 2.6)
        cactus.append(trunk([p, p + Vector((0, 0, h * .6)), p + Vector((0, 0, h))], [.2, .24, .1], 7, k))
        side = Vector((math.cos(a), math.sin(a), 0))
        cactus.append(trunk([p + Vector((0, 0, h * .5)), p + side * .45 + Vector((0, 0, h * .55)),
                             p + side * .5 + Vector((0, 0, h * .85))], [.12, .13, .07], 6, k))
    add("Deco_Cactos", n.merge(cactus), "Folhas", 1.2)


CAVE_ROOMS = [((0, 0, 2.4), 7.0), ((15, 8, 1.2), 5.6), ((-14, 10, 4.0), 5.8), ((-15, -11, .4), 5.8), ((13, -13, 3.4), 6.0),
              ((0, 21, 3.0), 5.0), ((1, -21, 1.4), 5.0)]
CAVE_LINKS = [(0, 1), (0, 2), (0, 3), (0, 4), (1, 5), (2, 5), (3, 6), (4, 6), (1, 4), (2, 3)]


def caves():
    low, high, voxel = (-26, -31, -6), (26, 31, 13), .5
    x, y, z = coordinates(low, high, voxel)
    field = np.full(x.shape, 9.0, np.float32)

    def carve(value):
        nonlocal field
        # União suave: os túneis se abrem nas câmaras sem quina.
        k = 1.2
        h = np.clip(.5 + .5 * (field - value) / k, 0, 1)
        field = field * (1 - h) + value * h - k * h * (1 - h)
    for (cx, cy, cz), r in CAVE_ROOMS:
        carve(np.maximum(np.sqrt((x - cx) ** 2 + (y - cy) ** 2 + ((z - cz) * 1.25) ** 2) - r, cz - r * .42 - z))
    for a, b in CAVE_LINKS:
        (pa, ra), (pb, rb) = CAVE_ROOMS[a], CAVE_ROOMS[b]
        pa = np.array(pa) - (0, 0, ra * .42 - 1.5)
        pb = np.array(pb) - (0, 0, rb * .42 - 1.5)
        d = pb - pa
        t = np.clip(((x - pa[0]) * d[0] + (y - pa[1]) * d[1] + (z - pa[2]) * d[2]) / (d @ d), 0, 1)
        fz = pa[2] + t * d[2]
        carve(np.maximum(np.sqrt((x - pa[0] - t * d[0]) ** 2 + (y - pa[1] - t * d[1]) ** 2 + (z - fz) ** 2) - 2.0, fz - 1.5 - z))
    field = field + wobble(x, y, z, 1.3, 9) * .38
    # Colunas na câmara central.
    for cx, cy in ((4, 2.5), (-3.5, 4), (-2.5, -4.5)):
        field = np.maximum(field, 1.0 + .35 * np.abs(z - 2) - np.hypot(x - cx, y - cy))
    split_by_slope(field_mesh(field, low, voxel, 17000), "Terra", "Rocha", .7)

    rng = random.Random(4)
    blue, violet, wood, lamps = [], [], [], []
    for (cx, cy, cz), r in CAVE_ROOMS:
        floor = cz - r * .42
        for k in range(9):
            a = rng.uniform(0, 6.28)
            d = r * rng.uniform(.78, .95)
            p = Vector((cx + math.cos(a) * d, cy + math.sin(a) * d, floor + rng.uniform(-.2, 1.2)))
            group = blue if (k + int(cx)) % 2 else violet
            for _ in range(3):
                group.append(crystal(p + Vector((rng.uniform(-.4, .4), rng.uniform(-.4, .4), 0)),
                                     rng.uniform(.7, 2.0), rng.uniform(.1, .24), rng.uniform(.2, .8), a + math.pi / 2 + rng.uniform(-.5, .5)))
    for a, b in CAVE_LINKS:
        (pa, ra), (pb, rb) = CAVE_ROOMS[a], CAVE_ROOMS[b]
        low_a, low_b = Vector(pa) - Vector((0, 0, ra * .42)), Vector(pb) - Vector((0, 0, rb * .42))
        turn = math.atan2(low_b.y - low_a.y, low_b.x - low_a.x)
        p = low_a.lerp(low_b, ra / (ra + rb))
        side = Vector((-math.sin(turn), math.cos(turn), 0))
        for s in (-1, 1):
            wood.append(box_bm(p + side * s * 1.55 + Vector((0, 0, 1.3)), (.25, .25, 3.0), turn))
        wood.append(box_bm(p + Vector((0, 0, 2.75)), (.3, 3.7, .28), turn))
        lamps.append(blob(p + side * 1.3 + Vector((0, 0, 2.35)), .16, 1, 1.2))
    add("Deco_CristaisA", n.merge(blue), "BrilhoCristalAzul")
    add("Deco_CristaisB", n.merge(violet), "BrilhoCristalRoxo")
    add("Deco_Lampioes", n.merge(lamps), "BrilhoLampiao")
    add("Mapa_Madeira", n.merge(wood), "Madeira", 1.6)


def forest():
    x, y, z = coordinates((-32, -32, -3), (32, 32, 12), .5)
    ground = .5 * np.sin(x * .16 + 1) * np.cos(y * .18) + .18 * np.sin(x * .45 - y * .5) + .010 * np.maximum(np.hypot(x, y) - 14, 0) ** 2
    field = np.maximum(ground - z, cliff_ring(x, y, z, 25, 3.1, 8))
    for cx, cy, r in ((8, -3, 1.9), (-6, 12, 2.4), (17, 9, 2.1), (-16, -9, 2.3), (3, -15, 1.7)):
        field = np.maximum(field, r - np.sqrt((x - cx) ** 2 + (y - cy) ** 2 + ((z - .2) * 1.3) ** 2))
    field = field + wobble(x, y, z, 1.8, 14) * .16
    split_by_slope(field_mesh(field, (-32, -32, -3), .5, 12000), "Grama", "Rocha", .7)

    rng = random.Random(21)
    bark, leaves, wood = [], [], []
    trees = [(5, 5), (-7, 4), (-3, -8), (11, 3), (13, -8), (-13, 9), (1, 14), (-12, -4), (6, -13), (14, 14), (-8, 17),
             (-18, 1), (19, 1), (-7, -17), (17, -15), (-16, -15)]
    for k, (tx, ty) in enumerate(trees):
        r, h = rng.uniform(.7, 1.15), rng.uniform(9, 13)
        lean = Vector((rng.uniform(-.8, .8), rng.uniform(-.8, .8), 0))
        base = Vector((tx, ty, -1.2))
        path = [base, base + Vector((0, 0, 1.6)), base + lean * .4 + Vector((0, 0, h * .55)), base + lean + Vector((0, 0, h))]
        bark.append(trunk(path, [r * 1.7, r, r * .8, r * .45], 9, k))
        for b in range(4):
            a = b * 1.57 + rng.uniform(-.4, .4)
            start = path[1].lerp(path[3], .28 + b * .17)
            reach = Vector((math.cos(a), math.sin(a), .35)) * rng.uniform(2.4, 3.6)
            bark.append(trunk([start, start + reach * .55, start + reach + Vector((0, 0, .4))], [.34, .25, .12], 6, k * 9 + b))
            leaves.append(blob(start + reach + Vector((0, 0, .8)), rng.uniform(1.2, 1.8), k * 9 + b))
        leaves.append(blob(path[3] + Vector((0, 0, .6)), rng.uniform(2.6, 3.4), k))
    add("Mapa_Casca", n.merge(bark), "Casca", 2.2)
    add("Deco_Copas", n.merge(leaves), "Folhas", 3)

    # Casa na árvore em volta de um tronco largo, com rampa e pontes.
    cx, cy, h = -7, 4, 4.2
    wood.append(box_bm((cx, cy, h), (7, 7, .2)))
    for sx in (-1, 1):
        for sy in (-1, 1):
            wood.append(box_bm((cx + sx * 3.2, cy + sy * 3.2, h / 2 - .6), (.3, .3, h + 1.2)))
            wood.append(box_bm((cx + sx * 3.2, cy + sy * 3.2, h + 1.6), (.22, .22, 3.2)))
    for sx, sy, w, d in ((0, 3.4, 7, .15), (-3.4, 0, .15, 7)):
        wood.append(box_bm((cx + sx, cy + sy, h + .7), (w, d, 1.2)))
    roof = box_bm((0, 0, 0), (4.6, 8, .18))
    roof.transform(Matrix.Translation((cx - 1.9, cy, h + 4.0)) @ Matrix.Rotation(-.5, 4, "Y"))
    wood.append(roof)
    roof = box_bm((0, 0, 0), (4.6, 8, .18))
    roof.transform(Matrix.Translation((cx + 1.9, cy, h + 4.0)) @ Matrix.Rotation(.5, 4, "Y"))
    wood.append(roof)
    wood.append(bridge((cx + 3.2, cy - 2.4, h), (2.5, -5, -.1), 1.8))
    wood.append(bridge((cx + 3, cy + 2, h), (5, 5, 4.6), 1.5))
    wood.append(bridge((5, 5, 4.6), (11, 3, 5.6), 1.5))
    wood.append(bridge((cx, cy + 3.4, h), (1, 14, 5.2), 1.5))
    for tx, ty, th in ((5, 5, 4.6), (11, 3, 5.6), (1, 14, 5.2), (13, -8, 3.4)):
        wood.append(box_bm((tx, ty, th), (4, 4, .2), .4))
    wood.append(bridge((13, -6.5, 3.4), (11, 3, 5.6), 1.4))
    add("Mapa_Madeira", n.merge(wood), "Madeira", 1.6)

    apples = [blob((tx + rng.uniform(-3, 3), ty + rng.uniform(-3, 3), rng.uniform(5, 8)), .2, k, .95)
              for k, (tx, ty) in enumerate(trees)]
    add("Deco_Macas", n.merge(apples), "Maca")


# ---------- Gorila ----------

def limb(top, bottom, radii, seed):
    top, bottom = Vector(top), Vector(bottom)
    count = len(radii)
    return trunk([top.lerp(bottom, k / (count - 1)) for k in range(count)], radii, 10, seed)


def ellipsoid(center, size, subdivisions=3):
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=subdivisions, radius=1)
    bm.transform(Matrix.Translation(center) @ Matrix.Diagonal((*size, 1)))
    return bm


def soft(shapes, target, blend=.05):
    """Funde elipsoides (centro, raios) em uma forma só, sem emendas."""
    centers, sizes = np.array([s[0] for s in shapes]), np.array([s[1] for s in shapes])
    low, high = (centers - sizes).min(0) - .06, (centers + sizes).max(0) + .06
    x, y, z = coordinates(low, high, .018)
    field = np.full(x.shape, -9.0, np.float32)
    for (cx, cy, cz), (rx, ry, rz) in shapes:
        k0 = np.sqrt(((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 + ((z - cz) / rz) ** 2)
        k1 = np.sqrt(((x - cx) / rx ** 2) ** 2 + ((y - cy) / ry ** 2) ** 2 + ((z - cz) / rz ** 2) ** 2)
        value = -k0 * (k0 - 1) / np.maximum(k1, 1e-6)
        h = np.clip(.5 + .5 * (value - field) / blend, 0, 1)
        field = field * (1 - h) + value * h + blend * h * (1 - h)
    return field_mesh(field, low, .018, target)


def player():
    """Frente = +Y. Origem no meio do peito. Cada peça gira no próprio pivô."""
    def part(name, pieces, pivot):
        root = n.empty(name, None, pivot)
        for mat, meshes in pieces.items():
            obj = add(f"{name}_{mat}", n.merge(meshes), mat, .5, pivot, smooth=True)
            obj.parent = root
            obj.location = (0, 0, 0)
    part("Torso", {
        "Pelo": [soft([((0, -.02, .05), (.25, .19, .2)), ((0, -.02, -.17), (.175, .155, .2)), ((-.2, -.02, .13), (.12, .12, .11)),
                       ((.2, -.02, .13), (.12, .12, .11)), ((0, -.09, .12), (.2, .13, .15))], 700, .09)],
        "Pele": [soft([((-.085, .125, .06), (.12, .078, .095)), ((.085, .125, .06), (.12, .078, .095)),
                       ((0, .1, -.12), (.12, .075, .13))], 320, .05)],
    }, (0, 0, 0))
    part("Cabeca", {
        "Pelo": [soft([((0, -.01, .37), (.15, .155, .16)), ((0, -.05, .49), (.075, .12, .1)), ((0, -.03, .24), (.15, .13, .1)),
                       ((-.12, .03, .32), (.05, .07, .09)), ((.12, .03, .32), (.05, .07, .09))], 620, .07)],
        "Pele": [soft([((0, .1, .4), (.105, .07, .07)), ((0, .135, .315), (.085, .085, .06)),
                       ((0, .13, .452), (.1, .042, .024)), ((0, .155, .36), (.035, .04, .03))], 460, .03),
                 ellipsoid((-.155, 0, .39), (.03, .025, .042), 2), ellipsoid((.155, 0, .39), (.03, .025, .042), 2)],
        "BrilhoOlho": [ellipsoid((s * .043, .155, .408), (.03, .022, .03), 2) for s in (-1, 1)],
        "Pupila": [ellipsoid((s * .040, .172, .408), (.015, .009, .017), 2) for s in (-1, 1)]
        + [ellipsoid((s * .019, .195, .355), (.010, .008, .008), 1) for s in (-1, 1)]
        + [ellipsoid((0, .209, .298), (.045, .008, .005), 2)],
        "Casca": [limb((0, -.05, .56), (.015, -.05, .67), [.013, .009, .014], 1)],
        "FolhaMaca": [ellipsoid((.062, -.05, .65), (.06, .032, .009), 2)],
    }, (0, 0, .22))
    for side, letter in ((-1, "E"), (1, "D")):
        shoulder, elbow, wrist = (side * .27, 0, .13), (side * .3, -.01, -.2), (side * .3, .01, -.53)
        part(f"Braco{letter}", {"Pelo": [soft([(shoulder, (.115, .115, .11)), ((side * .285, 0, -.03), (.095, .1, .16)),
                                               (elbow, (.078, .078, .08))], 360)]}, shoulder)
        part(f"Antebraco{letter}", {"Pelo": [soft([(elbow, (.078, .078, .08)), ((side * .3, 0, -.34), (.098, .1, .15)),
                                                   (wrist, (.062, .062, .06))], 360)]}, elbow)
        w = Vector(wrist)
        fingers = [limb(w + Vector((side * (-.036 + k * .024), .035, -.09)), w + Vector((side * (-.042 + k * .028), .07, -.18)),
                        [.018, .017, .012], k) for k in range(4)]
        fingers.append(limb(w + Vector((-side * .05, .02, -.04)), w + Vector((-side * .085, .07, -.1)), [.02, .018, .013], 7))
        part(f"Mao{letter}", {"Pele": [ellipsoid(w + Vector((0, .012, -.05)), (.062, .045, .07)), *fingers]}, wrist)
    # O app troca o pelo por este material quando o jogador é pego.
    sample = bmesh.new()
    bmesh.ops.create_cube(sample, size=.01)
    add("AmostraLava", sample, "BrilhoLava")


BUILDERS = {"jogador": (player, "GorilaJogador"), "canyon": (canyon, "GorilaCanyon"),
            "cavernas": (caves, "GorilaCavernas"), "floresta": (forest, "GorilaFloresta")}

if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:]
    for key in BUILDERS if args[0] == "todos" else [args[0]]:
        n.reset()
        build, name = BUILDERS[key]
        build()
        n.export_usdz(f"Games/{name}.usdz")
