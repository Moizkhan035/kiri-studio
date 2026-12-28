import json
import shutil
import subprocess
from pathlib import Path
from typing import Any, Callable, Dict, List, Tuple

import trimesh

from hardware import HardwareProfile

TEX_RES_MAP = {"1k": 1024, "2k": 2048, "4k": 4096, "8k": 8192}


def run_pro_postprocess(
    source_mesh: Path,
    work_dir: Path,
    settings: Dict[str, Any],
    hw: HardwareProfile,
    report: Callable[[str, int, str], None],
) -> Tuple[Path, List[Path], Dict[str, Any]]:
    """
    Step 3A Post-Processing Stage:
      - If headless Blender is installed, runs Quadriflow Quad-Mesh Retopology,
        Cycles CPU PBR texture baking (Albedo, Normal, AO), floor alignment,
        and exports GLB, USDZ (iPhone AR Quick Look), FBX, OBJ, STL, PLY.
      - Otherwise falls back cleanly to trimesh multi-format export.
    """
    out_dir = work_dir / "postprocess_exports"
    out_dir.mkdir(parents=True, exist_ok=True)

    formats = list(settings.get("export_formats") or ["glb", "obj", "stl"])
    if "glb" not in formats:
        formats.insert(0, "glb")
    if "usdz" not in formats:
        formats.append("usdz")

    quad_retopo = bool(settings.get("quad_retopology", False))
    bake_pbr = bool(settings.get("generate_pbr", True))
    target_faces = int(settings.get("target_polycount") or 45000)
    tex_size = TEX_RES_MAP.get(str(settings.get("texture_resolution", "4k")).lower(), 2048)

    blender_bin = shutil.which("blender")
    script_path = Path(__file__).resolve().parent / "blender_postprocess.py"

    if blender_bin and script_path.exists():
        report(
            "retopology_export",
            91,
            f"Headless Blender: {'Quad-Mesh Retopology + ' if quad_retopo else ''}"
            f"{'PBR Baking (' + str(tex_size) + 'px) + ' if bake_pbr else ''}"
            f"Exporting {', '.join(f.upper() for f in formats)}...",
        )
        cmd = [
            blender_bin,
            "--background",
            "--python",
            str(script_path),
            "--",
            "--input",
            str(source_mesh),
            "--output-dir",
            str(out_dir),
            "--quad-retopo",
            "true" if quad_retopo else "false",
            "--target-faces",
            str(target_faces),
            "--bake-pbr",
            "true" if bake_pbr else "false",
            "--tex-size",
            str(tex_size),
            "--formats",
            ",".join(formats),
            "--threads",
            str(hw.cpu_threads),
        ]
        proc = subprocess.run(cmd, capture_output=True, text=True)
        summary_file = out_dir / "postprocess_summary.json"

        if proc.returncode == 0 and summary_file.exists():
            summary = json.loads(summary_file.read_text(encoding="utf-8"))
            exported_paths = [
                out_dir / name for name in summary.get("exported_files", []) if (out_dir / name).exists()
            ]
            # Also include baked PBR PNG maps for download
            for png_name in summary.get("baked_maps", {}).values():
                p = out_dir / png_name
                if p.exists():
                    exported_paths.append(p)

            primary = out_dir / summary.get("primary_file", "model_pbr.glb")
            if not primary.exists() and exported_paths:
                primary = exported_paths[0]

            pbr_labels = [k.capitalize() for k in summary.get("baked_maps", {}).keys()] or ["Albedo"]
            stats_patch: Dict[str, Any] = {
                "vertices": summary.get("vertices", 0),
                "triangles": summary.get("triangles", 0),
                "texture_size": f"{tex_size} × {tex_size}",
                "pbr_maps": pbr_labels,
                "file_size_mb": round(primary.stat().st_size / (1024 * 1024), 2) if primary.exists() else 0.0,
                "topology": (
                    f"Quad-Mesh ({int(summary.get('quad_ratio', 0) * 100)}% quads)"
                    if quad_retopo
                    else "Blender Optimized Mesh"
                ),
            }
            return primary, exported_paths, stats_patch
        else:
            report(
                "retopology_export",
                93,
                f"Blender post-process fell back to trimesh ({proc.stderr[-180:].strip()})",
            )

    # Pure-Python fallback via trimesh
    report("retopology_export", 94, "Packaging multi-format exports via trimesh...")
    loaded = trimesh.load(str(source_mesh), force="scene")
    exported_paths = []
    for fmt in formats:
        if fmt in ("glb", "obj", "stl", "ply"):
            dst = out_dir / f"model.{fmt}"
            try:
                loaded.export(str(dst))
                if dst.exists():
                    exported_paths.append(dst)
            except Exception:
                pass

    primary = out_dir / "model.glb"
    if not primary.exists():
        primary = source_mesh
        exported_paths.insert(0, source_mesh)

    return primary, exported_paths, {
        "file_size_mb": round(primary.stat().st_size / (1024 * 1024), 2)
    }
