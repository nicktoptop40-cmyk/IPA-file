"""Plantas, pedras, relevo e materiais físicos usados pelos cenários 360°."""
import math
import random

import bmesh
import bpy
import numpy as np
from mathutils import Euler, Matrix, Vector, noise

TAU = 2 * math.pi


# MARK: Objetos

def link(obj, near=True):
    """`near`: a malha também vai para o app, para dar profundidade real perto do usuário."""
    bpy.context.scene.collection.objects.link(obj)
    obj["perto"] = near
    return obj


def obj_from(name, verts, faces, mat, near=True, smooth=True, location=(0, 0, 0), rotation=(0, 0, 0), scale=1.0):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata([tuple(v) for v in verts], [], faces)
    mesh.materials.append(mat)
    if smooth:
        mesh.shade_smooth()
    mesh.update()
    obj = link(bpy.data.objects.new(name, mesh), near)
    obj.location, obj.rotation_euler = location, rotation
    obj.scale = (scale,) * 3 if isinstance(scale, (int, float)) else scale
    return obj


def obj_bm(name, bm, mat, near=True, smooth=True, angle=38, **place):
    mesh = bpy.data.meshes.new(name)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(mat)
    if smooth:
        mesh.shade_smooth()
        mesh.set_sharp_from_angle(angle=math.radians(angle))
    obj = link(bpy.data.objects.new(name, mesh), near)
    for key, value in place.items():
        setattr(obj, key, value)
    return obj


def copy(obj, location, rotation=(0, 0, 0), scale=1.0, near=None):
    twin = bpy.data.objects.new(obj.name, obj.data)
    link(twin, obj["perto"] if near is None else near)
    twin.location, twin.rotation_euler, twin.scale = location, rotation, (scale,) * 3
    return twin


def block(name, center, size, mat, bevel=.02, near=True, rotation=(0, 0, 0), segments=2):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1)
    bm.transform(Matrix.Diagonal((*size, 1)))
    if bevel:
        bmesh.ops.bevel(bm, geom=bm.edges[:], offset=bevel, segments=segments, profile=.5, affect="EDGES")
    return obj_bm(name, bm, mat, near, location=center, rotation_euler=rotation)


def tube(name, points, radii, mat, sides=10, near=True):
    """Tubo ao longo de pontos, com a grossura de cada um."""
    points = [Vector(p) for p in points]
    verts, faces = [], []
    for i, p in enumerate(points):
        axis = (points[min(i + 1, len(points) - 1)] - points[max(i - 1, 0)]).normalized()
        u = axis.cross(Vector((0, 0, 1)) if abs(axis.z) < .95 else Vector((1, 0, 0))).normalized()
        v = axis.cross(u)
        for k in range(sides):
            t = TAU * k / sides
            verts.append(p + (u * math.cos(t) + v * math.sin(t)) * radii[i])
    for i in range(len(points) - 1):
        for k in range(sides):
            m = (k + 1) % sides
            faces.append((i * sides + k, i * sides + m, (i + 1) * sides + m, (i + 1) * sides + k))
    faces += [tuple(range(sides))[::-1], tuple(range(len(verts) - sides, len(verts)))]
    return obj_from(name, verts, faces, mat, near)


def lathe(name, profile, mat, sides=48, near=True, **place):
    verts, faces = [], []
    for r, z in profile:
        verts += [(r * math.cos(TAU * k / sides), r * math.sin(TAU * k / sides), z) for k in range(sides)]
    for i in range(len(profile) - 1):
        for k in range(sides):
            m = (k + 1) % sides
            faces.append((i * sides + k, i * sides + m, (i + 1) * sides + m, (i + 1) * sides + k))
    return obj_from(name, verts, faces, mat, near, **place)


# MARK: Materiais

def nodes_of(name):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    tree = mat.node_tree
    return mat, tree, next(x for x in tree.nodes if x.type == "BSDF_PRINCIPLED")


