"""Modela e exporta interface, ambientes e peças dos jogos.

Uso: blender --background --factory-startup --python build_world.py

Metros, frente = +Y no Blender (vira -Z no iOS), chão em Z = 0.
Peças estáticas são unidas por material para reduzir as chamadas de desenho.
"""
import math
import random
import sys
from collections import defaultdict
from pathlib import Path

import bmesh
from mathutils import Matrix, Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import neon_lib as n


class Parts:
    """Acumula malhas e gera um objeto por material."""

    def __init__(self, name):
        self.name, self.groups = name, defaultdict(list)

    def add(self, mat, bm):
        self.groups[mat].append(bm)

    def finish(self, parent=None, location=(0, 0, 0)):
        root = n.empty(self.name, parent, location)
        for mat, meshes in self.groups.items():
            n.add_mesh(f"{self.name}_{mat}", n.merge(meshes), mat, root)
        return root


def turned(bm, matrix):
    bm.transform(matrix)
    return bm


def slab(width, height, depth, radius, z=0.0, y=0.0):
    """Placa vertical de cantos redondos, de frente para -Y."""
    bm = bmesh.new()
    outline = []
    for cx, cz, start in ((1, 1, 0), (-1, 1, 90), (-1, -1, 180), (1, -1, 270)):
        for k in range(7):
            a = math.radians(start + 15 * k)
            outline.append((cx * (width / 2 - radius) + radius * math.cos(a),
                            z + cz * (height / 2 - radius) + radius * math.sin(a)))
    front = [bm.verts.new((px, y - depth / 2, pz)) for px, pz in outline]
    back = [bm.verts.new((px, y + depth / 2, pz)) for px, pz in outline]
    bm.faces.new(front)
    bm.faces.new(back)
    for i in range(len(front)):
        j = (i + 1) % len(front)
        bm.faces.new((front[i], front[j], back[j], back[i]))
    return bm


def frame(width, height, thickness, radius, depth, z=0.0, y=0.0):
    """Moldura fina que acompanha uma `slab`."""
    def loop(inset):
        pts, r = [], max(radius - inset, .001)
        for cx, cz, start in ((1, 1, 0), (-1, 1, 90), (-1, -1, 180), (1, -1, 270)):
            for k in range(7):
                a = math.radians(start + 15 * k)
                pts.append((cx * (width / 2 - inset - r) + r * math.cos(a), z + cz * (height / 2 - inset - r) + r * math.sin(a)))
        return pts
    bm = bmesh.new()
    rings = [[bm.verts.new((px, py, pz)) for px, pz in loop(inset)]
             for inset, py in ((0, y - depth / 2), (thickness, y - depth / 2), (thickness, y + depth / 2), (0, y + depth / 2))]
    for r in range(4):
        a, b = rings[r], rings[(r + 1) % 4]
        for i in range(len(a)):
            j = (i + 1) % len(a)
            bm.faces.new((a[i], a[j], b[j], b[i]))
    return bm


def tube(center, radius, thick, height=None, major=64, minor=8):
    return n.band(center, radius, radius, height or thick, thick, 0, major, minor)


def disc(center, radius, height, sides=48, bevel=.12):
    x, y, z = center
    edge = height * bevel
    return n.loft([((x, y, z), radius, radius, 0, 2), ((x, y, z + height - edge), radius, radius, 0, 2),
                   ((x, y, z + height), radius - edge, radius - edge, 0, 2)], sides)


# ---------- Interface ----------

def holo_panel(location=(0, 0, 0)):
    p = Parts("HoloPanel")
    p.add("ShellWhite", slab(1.6, .9, .02, .09, y=.012))
    p.add("NeonCyan", frame(1.62, .92, .012, .1, .03))
    p.add("NeonViolet", n.box((0, -.004, -.53), (.5, .012, .012), .005))
    return p.finish(location=location)


