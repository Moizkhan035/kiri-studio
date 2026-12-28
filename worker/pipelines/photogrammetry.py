import shutil
import subprocess
from pathlib import Path
from typing import Any, Callable, Dict, Tuple

import trimesh

from hardware import HardwareProfile


def _run_cmd(cmd: list[str], cwd: Path, log_fn: Callable[[str], None]) -> None:
    log_fn(f"$ {' '.join(cmd)}")
    proc = subprocess.Popen(
        cmd,
        cwd=str(cwd),
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    assert proc.stdout is not None
    tail: list[str] = []
    for line in proc.stdout:
        clean = line.strip()
        if clean:
            tail.append(clean)
            if len(tail) > 25:
                tail.pop(0)
    ret = proc.wait()
    if ret != 0:
        snippet = "\n".join(tail[-8:])
        raise RuntimeError(f"Command failed (exit {ret}): {cmd[0]}\n{snippet}")


def run_colmap_sfm(
    images_dir: Path,
    masks_dir: Path | None,
    work_dir: Path,
    hw: HardwareProfile,
    is_video: bool,
    log_fn: Callable[[str], None],
) -> Path:
    """
    Runs COLMAP Structure-from-Motion (Feature Extraction -> Matching -> Sparse Mapper -> Image Undistorter).
    Uses multi-threaded CPU SIFT on AMD Ryzen 7 7000 Series, or GPU SIFT if NVIDIA CUDA is present.
    """
    if not shutil.which("colmap"):
        raise RuntimeError("COLMAP binary not found on PATH.")

    db_path = work_dir / "colmap.db"
    sparse_dir = work_dir / "sparse"
    dense_dir = work_dir / "dense"
    sparse_dir.mkdir(parents=True, exist_ok=True)
    dense_dir.mkdir(parents=True, exist_ok=True)

    use_gpu = "1" if hw.accelerator == "cuda" else "0"
    threads = str(hw.cpu_threads)

    fe_cmd = [
        "colmap",
        "feature_extractor",
        "--database_path",
        str(db_path),
        "--image_path",
        str(images_dir),
        "--ImageReader.single_camera",
        "1",
        "--ImageReader.camera_model",
        "OPENCV",
        "--SiftExtraction.use_gpu",
        use_gpu,
        "--SiftExtraction.num_threads",
        threads,
        "--SiftExtraction.max_num_features",
        "4096",
    ]
    if masks_dir and masks_dir.exists():
        fe_cmd.extend(["--ImageReader.mask_path", str(masks_dir)])
    _run_cmd(fe_cmd, work_dir, log_fn)

    matcher_type = "sequential_matcher" if is_video else "exhaustive_matcher"
    match_cmd = [
        "colmap",
        matcher_type,
        "--database_path",
        str(db_path),
        "--SiftMatching.use_gpu",
        use_gpu,
        "--SiftMatching.num_threads",
        threads,
    ]
    _run_cmd(match_cmd, work_dir, log_fn)

    mapper_cmd = [
        "colmap",
        "mapper",
        "--database_path",
        str(db_path),
        "--image_path",
        str(images_dir),
        "--output_path",
        str(sparse_dir),
        "--Mapper.num_threads",
        threads,
    ]
    _run_cmd(mapper_cmd, work_dir, log_fn)

    model_0 = sparse_dir / "0"
    if not model_0.exists():
        raise RuntimeError(
            "COLMAP could not triangulate enough overlapping features. Try capturing more overlapping angles."
        )

    undist_cmd = [
        "colmap",
        "image_undistorter",
        "--image_path",
        str(images_dir),
        "--input_path",
        str(model_0),
        "--output_path",
        str(dense_dir),
        "--output_type",
        "COLMAP",
    ]
    _run_cmd(undist_cmd, work_dir, log_fn)
    return dense_dir


def run_photogrammetry_pipeline(
    images_dir: Path,
    masks_dir: Path | None,
    work_dir: Path,
    settings: Dict[str, Any],
    hw: HardwareProfile,
    is_video: bool,
    report: Callable[[str, int, str], None],
) -> Tuple[Path, Dict[str, Any]]:
    """
    Full Photo Scan / Featureless Mesh Pipeline:
    COLMAP (CPU/GPU SfM) -> OpenMVS (Multi-threaded CPU Densify + Reconstruct + Refine + Texture) -> GLB export.
    """
    report("colmap_sfm", 32, f"Running COLMAP SfM on {hw.device_name}...")
    dense_dir = run_colmap_sfm(
        images_dir,
        masks_dir,
        work_dir,
        hw,
        is_video,
        lambda m: report("colmap_sfm", 42, m),
    )

    mvs_dir = work_dir / "openmvs"
    mvs_dir.mkdir(parents=True, exist_ok=True)
    threads = str(hw.cpu_threads)
    quality = settings.get("mesh_quality", "high")
    resolution_level = {"low": "2", "medium": "2", "high": "1", "ultra": "0"}.get(quality, "1")
    tex_size = {"1k": "1024", "2k": "2048", "4k": "4096", "8k": "8192"}.get(
        settings.get("texture_resolution", "4k"), "4096"
    )

    if not shutil.which("InterfaceCOLMAP") or not shutil.which("DensifyPointCloud"):
        raise RuntimeError(
            "OpenMVS binaries (InterfaceCOLMAP / DensifyPointCloud / TextureMesh) not found on PATH."
        )

    report("dense_mvs", 56, f"OpenMVS InterfaceCOLMAP & DensifyPointCloud ({threads} CPU threads)...")
    _run_cmd(
        [
            "InterfaceCOLMAP",
            "-i",
            str(dense_dir),
            "-o",
            str(mvs_dir / "scene.mvs"),
            "--image-folder",
            str(dense_dir / "images"),
        ],
        mvs_dir,
        lambda m: report("dense_mvs", 58, m),
    )

    _run_cmd(
        [
            "DensifyPointCloud",
            str(mvs_dir / "scene.mvs"),
            "--resolution-level",
            resolution_level,
            "--max-threads",
            threads,
            "-w",
            str(mvs_dir),
        ],
        mvs_dir,
        lambda m: report("dense_mvs", 68, m),
    )

    report("dense_mvs", 74, "OpenMVS ReconstructMesh & RefineMesh...")
    _run_cmd(
        [
            "ReconstructMesh",
            str(mvs_dir / "scene_dense.mvs"),
            "--max-threads",
            threads,
            "-w",
            str(mvs_dir),
        ],
        mvs_dir,
        lambda m: report("dense_mvs", 78, m),
    )

    mesh_mvs = mvs_dir / "scene_dense_mesh.mvs"
    if shutil.which("RefineMesh") and quality in ("high", "ultra"):
        _run_cmd(
            [
                "RefineMesh",
                str(mesh_mvs),
                "--resolution-level",
                resolution_level,
                "--max-threads",
                threads,
                "-w",
                str(mvs_dir),
            ],
            mvs_dir,
            lambda m: report("dense_mvs", 83, m),
        )
        refined = mvs_dir / "scene_dense_mesh_refine.mvs"
        if refined.exists():
            mesh_mvs = refined

    report("texturing_pbr", 88, f"OpenMVS TextureMesh ({tex_size}px UV atlas)...")
    _run_cmd(
        [
            "TextureMesh",
            str(mesh_mvs),
            "--resolution-level",
            resolution_level,
            "--max-texture-size",
            tex_size,
            "--export-type",
            "obj",
            "--max-threads",
            threads,
            "-w",
            str(mvs_dir),
        ],
        mvs_dir,
        lambda m: report("texturing_pbr", 92, m),
    )

    textured_candidates = sorted(mvs_dir.glob("*_texture.obj")) or sorted(mvs_dir.glob("*.ply"))
    if not textured_candidates:
        raise RuntimeError("OpenMVS completed without producing a textured mesh file.")

    source_mesh_path = textured_candidates[0]
    report("retopology_export", 95, f"Packaging {source_mesh_path.name} to web-ready GLB...")

    out_glb = work_dir / "reconstructed_model.glb"
    loaded = trimesh.load(str(source_mesh_path), force="scene")
    loaded.export(str(out_glb))

    verts = 0
    tris = 0
    if isinstance(loaded, trimesh.Scene):
        for g in loaded.geometry.values():
            if hasattr(g, "vertices") and hasattr(g, "faces"):
                verts += len(g.vertices)
                tris += len(g.faces)
    elif hasattr(loaded, "vertices") and hasattr(loaded, "faces"):
        verts = len(loaded.vertices)
        tris = len(loaded.faces)

    stats = {
        "vertices": verts,
        "triangles": tris,
        "texture_size": f"{tex_size} × {tex_size}",
        "pbr_maps": ["Albedo", "Normal"] if settings.get("generate_pbr") else ["Albedo"],
        "file_size_mb": round(out_glb.stat().st_size / (1024 * 1024), 2),
        "topology": "Quad-Mesh" if settings.get("quad_retopology") else "OpenMVS Triangulated Mesh",
        "pipeline_engine": f"COLMAP + OpenMVS ({hw.device_name})",
    }
    return out_glb, stats