def noise_node(tree, scale, detail=6, rough=.6, stretch=None, space="Object"):
    place = tree.nodes.new("ShaderNodeTexCoord").outputs[space]
    if stretch:
        mapping = tree.nodes.new("ShaderNodeMapping")
        mapping.inputs["Scale"].default_value = stretch
        tree.links.new(place, mapping.inputs["Vector"])
        place = mapping.outputs[0]
    node = tree.nodes.new("ShaderNodeTexNoise")
    node.inputs["Scale"].default_value, node.inputs["Detail"].default_value = scale, detail
    node.inputs["Roughness"].default_value = rough
    tree.links.new(place, node.inputs["Vector"])
    return node


def ramp(tree, source, stops):
    node = tree.nodes.new("ShaderNodeValToRGB")
    ramp_ = node.color_ramp
    while len(ramp_.elements) < len(stops):
        ramp_.elements.new(.5)
    for element, (at, color) in zip(ramp_.elements, stops):
        element.position, element.color = at, (*color, 1)
    tree.links.new(source, node.inputs[0])
    return node


def surface(name, colors, rough=.8, scale=3.0, bump=.4, depth=.02, bump_scale=None, metal=0.0, detail=8, stretch=None, space="Object",
            vary=0.0, coat=0.0):
    """Cor manchada por ruído, relevo fino e, com `vary`, um tom por objeto."""
    mat, tree, shader = nodes_of(name)
    cloud = noise_node(tree, scale, detail, stretch=stretch, space=space)
    spots = [(.28 + .44 * i / max(len(colors) - 1, 1), c) for i, c in enumerate(colors)]
    color = ramp(tree, cloud.outputs[0], spots).outputs[0]
    if vary:
        info = tree.nodes.new("ShaderNodeObjectInfo")
        tone = tree.nodes.new("ShaderNodeHueSaturation")
        span = tree.nodes.new("ShaderNodeMapRange")
        span.inputs[3].default_value, span.inputs[4].default_value = 1 - vary, 1 + vary
        tree.links.new(info.outputs["Random"], span.inputs[0])
        tree.links.new(span.outputs[0], tone.inputs["Value"])
        tree.links.new(color, tone.inputs["Color"])
        color = tone.outputs[0]
    tree.links.new(color, shader.inputs["Base Color"])
    shader.inputs["Roughness"].default_value, shader.inputs["Metallic"].default_value = rough, metal
    shader.inputs["Coat Weight"].default_value = coat
    if bump:
        fine = noise_node(tree, bump_scale or scale * 5, 10, .65, stretch, space)
        node = tree.nodes.new("ShaderNodeBump")
        node.inputs["Strength"].default_value, node.inputs["Distance"].default_value = bump, depth
        tree.links.new(fine.outputs[0], node.inputs["Height"])
        tree.links.new(node.outputs[0], shader.inputs["Normal"])
    return mat


def leaf(name, dark, light, glow=.45, rough=.42):
    """Folha que deixa passar a luz de trás, com nervuras e tom próprio por planta."""
    mat, tree, shader = nodes_of(name)
    info = tree.nodes.new("ShaderNodeObjectInfo")
    cloud = noise_node(tree, 2.2, 4, space="Object")
    add = tree.nodes.new("ShaderNodeMath")
    add.operation = "MULTIPLY_ADD"
    add.inputs[1].default_value, add.inputs[2].default_value = .35, 0
    tree.links.new(info.outputs["Random"], add.inputs[0])
    tree.links.new(cloud.outputs[0], add.inputs[2])
    color = ramp(tree, add.outputs[0], [(.35, dark), (.95, light)]).outputs[0]
    tree.links.new(color, shader.inputs["Base Color"])
    shader.inputs["Roughness"].default_value = rough
    through = tree.nodes.new("ShaderNodeBsdfTranslucent")
    warm = tree.nodes.new("ShaderNodeHueSaturation")
    warm.inputs["Value"].default_value, warm.inputs["Saturation"].default_value, warm.inputs["Hue"].default_value = 2.2, 1.1, .48
    tree.links.new(color, warm.inputs["Color"])
    tree.links.new(warm.outputs[0], through.inputs["Color"])
    mix = tree.nodes.new("ShaderNodeMixShader")
    mix.inputs[0].default_value = glow
    tree.links.new(shader.outputs[0], mix.inputs[1])
    tree.links.new(through.outputs[0], mix.inputs[2])
    tree.links.new(mix.outputs[0], next(x for x in tree.nodes if x.type == "OUTPUT_MATERIAL").inputs[0])
    return mat