def system_bar(location=(0, 0, 0)):
    p = Parts("SystemBar")
    p.add("ShellWhite", slab(1.5, .16, .02, .078, y=.012))
    p.add("NeonViolet", frame(1.515, .175, .008, .086, .028))
    return p.finish(location=location)


def icons(spacing=.4):
    root = n.empty("Icons")
    apps = Parts("IconApps")
    for i, (cx, cz) in enumerate(((-1, 1), (1, 1), (-1, -1), (1, -1))):
        apps.add("NeonCyan" if i in (0, 3) else "NeonViolet", slab(.1, .1, .035, .025, z=cz * .065))
        turned(apps.groups["NeonCyan" if i in (0, 3) else "NeonViolet"][-1], Matrix.Translation((cx * .065, 0, 0)))
    games = Parts("IconGames")
    games.add("ShellWhite", slab(.26, .15, .05, .07))
    games.add("NeonCyan", n.box((-.065, -.03, 0), (.06, .014, .018), .004))
    games.add("NeonCyan", n.box((-.065, -.03, 0), (.018, .014, .06), .004))
    for cx, cz in ((.05, -.018), (.085, .018)):
        games.add("NeonViolet", turned(disc((0, 0, 0), .014, .016, 16), Matrix.Translation((cx, -.022, cz)) @ Matrix.Rotation(math.pi / 2, 4, "X")))
    vr = Parts("IconVR")
    vr.add("ShellWhite", slab(.28, .16, .09, .05))
    for cx, mat in ((-.065, "NeonCyan"), (.065, "NeonViolet")):
        turn = Matrix.Translation((cx, -.046, 0)) @ Matrix.Rotation(math.pi / 2, 4, "X")
        vr.add("ShellBlack", turned(disc((0, 0, 0), .044, .008, 32), turn))
        vr.add(mat, turned(tube((0, 0, .004), .046, .005, major=32, minor=6), turn))
    settings = Parts("IconSettings")
    for i, (cz, knob) in enumerate(((.06, .05), (0, -.05), (-.06, .02))):
        settings.add("ShellWhite", n.box((0, 0, cz), (.24, .018, .014), .006))
        settings.add("NeonCyan" if i % 2 == 0 else "NeonViolet",
                     turned(disc((0, 0, -.018), .026, .036, 24), Matrix.Translation((knob, 0, cz)) @ Matrix.Rotation(math.pi / 2, 4, "X")))
    for i, part in enumerate((apps, games, vr, settings)):
        part.finish(root, ((i - 1.5) * spacing, 0, 0))
    return root


# ---------- Ambientes ----------

def home_environment():
    p = Parts("HomeEnvironment")
    p.add("ShellWhite", disc((0, 0, -.3), 5, .3, 72))
    p.add("DeepNavy", disc((0, 0, 0), 2.2, .02, 64))
    for r, mat in ((2.2, "NeonCyan"), (3.6, "NeonWhite"), (4.9, "NeonViolet")):
        p.add(mat, tube((0, 0, .012), r, .018, major=96, minor=6))
    for i in range(12):
        a = 2 * math.pi * (i + .5) / 12
        turn = Matrix.Rotation(a, 4, "Z")
        lean = Matrix.Translation((0, 4.6, 0)) @ Matrix.Rotation(-.16, 4, "X")
        height = 3.4 if i % 2 else 2.6
        p.add("ShellWhite", turned(n.box((0, 0, height / 2), (.34, .16, height), .05), turn @ lean))
        p.add("NeonCyan" if i % 2 else "NeonViolet", turned(n.box((0, -.085, height / 2), (.03, .02, height * .82), .006, 1), turn @ lean))
    p.add("ShellWhite", tube((0, 0, 3.9), 5.3, .1, .16, 72, 8))
    p.add("NeonCyan", tube((0, 0, 3.74), 5.25, .025, major=72, minor=6))
    rng = random.Random(4)
    for i in range(26):
        a = 2 * math.pi * i / 26 + rng.uniform(-.08, .08)
        d, h, w = rng.uniform(26, 48), rng.uniform(6, 24), rng.uniform(2, 4.5)
        cx, cy = d * math.sin(a), d * math.cos(a)
        p.add("ShellWhite", n.box((cx, cy, h / 2 - 9), (w, w, h), .15, 1, (0, 0, -a)))
        p.add(rng.choice(("NeonCyan", "NeonViolet")), n.box((cx, cy, h - 9 + .1), (w * .9, w * .9, .15), 0, 1, (0, 0, -a)))
    return p.finish()


