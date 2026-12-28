"""
Headless Blender 4.x Post-Processing Script for KIRI Studio (Step 3A).

Performs:
  1. Mesh import (.obj / .glb / .ply / .stl), origin centering & floor alignment (Z = 0)
  2. Automatic Quad-Mesh Retopology (Quadriflow with safe Voxel+Decimate fallback)
  3. Clean Smart UV Unwrap
  4. High-to-Low PBR Texture Baking via Cycles CPU (Albedo, Tangent Normal, Ambient Occlusion)
  5. Multi-format Production Export: GLB, USDZ (iPhone AR Quick Look), FBX, OBJ, STL, PLY

Usage:
  blender --background --python blender_postprocess.py -- \
    --input /work/mesh.obj \
    --output-dir /work/exports \
    --quad-retopo true \
    --target-faces 40000 \
    --bake-pbr true \
    --tex-size 4096 \
    --formats glb,usdz,fbx,obj,stl,ply \
    --threads 16
"""

import argparse
import json
import os
import sys
from pathlib import Path

import bpy  # type: ignore
from mathutils import Vector  # type: ignore


def parse_args() -> argparse.Namespace:
    argv = sys.argv
    if "--" in argv:
        argv = argv[argv.index("--") + 1 :]
    else:
        argv = []

    p = argparse.ArgumentParser()
    p.add_argument("--input", required=True)
    p.add_argument("--output-dir", required=True)
    p.add_argument("--quad-retopo", default="true")
    p.add_argument("--target-faces", type=int, default=45000)
    p.add_argument("--bake-pbr", default="true")
    p.add_argument("--tex-size", type=int, default=2048)
    p.add_argument("--formats", default="glb,usdz,fbx,obj,stl,ply")
    p.add_argument("--threads", type=int, default=16)
    return p.parse_args(argv)


def clear_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)


def import_mesh(filepath: Path) -> bpy.types.Object:
    ext = filepath.suffix.lower()
    if ext == ".obj":
        bpy.ops.wm.obj_import(filepath=str(filepath))
    elif ext in (".glb", ".gltf"):
        bpy.ops.import_scene.gltf(filepath=str(filepath))
    elif ext == ".ply":
        bpy.ops.wm.ply_import(filepath=str(filepath))
    elif ext == ".stl":
        bpy.ops.wm.stl_import(filepath=str(filepath))
    elif ext == ".fbx":
        bpy.ops.import_scene.fbx(filepath=str(filepath))
    else:
        raise RuntimeError(f"Unsupported input format for Blender post-processing: {ext}")

    meshes = [obj for obj in bpy.context.scene.objects if obj.type == "MESH"]
    if not meshes:
        raise RuntimeError("No mesh geometry found in imported file.")

    bpy.ops.object.select_all(action="DESELECT")
    for obj in meshes:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    if len(meshes) > 1:
        bpy.ops.object.join()

    obj = bpy.context.view_layer.objects.active
    obj.name = "KiriScan_HighPoly"
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    return obj


def align_to_floor(obj: bpy.types.Object) -> None:
    bbox = [obj.matrix_world @ Vector(corner) for corner in obj.bound_box]
    min_x = min(v.x for v in bbox)
    max_x = max(v.x for v in bbox)
    min_y = min(v.y for v in bbox)
    max_y = max(v.y for v in bbox)
    min_z = min(v.z for v in bbox)

    cx = (min_x + max_x) * 0.5
    cy = (min_y + max_y) * 0.5
    obj.location.x -= cx
    obj.location.y -= cy
    obj.location.z -= min_z
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)


def quad_retopologize(high_obj: bpy.types.Object, target_faces: int) -> bpy.types.Object:
    bpy.ops.object.select_all(action="DESELECT")
    high_obj.select_set(True)
    bpy.context.view_layer.objects.active = high_obj
    bpy.ops.object.duplicate()
    low_obj = bpy.context.view_layer.objects.active
    low_obj.name = "KiriScan_QuadMesh"
    low_obj.data.materials.clear()

    # Make manifold first via gentle weld/clean so Quadriflow succeeds cleanly
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.remove_doubles(threshold=0.0002)
    bpy.ops.mesh.normals_make_consistent(inside=False)
    bpy.ops.object.mode_set(mode="OBJECT")

    try:
        bpy.ops.object.quadriflow_remesh(
            use_mesh_symmetry=False,
            use_preserve_sharp=True,
            use_preserve_boundary=True,
            preserve_attributes=False,
            smooth_normals=True,
            mode="FACES",
            target_faces=max(1000, target_faces),
        )
    except Exception as exc:
        print(f"[warn] Quadriflow fallback to Decimate ({exc})", flush=True)
        current_faces = max(len(low_obj.data.polygons), 1)
        if current_faces > target_faces:
            mod = low_obj.modifiers.new(name="Decimate", type="DECIMATE")
            mod.ratio = max(0.05, min(1.0, float(target_faces) / float(current_faces)))
            bpy.ops.object.modifier_apply(modifier=mod.name)

    # Clean Smart UV Unwrap
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=1.15, island_margin=0.015)
    bpy.ops.object.mode_set(mode="OBJECT")
    return low_obj


