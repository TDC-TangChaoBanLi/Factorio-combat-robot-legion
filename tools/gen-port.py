#!/usr/bin/env python3
"""Render the Combat Robot Legion drone port with Blender (bpy) and export sprites.

The bottle-neck of the previous art pass was that the port used a hand-drawn
Pillow picture.  This script builds a small, deliberately simple 2x2 industrial
building inspired by the vanilla roboport: a chamfered steel pad, a central
brass hatch with an 8-blade iris, corner hydraulic arms, vents, rivets and
hazard stripes.  It renders 16 frames of the hatch opening with Cycles (CPU,
transparent film) and packs them into the sprite files the mod uses:

  graphics/entity/drone-port/drone-port.png          160x218, closed hatch
  graphics/entity/drone-port/drone-port-hatch.png    16 x 160x218 strip
  graphics/entity/drone-port/drone-port-shadow.png   160x96 soft shadow
  .harness/art-preview/port-sheet.png                contact sheet (not shipped)

The user explicitly asked for a plain orthographic 45-degree camera from the
south, with NO model or image stretching.  We therefore do not scale the mesh
and do not stretch the render; the 2x2 footprint projects to 2.0 x 1.414 tiles,
and the sprite is cropped/resized uniformly.

Run through tools/gen-port.ps1 (it provisions a Python 3.11 + bpy venv).
"""

from __future__ import annotations

import math
import os
from pathlib import Path

import bpy
import bmesh
from mathutils import Vector

# ------------------------------------------------------------------ paths
ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "graphics" / "entity" / "drone-port"
RAW = ROOT / ".harness" / "art-preview" / "port-raw"
PREVIEW = ROOT / ".harness" / "art-preview" / "port-sheet.png"
OUT.mkdir(parents=True, exist_ok=True)
RAW.mkdir(parents=True, exist_ok=True)

RES_W = 640
RES_H = 870          # 2.5 x 3.4 world units, plain 45-degree orthographic
FRAMES = 16

OUT_W = 160
OUT_H = 218          # 2x2 footprint (128px wide) + back machinery
CROP_W = 640
CROP_H = 870

# ------------------------------------------------------------------ palette
# Warm, desaturated, slightly dirty industrial steel - closer to the vanilla
# roboport than a clean sci-fi pad.
STEEL = (0.30, 0.29, 0.25, 1.0)
STEEL_LIGHT = (0.42, 0.40, 0.34, 1.0)
STEEL_DARK = (0.13, 0.13, 0.12, 1.0)
IRON = (0.055, 0.055, 0.05, 1.0)
BRASS = (0.48, 0.35, 0.12, 1.0)
RUST = (0.28, 0.12, 0.06, 1.0)
HAZARD = (0.58, 0.44, 0.08, 1.0)
BEACON = (0.85, 0.16, 0.08, 1.0)


# ------------------------------------------------------------------ utils
def clear_scene():
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)
    for block in (bpy.data.meshes, bpy.data.materials, bpy.data.lights, bpy.data.cameras):
        for item in list(block):
            if item.users == 0:
                block.remove(item)


def principled(name, color, metallic=0.6, roughness=0.6, noise=0.0, emission=None):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nodes = mat.node_tree.nodes
    links = mat.node_tree.links
    bsdf = nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = color
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness

    if emission:
        col, strength = emission
        socket = bsdf.inputs.get("Emission Color") or bsdf.inputs.get("Emission")
        if socket:
            socket.default_value = col
        strength_socket = bsdf.inputs.get("Emission Strength")
        if strength_socket:
            strength_socket.default_value = strength

    if noise > 0:
        tex = nodes.new("ShaderNodeTexNoise")
        tex.inputs["Scale"].default_value = 9.0
        tex.inputs["Detail"].default_value = 6.0
        tex.inputs["Roughness"].default_value = 0.65
        ramp = nodes.new("ShaderNodeValToRGB")
        ramp.color_ramp.elements[0].position = 0.30
        ramp.color_ramp.elements[0].color = (color[0] * 0.55, color[1] * 0.55, color[2] * 0.55, 1.0)
        ramp.color_ramp.elements[1].position = 0.80
        ramp.color_ramp.elements[1].color = (min(1, color[0] * 1.25), min(1, color[1] * 1.25), min(1, color[2] * 1.25), 1.0)
        links.new(tex.outputs["Fac"], ramp.inputs["Fac"])
        links.new(ramp.outputs["Color"], bsdf.inputs["Base Color"])

    return mat