def game_platform(location=(0, 0, 0)):
    p = Parts("GamePlatform")
    p.add("ShellWhite", disc((0, 0, 0), 1.1, .16, 6, .3))
    p.add("DeepNavy", disc((0, 0, .16), .86, .03, 6, .3))
    p.add("NeonCyan", tube((0, 0, .175), .93, .014, major=6, minor=6))
    p.add("ShellWhite", disc((0, 0, .19), .36, .55, 32, .06))
    p.add("NeonViolet", tube((0, 0, .72), .36, .012, major=40, minor=6))
    return p.finish(location=location)


def asteroid(rng, radius):
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=2, radius=radius)
    stretch = Vector((rng.uniform(.7, 1.2), rng.uniform(.7, 1.2), rng.uniform(.6, 1)))
    for v in bm.verts:
        v.co = Vector(a * b for a, b in zip(v.co, stretch)) * rng.uniform(.82, 1.12)
    return bm


def space_environment():
    root = n.empty("SpaceEnvironment")
    station = Parts("Station")
    station.add("ShellWhite", tube((0, 0, 0), 12, 1.1, 1.3, 72, 10))
    station.add("NeonCyan", tube((0, 0, 1.32), 12, .12, major=72, minor=6))
    station.add("NeonViolet", tube((0, 0, -1.32), 12, .12, major=72, minor=6))
    station.add("ShellWhite", n.loft([((0, 0, z), r, r, 0, 2) for z, r in ((-5, .6), (-4, 1.6), (-1.5, 2.4), (1.5, 2.4), (4, 1.6), (5, .6))], 32))
    station.add("NeonWhite", tube((0, 0, 0), 2.45, .1, major=40, minor=6))
    for i in range(4):
        turn = Matrix.Rotation(i * math.pi / 2, 4, "Z")
        station.add("Metal", turned(n.box((6.6, 0, 0), (9, .6, .6), .12, 1), turn))
        station.add("DeepNavy", turned(n.box((0, 5.6, 4.6), (2.2, 6, .1), .02, 1), turn))
    station.finish(root)
    rng = random.Random(9)
    for i in range(6):
        rock = Parts(f"Asteroid{i}")
        rock.add("Rock", asteroid(rng, 1.0))
        if i % 2:
            rock.add("NeonCyan", turned(n.box((0, 0, 0), (.12, .12, 1.9), .03, 1), Matrix.Rotation(rng.uniform(0, 3), 4, "X")))
        rock.finish(root, (18 + i * 3, 0, 0))
    return root


# ---------- Neon Runner ----------

SEGMENT = 24.0