def bake_pbr_maps(
    high_obj: bpy.types.Object,
    low_obj: bpy.types.Object,
    out_dir: Path,
    tex_size: int,
    threads: int,
) -> dict[str, str]:
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.render.threads_mode = "FIXED"
    scene.render.threads = max(1, threads)
    scene.cycles.samples = 16
    scene.cycles.use_denoising = False

    mat = bpy.data.materials.new(name="KiriPBR_Material")
    mat.use_nodes = True
    nodes = mat.node_tree.nodes
    links = mat.node_tree.links
    nodes.clear()

    out_node = nodes.new("ShaderNodeOutputMaterial")
    out_node.location = (600, 0)
    bsdf = nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.location = (260, 0)
    bsdf.inputs["Roughness"].default_value = 0.55
    links.new(bsdf.outputs["BSDF"], out_node.inputs["Surface"])

    low_obj.data.materials.clear()
    low_obj.data.materials.append(mat)

    def make_bake_image(name: str, is_data: bool = False):
        img = bpy.data.images.new(name=name, width=tex_size, height=tex_size, alpha=False)
        img.colorspace_settings.name = "Non-Color" if is_data else "sRGB"
        tex_node = nodes.new("ShaderNodeTexImage")
        tex_node.image = img
        return img, tex_node

    albedo_img, albedo_node = make_bake_image("pbr_albedo", is_data=False)
    normal_img, normal_node = make_bake_image("pbr_normal", is_data=True)
    ao_img, ao_node = make_bake_image("pbr_ao", is_data=True)

    albedo_node.location = (-260, 260)
    normal_node.location = (-260, -40)
    ao_node.location = (-260, -340)

    bpy.ops.object.select_all(action="DESELECT")
    high_obj.select_set(True)
    low_obj.select_set(True)
    bpy.context.view_layer.objects.active = low_obj

    scene.render.bake.use_selected_to_active = True
    scene.render.bake.cage_extrusion = 0.08
    scene.render.bake.margin = 8

    baked_paths: dict[str, str] = {}

    # 1. Albedo (Diffuse Color)
    nodes.active = albedo_node
    scene.render.bake.use_pass_direct = False
    scene.render.bake.use_pass_indirect = False
    scene.render.bake.use_pass_color = True
    try:
        bpy.ops.object.bake(type="DIFFUSE")
        albedo_path = out_dir / "pbr_albedo.png"
        albedo_img.filepath_raw = str(albedo_path)
        albedo_img.file_format = "PNG"
        albedo_img.save()
        baked_paths["albedo"] = albedo_path.name
    except Exception as exc:
        print(f"[warn] Albedo bake skipped: {exc}", flush=True)

    # 2. Tangent-Space Normal Map
    nodes.active = normal_node
    try:
        bpy.ops.object.bake(type="NORMAL")
        normal_path = out_dir / "pbr_normal.png"
        normal_img.filepath_raw = str(normal_path)
        normal_img.file_format = "PNG"
        normal_img.save()
        baked_paths["normal"] = normal_path.name
    except Exception as exc:
        print(f"[warn] Normal bake skipped: {exc}", flush=True)

    # 3. Ambient Occlusion
    nodes.active = ao_node
    try:
        bpy.ops.object.bake(type="AO")
        ao_path = out_dir / "pbr_ao.png"
        ao_img.filepath_raw = str(ao_path)
        ao_img.file_format = "PNG"
        ao_img.save()
        baked_paths["ao"] = ao_path.name
    except Exception as exc:
        print(f"[warn] AO bake skipped: {exc}", flush=True)

    # Wire baked maps into Principled BSDF
    if "albedo" in baked_paths and "ao" in baked_paths:
        mix_ao = nodes.new("ShaderNodeMix")
        mix_ao.data_type = "RGBA"
        mix_ao.blend_type = "MULTIPLY"
        mix_ao.inputs["Factor"].default_value = 0.35
        mix_ao.location = (0, 220)
        links.new(albedo_node.outputs["Color"], mix_ao.inputs[6])
        links.new(ao_node.outputs["Color"], mix_ao.inputs[7])
        links.new(mix_ao.outputs[2], bsdf.inputs["Base Color"])
    elif "albedo" in baked_paths:
        links.new(albedo_node.outputs["Color"], bsdf.inputs["Base Color"])

    if "normal" in baked_paths:
        norm_map = nodes.new("ShaderNodeNormalMap")
        norm_map.location = (0, -40)
        links.new(normal_node.outputs["Color"], norm_map.inputs["Color"])
        links.new(norm_map.outputs["Normal"], bsdf.inputs["Normal"])

    return baked_paths