def assign(obj, mat):
    obj.data.materials.append(mat)


def bevel(obj, width=0.012, segments=2):
    mod = obj.modifiers.new("bevel", "BEVEL")
    mod.width = width
    mod.segments = segments
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.modifier_apply(modifier=mod.name)


def box(name, size, location, mat, rot=(0, 0, 0), bevel_width=0.012):
    bpy.ops.mesh.primitive_cube_add(size=1, location=location)
    obj = bpy.context.object
    obj.name = name
    obj.dimensions = size
    obj.rotation_euler = rot
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    assign(obj, mat)
    if bevel_width > 0:
        bevel(obj, bevel_width)
    return obj


def cylinder(name, radius, depth, location, mat, vertices=32, rot=(0, 0, 0), bevel_width=0.006):
    bpy.ops.mesh.primitive_cylinder_add(vertices=vertices, radius=radius, depth=depth, location=location, rotation=rot)
    obj = bpy.context.object
    obj.name = name
    assign(obj, mat)
    if bevel_width > 0:
        bevel(obj, bevel_width, 2)
    return obj


def torus(name, major, minor, location, mat, rot=(0, 0, 0)):
    bpy.ops.mesh.primitive_torus_add(
        major_radius=major,
        minor_radius=minor,
        major_segments=48,
        minor_segments=10,
        location=location,
        rotation=rot,
    )
    obj = bpy.context.object
    obj.name = name
    assign(obj, mat)
    return obj


def empty(name, location):
    obj = bpy.data.objects.new(name, None)
    bpy.context.collection.objects.link(obj)
    obj.location = location
    return obj


def half_disc(name, radius, thickness, left, mat, z):
    """A filled half-disc (sliding hatch leaf), origin at the disc centre."""
    seg = 28
    if left:
        start, end = math.pi / 2, 3 * math.pi / 2
    else:
        start, end = -math.pi / 2, math.pi / 2

    verts = [(0.0, 0.0, 0.0)]
    for k in range(seg + 1):
        a = start + (end - start) * (k / seg)
        verts.append((math.cos(a) * radius, math.sin(a) * radius, 0.0))

    mesh = bpy.data.meshes.new(name + "_mesh")
    mesh.from_pydata(verts, [], [list(range(len(verts)))])
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.location = (0, 0, z)
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    solidify = obj.modifiers.new("solidify", "SOLIDIFY")
    solidify.thickness = thickness
    solidify.offset = 0.0
    bpy.ops.object.modifier_apply(modifier=solidify.name)
    assign(obj, mat)
    bevel(obj, 0.006, 2)
    obj.select_set(False)
    return obj