def emit(name, color, strength):
    mat, tree, shader = nodes_of(name)
    shader.inputs["Base Color"].default_value = (*color, 1)
    shader.inputs["Emission Color"].default_value = (*color, 1)
    shader.inputs["Emission Strength"].default_value = strength
    return mat


def water(name, color, wave=14.0, strength=.12, rough=.03):
    mat, tree, shader = nodes_of(name)
    shader.inputs["Base Color"].default_value = (*color, 1)
    shader.inputs["Roughness"].default_value = rough
    shader.inputs["IOR"].default_value = 1.33
    cloud = noise_node(tree, wave, 4, stretch=(1, .45, 1))
    bump = tree.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value, bump.inputs["Distance"].default_value = strength, .05
    tree.links.new(cloud.outputs[0], bump.inputs["Height"])
    tree.links.new(bump.outputs[0], shader.inputs["Normal"])
    return mat


# MARK: Plantas

def blade(length, width, bend, steps, fold=.25, wave=0.0, tip=.02, rng=random, base=.12):
    """Folha única que nasce em +Y e cai. Três colunas: borda, nervura, borda."""
    verts, faces = [], []
    y = z = 0.0
    angle = bend[0]
    for i in range(steps + 1):
        u = i / steps
        half = width * max(math.sin(math.pi * (base + (1 - base) * u) ** .8), 0) + tip * width * (1 - u)
        lift = fold * half
        for side in (-1, 0, 1):
            ripple = wave * math.sin(u * 17 + side) * half if side else 0
            verts.append((side * half, y, z + (lift + ripple if side else 0)))
        angle += (bend[1] - bend[0]) / steps
        y += math.cos(angle) * length / steps
        z += math.sin(angle) * length / steps
    for i in range(steps):
        a = i * 3
        faces += [(a, a + 1, a + 4, a + 3), (a + 1, a + 2, a + 5, a + 4)]
    return verts, faces


def gather(parts):
    """Junta listas de (vértices, faces, matriz) em uma malha."""
    verts, faces = [], []
    for v, f, m in parts:
        shift = len(verts)
        verts += [m @ Vector(p) for p in v]
        faces += [tuple(i + shift for i in face) for face in f]
    return verts, faces


def frond(length, seed, leaflets=34, droop=(.75, -.9), width=.022):
    """Folha de palmeira: nervura central e folíolos que caem dos dois lados."""
    rng = random.Random(seed)
    parts, spine, y, z, angle = [], [], 0.0, 0.0, droop[0]
    steps = leaflets
    for i in range(steps + 1):
        spine.append((Vector((0, y, z)), angle))
        angle += (droop[1] - droop[0]) / steps
        y += math.cos(angle) * length / steps
        z += math.sin(angle) * length / steps
    for i in range(3, steps + 1):
        u = i / steps
        point, pitch = spine[i]
        size = length * .36 * math.sin(math.pi * (.16 + .80 * u) ** .9) + .06
        for side in (-1, 1):
            v, f = blade(size * rng.uniform(.9, 1.1), width, (.15, -.95 - rng.random() * .4), 3, .5, base=.3)
            turn = Matrix.Rotation(-side * (1.18 - .62 * u), 4, "Z")
            roll = Matrix.Rotation(side * rng.uniform(.1, .4), 4, "Y")
            parts.append((v, f, Matrix.Translation(point) @ Matrix.Rotation(pitch, 4, "X") @ turn @ roll))
    for (a, _), (b, _) in zip(spine, spine[1:]):
        r = .014 * (1 - a.y / max(length, .1) * .6)
        parts.append(([(-r, a.y, a.z), (r, a.y, a.z), (r * .9, b.y, b.z), (-r * .9, b.y, b.z)], [(0, 1, 2, 3)], Matrix.Identity(4)))
    return gather(parts)


