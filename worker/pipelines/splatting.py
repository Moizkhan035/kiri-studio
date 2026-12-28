import os
import shutil
import subprocess
from pathlib import Path
from typing import Any, Callable, Dict, Tuple

from hardware import HardwareProfile
from pipelines.photogrammetry import run_colmap_sfm, run_photogrammetry_pipeline


def run_3dgs_pipeline(
    images_dir: Path,
    masks_dir: Path | None,
    work_dir: Path,
    settings: Dict[str, Any],
    hw: HardwareProfile,
    is_video: bool,
    report: Callable[[str, int, str], None],
) -> Tuple[Path, Dict[str, Any]]:
    """
    3D Gaussian Splatting pipeline using OpenSplat (portable C++ 3DGS trainer supporting
    AMD Ryzen CPU, AMD ROCm/HIP, and NVIDIA CUDA).
    If `generate_mesh_from_3dgs` is enabled and OpenMVS is present, also extracts a
    companion .glb mesh for the Studio editor.
    """
    if not shutil.which("opensplat"):
        report(
            "training_3dgs",
            30,
            "OpenSplat binary not found — falling back to COLMAP + OpenMVS surface reconstruction.",
        )
        return run_photogrammetry_pipeline(images_dir, masks_dir, work_dir, settings, hw, is_video, report)

    report("colmap_sfm", 28, f"Estimating camera poses with COLMAP ({hw.device_name})...")
    dense_dir = run_colmap_sfm(
        images_dir,
        masks_dir,
        work_dir,
        hw,
        is_video,
        lambda m: report("colmap_sfm", 40, m),
    )

    default_iters = 5000 if hw.accelerator == "cpu" else 20000
    iterations = int(os.environ.get("SPLATS_ITERS") or default_iters)
    downscale = "2" if hw.accelerator == "cpu" else "1"
    out_ply = work_dir / "gaussian_splat.ply"

    report(
        "training_3dgs",
        52,
        f"Training 3D Gaussian Splatting via OpenSplat ({iterations} iters on {hw.device_name})...",
    )
    cmd = [
        "opensplat",
        str(dense_dir),
        "-n",
        str(iterations),
        "-d",
        downscale,
        "-o",
        str(out_ply),
    ]
    proc = subprocess.run(cmd, cwd=str(work_dir), capture_output=True, text=True)
    if proc.returncode != 0 or not out_ply.exists():
        raise RuntimeError(f"OpenSplat failed: {proc.stderr[-400:]}")

    size_mb = round(out_ply.stat().st_size / (1024 * 1024), 2)
    stats: Dict[str, Any] = {
        "vertices": 0,
        "triangles": 0,
        "texture_size": "3DGS Spherical Harmonics",
        "pbr_maps": ["3D Gaussian Splats"],
        "file_size_mb": size_mb,
        "topology": "3D Gaussian Splat (.PLY)",
        "pipeline_engine": f"COLMAP + OpenSplat ({hw.device_name})",
    }

    if settings.get("generate_mesh_from_3dgs") and shutil.which("DensifyPointCloud"):
        report("mesh_extraction", 82, "Running 3DGS-to-Mesh companion extraction via OpenMVS...")
        mesh_glb, mesh_stats = run_photogrammetry_pipeline(
            images_dir, masks_dir, work_dir / "mesh_companion", settings, hw, is_video, report
        )
        mesh_stats["topology"] = "3DGS + Extracted Mesh"
        mesh_stats["pipeline_engine"] = f"OpenSplat + OpenMVS ({hw.device_name})"
        return mesh_glb, mesh_stats

    return out_ply, stats