# ------------------------------------------------------------------ model
def build_building():
    steel = principled("steel", STEEL, 0.78, 0.58, noise=1.0)
    steel_light = principled("steel_light", STEEL_LIGHT, 0.68, 0.48, noise=1.0)
    steel_dark = principled("steel_dark", STEEL_DARK, 0.55, 0.72, noise=0.6)
    iron = principled("iron", IRON, 0.35, 0.85)
    brass = principled("brass", BRASS, 0.92, 0.36, noise=0.5)
    rust = principled("rust", RUST, 0.12, 0.92, noise=1.0)
    hazard = principled("hazard", HAZARD, 0.25, 0.62)
    beacon = principled("beacon", BEACON, 0.0, 0.4, emission=(BEACON, 3.5))
    glow = principled("hole_glow", (0.12, 0.28, 0.5, 1.0), 0.0, 0.35,
                      emission=((0.18, 0.40, 0.72, 1.0), 1.1))

    # heavy base pad / skirt ----------------------------------------------------
    box("skirt", (1.96, 1.96, 0.10), (0, 0, 0.05), steel_dark, bevel_width=0.012)
    box("base", (1.88, 1.88, 0.42), (0, 0, 0.26), steel, bevel_width=0.035)
    box("base_top", (1.70, 1.70, 0.14), (0, 0, 0.54), steel_light, bevel_width=0.025)

    # side armour plates --------------------------------------------------------
    for sx, sy, size, pos in (
        (0, -1, (1.70, 0.08, 0.22), (0, -0.92, 0.34)),
        (0, 1, (1.70, 0.08, 0.22), (0, 0.92, 0.34)),
        (-1, 0, (0.08, 1.70, 0.22), (-0.92, 0, 0.34)),
        (1, 0, (0.08, 1.70, 0.22), (0.92, 0, 0.34)),
    ):
        box("side_plate", size, pos, steel_dark, bevel_width=0.010)

    # corner feet, posts and diagonal arms -------------------------------------
    for sx, sy in ((1, 1), (1, -1), (-1, 1), (-1, -1)):
        x, y = sx * 0.78, sy * 0.78
        cylinder("foot", 0.15, 0.12, (x, y, 0.08), steel_dark, vertices=8)
        box("post", (0.20, 0.20, 0.46), (x, y, 0.34), steel, bevel_width=0.014)
        # long diagonal arm reaching towards the central hatch
        angle = math.atan2(-sy, -sx) - math.pi / 2
        box("arm", (0.16, 0.78, 0.16), (x * 0.70, y * 0.70, 0.68), brass,
            rot=(0, 0, angle), bevel_width=0.012)
        cylinder("arm_piston", 0.060, 0.36, (x * 0.64, y * 0.64, 0.55),
                 steel_dark, vertices=10)
        box("arm_clamp", (0.26, 0.16, 0.12), (x * 0.52, y * 0.52, 0.76),
            steel_light, bevel_width=0.014)

    # rear machinery spine ------------------------------------------------------
    box("spine", (0.90, 0.38, 0.55), (0, 0.84, 0.82), steel_dark, bevel_width=0.020)
    box("spine_top", (0.70, 0.26, 0.12), (0, 0.84, 1.12), steel_light, bevel_width=0.012)
    for index, x in enumerate((-0.26, 0.0, 0.26)):
        cylinder("pipe", 0.050, 0.56, (x, 1.02, 0.68), brass if index == 1 else rust,
                 vertices=12)
    cylinder("chimney", 0.070, 0.28, (0.30, 0.92, 1.18), steel_dark, vertices=12)
    box("control_box", (0.26, 0.16, 0.20), (-0.40, 0.88, 0.76), steel_light, bevel_width=0.010)

    # central hatch / collar ----------------------------------------------------
    hole = cylinder("hole", 0.47, 0.06, (0, 0, 0.60), iron, vertices=48)
    glow_ring = torus("hole_glow_ring", 0.395, 0.012, (0, 0, 0.625), glow)
    # A ring wall (not a solid cylinder) so the hatch can really open.
    collar_wall = torus("collar_wall", 0.60, 0.10, (0, 0, 0.68), steel_dark)
    collar_ring = torus("collar_ring", 0.67, 0.070, (0, 0, 0.775), brass)
    rim = torus("rim", 0.56, 0.080, (0, 0, 0.775), brass)
    rim_inner = torus("rim_inner", 0.49, 0.025, (0, 0, 0.80), steel_dark)

    # Sliding hatch: two half-disc leaves retract into side housings.
    hatch_z = 0.755
    left_leaf = half_disc("hatch_left", 0.50, 0.036, True, steel_light, hatch_z)
    right_leaf = half_disc("hatch_right", 0.50, 0.037, False, steel_light, hatch_z + 0.002)
    box("hatch_housing_l", (0.34, 1.44, 0.30), (-0.86, 0, 0.72), steel_dark, bevel_width=0.016)
    box("hatch_housing_r", (0.34, 1.44, 0.30), (0.86, 0, 0.72), steel_dark, bevel_width=0.016)
    box("hatch_rail_l", (0.30, 0.10, 0.05), (-0.86, 0.30, 0.885), brass, bevel_width=0.008)
    box("hatch_rail_r", (0.30, 0.10, 0.05), (0.86, 0.30, 0.885), brass, bevel_width=0.008)
    box("hatch_seam", (0.014, 0.98, 0.006), (0, 0, 0.792), steel_dark, bevel_width=0.0)

    # panel seams and rivets ----------------------------------------------------
    for y in (-0.42, 0.42):
        box("seam", (1.28, 0.020, 0.008), (0, y, 0.615), steel_dark, bevel_width=0.0)
    for x in (-0.42, 0.42):
        box("seam", (0.020, 1.28, 0.008), (x, 0, 0.615), steel_dark, bevel_width=0.0)

    for i in range(20):
        a = (i / 20.0) * math.tau
        x = math.cos(a) * 0.69
        y = math.sin(a) * 0.69
        cylinder("rivet", 0.022, 0.018, (x, y, 0.755), brass, vertices=8, bevel_width=0.0)

    # vents --------------------------------------------------------------------
    for side in (-1, 1):
        for k in range(3):
            box("vent", (0.34, 0.035, 0.045), (side * 0.52, -0.86 + k * 0.085, 0.46),
                steel_dark, bevel_width=0.0)

    # hazard stripe band on the front face ------------------------------------
    band_y = -0.968
    for k in range(10):
        x = -0.72 + k * 0.16
        color_mat = hazard if k % 2 == 0 else steel_dark
        box("hazard", (0.13, 0.024, 0.10), (x, band_y, 0.33), color_mat, bevel_width=0.0)

    # beacon on the front-left post --------------------------------------------
    cx, cy = -0.78, -0.78
    cylinder("beacon_post", 0.045, 0.22, (cx, cy, 0.68), steel_dark, vertices=8)
    cylinder("beacon_light", 0.065, 0.06, (cx, cy, 0.82), beacon, vertices=12)

    # rust patches
    for x, y, z in ((0.55, 0.62, 0.615), (-0.62, 0.48, 0.615), (0.30, -0.72, 0.615)):
        cylinder("rust", 0.12, 0.005, (x, y, z), rust, vertices=16, bevel_width=0.0)

    return { (left_leaf, -1), (right_leaf, 1) }