def palm(location, height, mats, seed=0, fronds=17, length=2.6, lean=.5, near=True, heading=0.0):
    """Palmeira com tronco anelado, copa em três andares e cocos."""
    rng = random.Random(seed)
    bark, green, dry = mats
    base = Vector(location)
    way = Vector((math.cos(heading), math.sin(heading), 0))
    points, radii = [], []
    steps = int(height * 11)
    for i in range(steps + 1):
        u = i / steps
        points.append(base + Vector((0, 0, height * u)) + way * lean * u ** 2)
        radii.append((.16 - .065 * u + .10 * math.exp(-u * 14)) * (1.10 if i % 2 else .95))
    tube("PalmTrunk", points, radii, bark, 14, near)
    top = points[-1]
    shapes = [obj_from("Frond", *frond(length, seed * 7 + k, droop=d), green, near) for k, d in
              enumerate([(1.1, -.55), (.75, -.95), (.35, -1.25)])]
    for k in range(fronds):
        tier = k * 3 // fronds
        angle = k * 2.399 + rng.uniform(-.2, .2)
        place = top + Vector((0, 0, .05 - tier * .05))
        twin = copy(shapes[tier], place, (rng.uniform(-.12, .12), rng.uniform(-.1, .1), angle), rng.uniform(.85, 1.12))
        if k == fronds - 1:
            twin.data = twin.data.copy()
            twin.data.materials[0] = dry
    for shape in shapes:
        bpy.data.objects.remove(shape)
    for k in range(5):
        t = k * 1.26
        bm = bmesh.new()
        bmesh.ops.create_icosphere(bm, subdivisions=2, radius=.085)
        obj_bm("Coconut", bm, bark, near, location=top + Vector((math.cos(t) * .14, math.sin(t) * .14, -.14)))


def banana(location, mat, stem, seed=0, leaves=8, size=1.5, near=True):
    """Bananeira: folhas largas, dobradas na nervura e de borda ondulada."""
    rng = random.Random(seed)
    base = Vector(location)
    tube("BananaStem", [base, base + Vector((0, 0, size * .35)), base + Vector((0, 0, size * .55))], [.07, .055, .03], stem, 10, near)
    for k in range(leaves):
        length = size * rng.uniform(.75, 1.15)
        verts, faces = blade(length, length * .17, (rng.uniform(.95, 1.35), rng.uniform(-.9, -.1)), 16, .35, .10, rng=rng, base=.05)
        obj_from("BananaLeaf", verts, faces, mat, near, location=base + Vector((0, 0, size * (.3 + .03 * k))),
                 rotation=(0, rng.uniform(-.25, .25), k * 2.399 + rng.uniform(-.3, .3)))


def fern(location, mat, seed=0, fronds=14, size=.6, near=True):
    rng = random.Random(seed)
    shape = obj_from("Fern", *frond(size, seed, 16, (1.05, -.65), .016), mat, near)
    for k in range(fronds):
        copy(shape, location, (rng.uniform(-.25, .2), 0, k * 2.399 + rng.uniform(-.2, .2)), rng.uniform(.7, 1.15))
    bpy.data.objects.remove(shape)


def tuft(location, mat, seed=0, blades=40, size=.35, near=True, spread=.10):
    """Moita de capim em uma só malha."""
    rng = random.Random(seed)
    parts = []
    for _ in range(blades):
        v, f = blade(size * rng.uniform(.6, 1.2), .006, (1.5 - rng.random() * .3, rng.uniform(.0, 1.0)), 4, .2, base=.35)
        shift = Matrix.Translation((rng.gauss(0, spread), rng.gauss(0, spread), 0))
        parts.append((v, f, shift @ Matrix.Rotation(rng.uniform(0, TAU), 4, "Z")))
    return obj_from("Grass", *gather(parts), mat, near, location=location)


def rock(location, size, mat, seed=0, near=True, detail=4, squash=.7):
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=detail, radius=1)
    shift = Vector((seed * 3.1, seed * 1.7, seed * .9))
    for v in bm.verts:
        p = v.co.copy()
        crack = noise.multi_fractal(p * .9 + shift, 1.0, 2.1, 5) * .22
        cell = noise.voronoi(p * 1.3 + shift)[0][0]
        v.co = p * (.72 + crack + cell * .32)
        v.co.z *= squash
    return obj_bm("Rock", bm, mat, near, angle=50, location=location, rotation_euler=(0, 0, seed * 1.3), scale=(size,) * 3)