def export_formats(
    target_obj: bpy.types.Object,
    out_dir: Path,
    formats: list[str],
) -> list[str]:
    bpy.ops.object.select_all(action="DESELECT")
    target_obj.select_set(True)
    bpy.context.view_layer.objects.active = target_obj

    exported: list[str] = []
    for fmt in formats:
        fmt = fmt.strip().lower()
        if fmt == "glb":
            out = out_dir / "model_pbr.glb"
            bpy.ops.export_scene.gltf(
                filepath=str(out),
                export_format="GLB",
                use_selection=True,
                export_apply=True,
            )
            exported.append(out.name)
        elif fmt == "usdz":
            out = out_dir / "model_ar.usdz"
            try:
                bpy.ops.wm.usd_export(
                    filepath=str(out),
                    selected_objects_only=True,
                    export_materials=True,
                    export_textures=True,
                )
                if out.exists():
                    exported.append(out.name)
            except Exception as exc:
                print(f"[warn] USDZ export error: {exc}", flush=True)
        elif fmt == "fbx":
            out = out_dir / "model_pbr.fbx"
            bpy.ops.export_scene.fbx(
                filepath=str(out),
                use_selection=True,
                path_mode="COPY",
                embed_textures=True,
            )
            exported.append(out.name)
        elif fmt == "obj":
            out = out_dir / "model_pbr.obj"
            bpy.ops.wm.obj_export(
                filepath=str(out),
                export_selected_objects=True,
                export_materials=True,
            )
            exported.append(out.name)
        elif fmt == "stl":
            out = out_dir / "model_print.stl"
            bpy.ops.wm.stl_export(filepath=str(out), export_selected_objects=True)
            exported.append(out.name)
        elif fmt == "ply":
            out = out_dir / "model_mesh.ply"
            bpy.ops.wm.ply_export(filepath=str(out), export_selected_objects=True)
            exported.append(out.name)
    return exported


def main() -> None:
    args = parse_args()
    input_path = Path(args.input)
    out_dir = Path(args.output_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    quad_retopo = args.quad_retopo.lower() == "true"
    bake_pbr = args.bake_pbr.lower() == "true"
    formats = [f.strip().lower() for f in args.formats.split(",") if f.strip()]
    if "glb" not in formats:
        formats.insert(0, "glb")

    clear_scene()
    high_obj = import_mesh(input_path)
    align_to_floor(high_obj)

    target_obj = high_obj
    baked_maps: dict[str, str] = {}

    if quad_retopo:
        target_obj = quad_retopologize(high_obj, args.target_faces)
        if bake_pbr:
            baked_maps = bake_pbr_maps(high_obj, target_obj, out_dir, args.tex_size, args.threads)
        bpy.data.objects.remove(high_obj, do_unlink=True)
    else:
        # Ensure UVs exist even without quad retopology
        if not target_obj.data.uv_layers:
            bpy.ops.object.mode_set(mode="EDIT")
            bpy.ops.mesh.select_all(action="SELECT")
            bpy.ops.uv.smart_project(angle_limit=1.15, island_margin=0.015)
            bpy.ops.object.mode_set(mode="OBJECT")

    exported_files = export_formats(target_obj, out_dir, formats)

    mesh_data = target_obj.data
    verts = len(mesh_data.vertices)
    polys = len(mesh_data.polygons)
    quads = sum(1 for p in mesh_data.polygons if len(p.vertices) == 4)
    tris = sum(max(1, len(p.vertices) - 2) for p in mesh_data.polygons)

    summary = {
        "vertices": verts,
        "polygons": polys,
        "quads": quads,
        "triangles": tris,
        "quad_ratio": round(quads / max(polys, 1), 3),
        "baked_maps": baked_maps,
        "exported_files": exported_files,
        "primary_file": exported_files[0] if exported_files else "model_pbr.glb",
    }
    (out_dir / "postprocess_summary.json").write_text(json.dumps(summary, indent=2), encoding="utf-8")
    print(f"[blender_postprocess] Done: {json.dumps(summary)}", flush=True)


if __name__ == "__main__":
    main()