# ------------------------------------------------------------------ scene
def setup_scene():
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 24
    scene.cycles.use_denoising = True
    scene.render.resolution_x = RES_W
    scene.render.resolution_y = RES_H
    scene.render.resolution_percentage = 100
    scene.render.film_transparent = True
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"

    # world: dim neutral ambient
    world = bpy.data.worlds.new("port_world")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    bg.inputs["Color"].default_value = (0.06, 0.065, 0.07, 1.0)
    bg.inputs["Strength"].default_value = 0.32

    # camera: vanilla Factorio look is orthographic, 45 degrees down, looking
    # from the south (no yaw).  The post-process below applies the same sqrt(2)
    # vertical stretch used by the vanilla art pipeline.
    cam_data = bpy.data.cameras.new("port_cam")
    cam = bpy.data.objects.new("port_cam", cam_data)
    bpy.context.collection.objects.link(cam)
    cam.location = (0, -8.0, 8.0)
    cam.data.type = "ORTHO"
    cam.data.ortho_scale = 3.40
    target = empty("cam_target", (0, 0, 0))
    constraint = cam.constraints.new("TRACK_TO")
    constraint.target = target
    constraint.track_axis = "TRACK_NEGATIVE_Z"
    constraint.up_axis = "UP_Y"
    scene.camera = cam

    # lights
    sun_data = bpy.data.lights.new("sun", "SUN")
    sun_data.energy = 2.2
    sun_data.angle = math.radians(8)
    sun = bpy.data.objects.new("sun", sun_data)
    bpy.context.collection.objects.link(sun)
    # key light from the upper-left, matching the vanilla 45-degree lighting
    sun.rotation_euler = (math.radians(45), 0, math.radians(45))

    key_data = bpy.data.lights.new("key", "AREA")
    key_data.energy = 150
    key_data.size = 3.0
    key = bpy.data.objects.new("key", key_data)
    bpy.context.collection.objects.link(key)
    key.location = (2.6, -3.2, 4.2)
    c = key.constraints.new("TRACK_TO")
    c.target = target
    c.track_axis = "TRACK_NEGATIVE_Z"
    c.up_axis = "UP_Y"

    fill_data = bpy.data.lights.new("fill", "AREA")
    fill_data.energy = 45
    fill_data.size = 4.0
    fill_data.color = (0.65, 0.78, 1.0)
    fill = bpy.data.objects.new("fill", fill_data)
    bpy.context.collection.objects.link(fill)
    fill.location = (-3.4, 1.6, 2.8)
    c = fill.constraints.new("TRACK_TO")
    c.target = target
    c.track_axis = "TRACK_NEGATIVE_Z"
    c.up_axis = "UP_Y"

    scene.frame_start = 1
    scene.frame_end = FRAMES


def animate_hatch(leaves):
    for obj, direction in leaves:
        closed = obj.location.copy()
        obj.location = closed
        obj.keyframe_insert(data_path="location", frame=1)

        obj.location = (closed.x + direction * 0.56, closed.y, closed.z)
        obj.keyframe_insert(data_path="location", frame=FRAMES)

        for fc in obj.animation_data.action.fcurves:
            for kp in fc.keyframe_points:
                kp.interpolation = "LINEAR"


def render_frames():
    scene = bpy.context.scene
    for frame in range(1, FRAMES + 1):
        scene.frame_set(frame)
        scene.render.filepath = str(RAW / f"frame_{frame:02d}.png")
        bpy.ops.render.render(write_still=True)
        print(f"[gen-port] rendered frame {frame}/{FRAMES}")