def pine(name, height, green, bark, snow=None, seed=0, near=True, tiers=15, detail=11):
    """Pinheiro: galhos caídos com agulhas em leque e neve por cima."""
    rng = random.Random(seed)
    needles, white = [], []
    for tier in range(tiers):
        u = tier / (tiers - 1)
        z = height * (.10 + .87 * u)
        reach = height * .27 * (1 - u) ** .85 + .05
        count = max(int(detail * (1 - u * .6)), 4)
        for k in range(count):
            turn = Matrix.Translation((0, 0, z + rng.uniform(-.03, .03) * height)) @ Matrix.Rotation(k * TAU / count + tier * .7 + rng.uniform(-.2, .2), 4, "Z")
            size = reach * rng.uniform(.8, 1.12)
            steps = 7
            for s in range(steps):
                f0 = s / steps
                y = size * f0
                drop = -size * .42 * f0 ** 1.5
                width = size * .36 * (1 - f0) + .03
                for side in (-1, 0, 1):
                    v, f = blade(width * (1.1 if side else .9), width * .20, (-.25, -.75), 2, -.25, base=.35)
                    m = turn @ Matrix.Translation((0, y, drop)) @ Matrix.Rotation(side * .95, 4, "Z")
                    needles.append((v, f, m))
                    if snow and rng.random() < .75:
                        white.append((v, f, m @ Matrix.Translation((0, 0, .012 * height / 4 + .012)) @ Matrix.Diagonal((.82, .84, 1, 1))))
    trunk = tube(name + "Trunk", [(0, 0, 0), (0, 0, height * .5), (0, 0, height * .97)], [height * .022, height * .014, .01], bark, 8, near)
    result = [trunk, obj_from(name, *gather(needles), green, near, smooth=False)]
    if white:
        result.append(obj_from(name + "Snow", *gather(white), snow, near, smooth=False))
    return result


def scatter(group, location, turn, scale, near=None):
    for item in group:
        copy(item, location, (0, 0, turn), scale, near)


# MARK: Relevo

def terrain(name, size, steps, height, mat, center=(0, 0), near=False):
    """Grade deslocada por `height(x, y)`, em metros."""
    xs = np.linspace(-size / 2, size / 2, steps + 1)
    verts = [(x + center[0], y + center[1], height(x + center[0], y + center[1])) for y in xs for x in xs]
    row = steps + 1
    faces = [(j * row + i, j * row + i + 1, (j + 1) * row + i + 1, (j + 1) * row + i) for j in range(steps) for i in range(steps)]
    return obj_from(name, verts, faces, mat, near)


def ring_terrain(name, inner, outer, rings, sides, height, mat, near=False, arc=(0, TAU)):
    """Anel em volta do usuário, mais detalhado perto. `height(x, y)` em metros."""
    verts, faces = [], []
    full = abs(arc[1] - arc[0] - TAU) < .001
    columns = sides if full else sides + 1
    for j in range(rings + 1):
        r = inner * (outer / inner) ** (j / rings)
        for i in range(columns):
            t = arc[0] + (arc[1] - arc[0]) * i / sides
            x, y = r * math.cos(t), r * math.sin(t)
            verts.append((x, y, height(x, y)))
    for j in range(rings):
        for i in range(sides):
            m = (i + 1) % columns
            faces.append((j * columns + i, j * columns + m, (j + 1) * columns + m, (j + 1) * columns + i))
    return obj_from(name, verts, faces, mat, near)


def ridged(x, y, scale, octaves=6, seed=0.0):
    return noise.ridged_multi_fractal(Vector((x * scale + seed, y * scale - seed, seed * .37)), .95, 2.1, octaves, 1.0, 2.0)


def fbm(x, y, scale, octaves=5, seed=0.0):
    return noise.fractal(Vector((x * scale + seed, y * scale + seed * .5, seed)), 1.0, 2.0, octaves)
