"""Gera as texturas dos planetas (projeção equirretangular, sem emenda).

Uso: blender --background --factory-startup --python build_textures.py
"""
import math
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Vector, noise

sys.path.insert(0, str(Path(__file__).resolve().parent))
import neon_lib as n

WIDTH, HEIGHT = 512, 256
# nome: (semente, frequência, faixas, rampa de cores sRGB)
PLANETS = {
    "PlanetAurora": (3, 1.7, 0, [(.02, .08, .25), (.03, .35, .62), (.35, .85, .95), (.95, 1, 1)]),
    "PlanetViolet": (17, 1.1, 5, [(.13, .04, .32), (.38, .16, .78), (.72, .5, .98), (.96, .88, 1)]),
    "PlanetEmber": (29, 2.2, 0, [(.10, .03, .08), (.42, .08, .16), (.92, .32, .22), (1, .82, .5)]),
    "PlanetIvory": (41, .9, 7, [(.62, .58, .66), (.82, .78, .8), (.95, .92, .88), (1, 1, 1)]),
    "PlanetMoss": (53, 2.0, 0, [(.02, .10, .16), (.03, .28, .30), (.18, .62, .42), (.86, .98, .85)]),
}


def build(name, seed, frequency, bands, ramp):
    values = np.empty((HEIGHT, WIDTH))
    offset = Vector((seed * 7.3, seed * 1.9, seed * 4.1))
    for row in range(HEIGHT):
        lat = math.pi * ((row + .5) / HEIGHT - .5)
        for col in range(WIDTH):
            lon = 2 * math.pi * col / WIDTH
            p = Vector((math.cos(lat) * math.cos(lon), math.sin(lat), math.cos(lat) * math.sin(lon)))
            v = noise.fractal(p * frequency + offset, 1.0, 2.0, 5)
            if bands:
                v = math.sin((lat * bands + v * .9) * 2) * .5 + v * .35
            values[row, col] = v
    low, high = np.percentile(values, (2, 98))
    values = np.clip((values - low) / (high - low), 0, 1)
    colors = np.array(ramp)
    stops = np.linspace(0, 1, len(ramp))
    pixels = np.ones((HEIGHT, WIDTH, 4), dtype=np.float32)
    for channel in range(3):
        pixels[..., channel] = np.interp(values, stops, colors[:, channel])
    image = bpy.data.images.new(name, WIDTH, HEIGHT)
    image.pixels.foreach_set(pixels.ravel())
    path = n.ASSETS / "Textures" / f"{name}.png"
    image.filepath_raw = str(path)
    image.file_format = "PNG"
    image.save()
    print("TEXTURE_OK", name, path.stat().st_size)


for planet, spec in PLANETS.items():
    build(planet, *spec)