def runner_segment(name, seed, location=(0, 0, 0)):
    """Trecho de 24 m com três faixas de 2 m. Começa em Y = 0 e avança em +Y."""
    rng = random.Random(seed)
    p = Parts(name)
    mid = SEGMENT / 2
    p.add("DeepNavy", n.box((0, mid, -.15), (6.6, SEGMENT, .3)))
    for lane in (-1, 1):
        for k in range(6):
            p.add("NeonWhite", n.box((lane, k * 4 + 2, .006), (.05, 1.8, .012)))
    for sx, mat in ((-1, "NeonCyan"), (1, "NeonViolet")):
        p.add("ShellWhite", n.box((sx * 3.45, mid, .1), (.3, SEGMENT, .5)))
        p.add(mat, n.box((sx * 3.45, mid, .37), (.1, SEGMENT, .05)))
        for k in range(2):
            p.add("ShellWhite", n.box((sx * 3.9, k * 12 + 6, 1.9), (.14, .14, 3.8), .03, 1))
            p.add(mat, n.box((sx * 3.62, k * 12 + 6, 3.75), (.7, .08, .06)))
        y = 0.0
        while y < SEGMENT - .1:
            depth = min(rng.choice((4, 6, 8)), SEGMENT - y)
            width, height = rng.uniform(4, 7), rng.uniform(7, 24)
            cx, cy = sx * (6.5 + width / 2 + rng.uniform(0, 2)), y + depth / 2
            wall = rng.choice(("ShellWhite", "DeepNavy", "DeepNavy"))
            p.add(wall, n.box((cx, cy, height / 2 - 2), (width, depth - .5, height + 4)))
            face = cx - sx * (width / 2 + .03)
            for _ in range(rng.randint(2, 4)):
                glow = rng.choice((mat, mat, "NeonWhite", "NeonPink"))
                if rng.random() < .5:
                    p.add(glow, n.box((face, cy, rng.uniform(2, height - 1)), (.06, depth * .7, .12)))
                else:
                    p.add(glow, n.box((face, cy + rng.uniform(-.3, .3) * depth, height * .5), (.06, .12, height * .7)))
            y += depth
    p.add("NeonWhite", n.box((0, .1, .008), (6.4, .08, .016)))
    return p.finish(location=location)


def runner_props():
    root = n.empty("RunnerProps")
    barrier = Parts("Barrier")
    barrier.add("ShellBlack", n.box((0, 0, .45), (1.7, .35, .9), .06))
    barrier.add("NeonPink", n.box((0, -.18, .72), (1.5, .03, .08), .01, 1))
    barrier.add("NeonPink", n.box((0, -.18, .3), (1.5, .03, .08), .01, 1))
    barrier.finish(root)
    wall = Parts("Wall")
    wall.add("ShellBlack", n.box((0, 0, 1.4), (1.7, .4, 2.8), .08))
    wall.add("NeonPink", turned(frame(1.6, 2.7, .06, .1, .04, z=1.4), Matrix.Translation((0, -.21, 0))))
    for angle in (.72, -.72):
        wall.add("NeonPink", n.box((0, -.21, 1.4), (.09, .03, 1.5), .01, 1, (0, angle, 0)))
    wall.finish(root, (3, 0, 0))
    crystal = Parts("Crystal")
    crystal.add("NeonCyan", n.loft([((0, 0, z), r, r, 0, 2) for z, r in ((-.3, .01), (0, .19), (.1, .19), (.3, .01))], 6))
    crystal.finish(root, (5, 0, 0))
    return root


# ---------- VR Arena ----------

def arena_props():
    root = n.empty("ArenaProps")
    target = Parts("Target")
    face = Matrix.Rotation(math.pi / 2, 4, "X")
    target.add("ShellWhite", turned(disc((0, 0, 0), .3, .04, 40), face))
    target.add("NeonCyan", turned(tube((0, 0, .045), .3, .018, major=40, minor=6), face))
    target.add("NeonViolet", turned(disc((0, 0, .04), .09, .02, 24), face))
    target.finish(root)
    return root


EXPORTS = {
    "UI/HoloPanel.usdz": holo_panel,
    "UI/SystemBar3D.usdz": system_bar,
    "UI/Icons.usdz": icons,
    "Environments/HomeEnvironment.usdz": home_environment,
    "Environments/GamePlatform.usdz": game_platform,
    "Environments/SpaceEnvironment.usdz": space_environment,
    "Games/RunnerSegmentA.usdz": lambda: runner_segment("RunnerSegmentA", 11),
    "Games/RunnerSegmentB.usdz": lambda: runner_segment("RunnerSegmentB", 27),
    "Games/RunnerProps.usdz": runner_props,
    "Games/ArenaProps.usdz": arena_props,
}

if __name__ == "__main__":
    for path, make in EXPORTS.items():
        n.reset()
        make()
        n.export_usdz(path)