# ------------------------------------------------------------------ post
def premultiplied_resize(img, size):
    from PIL import Image
    import numpy as np

    img = img.convert("RGBA")
    arr = np.asarray(img).astype(np.float32)
    alpha = arr[..., 3:4] / 255.0
    prem = arr.copy()
    prem[..., :3] *= alpha
    small = Image.fromarray(prem.astype(np.uint8), "RGBA").resize(size, Image.Resampling.LANCZOS)
    sarr = np.asarray(small).astype(np.float32)
    salpha = sarr[..., 3:4] / 255.0
    safe = np.where(salpha > 1e-5, salpha, 1.0)
    sarr[..., :3] /= safe
    sarr[..., 3:4] = np.clip(sarr[..., 3:4], 0, 255)
    return Image.fromarray(np.clip(sarr, 0, 255).astype(np.uint8), "RGBA")


def stretch_frame(img):
    """Crop to the camera window and resize uniformly; no stretch at all."""
    left = (img.width - CROP_W) // 2
    top = (img.height - CROP_H) // 2
    img = img.crop((left, top, left + CROP_W, top + CROP_H))
    return premultiplied_resize(img, (OUT_W, OUT_H))


def process_frames():
    from PIL import Image, ImageDraw, ImageFilter, ImageFont

    frames = [Image.open(RAW / f"frame_{i:02d}.png").convert("RGBA") for i in range(1, FRAMES + 1)]

    # The camera targets (0, 0, 0), so the footprint centre stays at the
    # centre of the image.  No alpha-bbox crop: keeping that anchor is what
    # makes the static picture and the hatch animation line up.
    stretched = [stretch_frame(img) for img in frames]
    base = premultiplied_resize(stretched[0], (OUT_W, OUT_H))
    base.save(OUT / "drone-port.png")

    strip = Image.new("RGBA", (OUT_W * FRAMES, OUT_H), (0, 0, 0, 0))
    for i, img in enumerate(stretched):
        strip.paste(premultiplied_resize(img, (OUT_W, OUT_H)), (i * OUT_W, 0))
    strip.save(OUT / "drone-port-hatch.png")

    # Soft ground shadow: a flattened ellipse centred on the footprint, not a
    # copy of the building silhouette.
    shadow = Image.new("RGBA", (160, 96), (0, 0, 0, 0))
    ellipse = Image.new("RGBA", (128, 80), (0, 0, 0, 0))
    ImageDraw.Draw(ellipse).ellipse((4, 12, 124, 72), fill=(0, 0, 0, 110))
    ellipse = ellipse.filter(ImageFilter.GaussianBlur(7))
    shadow.alpha_composite(ellipse, (16, 8))
    shadow.save(OUT / "drone-port-shadow.png")

    # contact sheet for human inspection
    cell_w, cell_h = 150, 250
    cols = 4
    rows = 1 + (FRAMES + cols - 1) // cols
    sheet = Image.new("RGBA", (cell_w * cols, cell_h * rows + 40), (22, 22, 20, 255))
    d = ImageDraw.Draw(sheet)
    font = ImageFont.load_default()
    d.text((10, 8), "Combat Robot Legion drone port - bpy 45deg + sqrt(2) stretch (2x2 @ 0.5)", fill=(220, 215, 200, 255), font=font)

    for i, img in enumerate(stretched):
        col = i % cols
        row = i // cols
        thumb = premultiplied_resize(img, (OUT_W, OUT_H))
        sheet.alpha_composite(thumb, (col * cell_w + 11, 40 + row * cell_h + 4))
        d.text((col * cell_w + 8, 40 + row * cell_h + 6), f"frame {i + 1}", fill=(180, 175, 160, 255), font=font)

    sheet.save(PREVIEW)
    print(f"[gen-port] wrote {OUT / 'drone-port.png'}")
    print(f"[gen-port] wrote {OUT / 'drone-port-hatch.png'}")
    print(f"[gen-port] wrote {OUT / 'drone-port-shadow.png'}")
    print(f"[gen-port] preview {PREVIEW}")


def main():
    os.environ.setdefault("TMPDIR", str(ROOT / ".harness" / "tmp"))
    clear_scene()
    hatch = build_building()
    setup_scene()
    animate_hatch(hatch)
    render_frames()
    process_frames()


if __name__ == "__main__":
    main()


