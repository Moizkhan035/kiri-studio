import asyncio
import json
import os
import shutil
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional

from fastapi import BackgroundTasks, FastAPI, File, HTTPException, Query, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from pydantic import BaseModel, Field

from database import SCANS_DIR, add_log, get_conn, get_logs, init_db, row_to_scan, utc_now

app = FastAPI(title="KIRI Studio 3D Scanner API", version="1.0.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


class ScanSettings(BaseModel):
    mesh_quality: str = "high"  # low | medium | high | ultra
    texture_resolution: str = "4k"  # 1k | 2k | 4k | 8k
    ai_masking: bool = True
    quad_retopology: bool = False
    target_polycount: int = 50000
    generate_pbr: bool = True
    generate_mesh_from_3dgs: bool = True
    auto_rigging: bool = False
    export_formats: List[str] = Field(default_factory=lambda: ["glb", "obj"])


class CreateScanRequest(BaseModel):
    title: str = Field(..., min_length=1, max_length=120)
    description: str = ""
    mode: str = "photo_scan"  # photo_scan | 3dgs | featureless | lidar
    input_type: str = "photos"  # photos | video | model | depth
    settings: ScanSettings = Field(default_factory=ScanSettings)


class UpdateScanRequest(BaseModel):
    title: Optional[str] = None
    description: Optional[str] = None
    editor_state: Optional[Dict[str, Any]] = None
    settings: Optional[Dict[str, Any]] = None


class WorkerHeartbeatRequest(BaseModel):
    id: str
    name: str
    gpu_name: str
    vram_gb: float = 0.0
    capabilities: List[str] = Field(default_factory=lambda: ["colmap", "openmvs", "gsplat", "rembg", "blender"])
    status: str = "idle"
    current_scan_id: Optional[str] = None


class WorkerProgressRequest(BaseModel):
    status: str  # processing | completed | failed
    stage: str
    progress: int = Field(ge=0, le=100)
    message: Optional[str] = None
    stats: Optional[Dict[str, Any]] = None
    output_file: Optional[str] = None
    error_message: Optional[str] = None


@app.on_event("startup")
def on_startup() -> None:
    init_db()


def active_workers() -> List[Dict[str, Any]]:
    conn = get_conn()
    cutoff = (datetime.now(timezone.utc) - timedelta(seconds=45)).isoformat()
    rows = conn.execute(
        "SELECT * FROM worker_nodes WHERE last_heartbeat >= ? ORDER BY last_heartbeat DESC",
        (cutoff,),
    ).fetchall()
    conn.close()
    return [
        {
            "id": r["id"],
            "name": r["name"],
            "gpu_name": r["gpu_name"],
            "vram_gb": r["vram_gb"],
            "capabilities": json.loads(r["capabilities_json"]),
            "status": r["status"],
            "current_scan_id": r["current_scan_id"],
            "last_heartbeat": r["last_heartbeat"],
        }
        for r in rows
    ]


@app.get("/api/health")
def health() -> Dict[str, Any]:
    workers = active_workers()
    return {
        "status": "ok",
        "service": "kiri-studio-api",
        "gpu_workers_online": len(workers),
        "workers": workers,
        "execution_mode": "gpu_worker" if workers else "local_preview_pipeline",
    }


@app.get("/api/scans")
def list_scans(
    mode: Optional[str] = Query(default=None),
    status: Optional[str] = Query(default=None),
    q: Optional[str] = Query(default=None),
) -> Dict[str, Any]:
    conn = get_conn()
    clauses = []
    params: List[Any] = []
    if mode and mode != "all":
        clauses.append("mode = ?")
        params.append(mode)
    if status and status != "all":
        clauses.append("status = ?")
        params.append(status)
    if q:
        clauses.append("(LOWER(title) LIKE ? OR LOWER(description) LIKE ?)")
        like = f"%{q.lower()}%"
        params.extend([like, like])

    where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""
    rows = conn.execute(
        f"SELECT * FROM scans {where_sql} ORDER BY updated_at DESC",
        params,
    ).fetchall()
    conn.close()
    return {"scans": [row_to_scan(r) for r in rows]}


@app.post("/api/scans")
def create_scan(payload: CreateScanRequest) -> Dict[str, Any]:
    scan_id = f"scan-{uuid.uuid4().hex[:10]}"
    now = utc_now()
    scan_dir = SCANS_DIR / scan_id
    (scan_dir / "input").mkdir(parents=True, exist_ok=True)
    (scan_dir / "output").mkdir(parents=True, exist_ok=True)

    default_editor_state = {
        "crop_sphere": {"enabled": False, "radius": 2.2, "x": 0, "y": 0, "z": 0, "invert": False},
        "plane_slice": {"enabled": False, "axis": "y", "offset": -1.5, "flip": False},
        "transform": {"scale": 1.0, "rotY": 0, "floorAligned": True},
        "material": {"roughness": 0.45, "metalness": 0.05, "normalStrength": 1.0},
    }

    conn = get_conn()
    conn.execute(
        """
        INSERT INTO scans (
            id, title, description, mode, status, stage, progress,
            input_count, input_type, settings_json, stats_json, editor_state_json,
            preset_model, output_file, thumbnail_url, error_message, created_at, updated_at
        ) VALUES (?, ?, ?, ?, 'draft', 'awaiting_upload', 0, 0, ?, ?, ?, ?, NULL, NULL, NULL, NULL, ?, ?)
        """,
        (
            scan_id,
            payload.title.strip(),
            payload.description.strip(),
            payload.mode,
            payload.input_type,
            json.dumps(payload.settings.model_dump()),
            json.dumps({}),
            json.dumps(default_editor_state),
            now,
            now,
        ),
    )
    conn.commit()
    row = conn.execute("SELECT * FROM scans WHERE id = ?", (scan_id,)).fetchone()
    conn.close()

    add_log(scan_id, f"Created {payload.mode} scan project '{payload.title}'.", stage="created")
    return {"scan": row_to_scan(row)}


@app.get("/api/scans/{scan_id}")
def get_scan(scan_id: str) -> Dict[str, Any]:
    conn = get_conn()
    row = conn.execute("SELECT * FROM scans WHERE id = ?", (scan_id,)).fetchone()
    conn.close()
    if not row:
        raise HTTPException(status_code=404, detail="Scan not found")

    scan = row_to_scan(row)
    input_dir = SCANS_DIR / scan_id / "input"
    output_dir = SCANS_DIR / scan_id / "output"
    input_files = sorted([f.name for f in input_dir.iterdir() if f.is_file()]) if input_dir.exists() else []
    output_files = sorted([f.name for f in output_dir.iterdir() if f.is_file()]) if output_dir.exists() else []

    return {
        "scan": scan,
        "input_files": input_files,
        "output_files": output_files,
        "logs": get_logs(scan_id),
    }


@app.patch("/api/scans/{scan_id}")
def update_scan(scan_id: str, payload: UpdateScanRequest) -> Dict[str, Any]:
    conn = get_conn()
    row = conn.execute("SELECT * FROM scans WHERE id = ?", (scan_id,)).fetchone()
    if not row:
        conn.close()
        raise HTTPException(status_code=404, detail="Scan not found")

    updates = []
    params: List[Any] = []
    if payload.title is not None:
        updates.append("title = ?")
        params.append(payload.title.strip())
    if payload.description is not None:
        updates.append("description = ?")
        params.append(payload.description.strip())
    if payload.editor_state is not None:
        updates.append("editor_state_json = ?")
        params.append(json.dumps(payload.editor_state))
    if payload.settings is not None:
        updates.append("settings_json = ?")
        params.append(json.dumps(payload.settings))

    if updates:
        updates.append("updated_at = ?")
        params.append(utc_now())
        params.append(scan_id)
        conn.execute(f"UPDATE scans SET {', '.join(updates)} WHERE id = ?", params)
        conn.commit()

    updated = conn.execute("SELECT * FROM scans WHERE id = ?", (scan_id,)).fetchone()
    conn.close()
    return {"scan": row_to_scan(updated)}


@app.delete("/api/scans/{scan_id}")
def delete_scan(scan_id: str) -> Dict[str, Any]:
    conn = get_conn()
    row = conn.execute("SELECT id FROM scans WHERE id = ?", (scan_id,)).fetchone()
    if not row:
        conn.close()
        raise HTTPException(status_code=404, detail="Scan not found")
    conn.execute("DELETE FROM job_logs WHERE scan_id = ?", (scan_id,))
    conn.execute("DELETE FROM scans WHERE id = ?", (scan_id,))
    conn.commit()
    conn.close()

    scan_dir = SCANS_DIR / scan_id
    if scan_dir.exists():
        shutil.rmtree(scan_dir, ignore_errors=True)
    return {"deleted": scan_id}


MODEL_EXTENSIONS = {".glb", ".gltf", ".obj", ".stl", ".ply", ".usdz"}
IMAGE_EXTENSIONS = {".jpg", ".jpeg", ".png", ".webp", ".heic"}
VIDEO_EXTENSIONS = {".mp4", ".mov", ".webm", ".mkv"}


@app.post("/api/scans/{scan_id}/upload")
async def upload_scan_files(scan_id: str, files: List[UploadFile] = File(...)) -> Dict[str, Any]:
    conn = get_conn()
    row = conn.execute("SELECT * FROM scans WHERE id = ?", (scan_id,)).fetchone()
    if not row:
        conn.close()
        raise HTTPException(status_code=404, detail="Scan not found")

    input_dir = SCANS_DIR / scan_id / "input"
    output_dir = SCANS_DIR / scan_id / "output"
    input_dir.mkdir(parents=True, exist_ok=True)
    output_dir.mkdir(parents=True, exist_ok=True)

    saved_names: List[str] = []
    direct_model_file: Optional[str] = None
    first_image: Optional[str] = None
    detected_type = row["input_type"]

    for f in files:
        safe_name = Path(f.filename or f"file_{uuid.uuid4().hex[:6]}").name
        ext = Path(safe_name).suffix.lower()
        content = await f.read()

        if ext in MODEL_EXTENSIONS:
            dest = output_dir / safe_name
            dest.write_bytes(content)
            direct_model_file = safe_name
            detected_type = "model"
        else:
            dest = input_dir / safe_name
            dest.write_bytes(content)
            if ext in IMAGE_EXTENSIONS and not first_image:
                first_image = safe_name
                detected_type = "photos"
            elif ext in VIDEO_EXTENSIONS:
                detected_type = "video"
        saved_names.append(safe_name)

    total_inputs = len([p for p in input_dir.iterdir() if p.is_file()])
    now = utc_now()

    if direct_model_file:
        stats = {
            "vertices": 0,
            "triangles": 0,
            "texture_size": "Embedded / External",
            "pbr_maps": ["Imported Mesh"],
            "processing_time": "Instant import",
            "file_size_mb": round((output_dir / direct_model_file).stat().st_size / (1024 * 1024), 2),
            "topology": f"Imported {Path(direct_model_file).suffix.upper().lstrip('.')}",
        }
        conn.execute(
            """
            UPDATE scans
            SET status = 'completed', stage = 'completed', progress = 100,
                input_count = ?, input_type = 'model', output_file = ?,
                stats_json = ?, updated_at = ?
            WHERE id = ?
            """,
            (max(total_inputs, 1), direct_model_file, json.dumps(stats), now, scan_id),
        )
        conn.commit()
        conn.close()
        add_log(scan_id, f"Imported 3D asset '{direct_model_file}' directly into studio.", stage="completed")
    else:
        thumb = row["thumbnail_url"]
        if not thumb and first_image:
            thumb = f"/api/scans/{scan_id}/files/input/{first_image}"
        conn.execute(
            """
            UPDATE scans
            SET input_count = ?, input_type = ?, thumbnail_url = ?, stage = 'files_uploaded', updated_at = ?
            WHERE id = ?
            """,
            (total_inputs, detected_type, thumb, now, scan_id),
        )
        conn.commit()
        conn.close()
        add_log(scan_id, f"Uploaded {len(saved_names)} file(s) ({total_inputs} total in dataset).", stage="upload")

    return get_scan(scan_id)


async def run_local_preview_pipeline(scan_id: str) -> None:
    """
    Runs when no NVIDIA GPU worker is attached yet so the full end-to-end UX
    (queue stages, live logs, 3D studio inspection & export) works out of the box.
    Once a Phase 2 Docker GPU Worker connects via /api/workers/heartbeat, jobs are
    dispatched to the real CUDA pipeline instead.
    """
    conn = get_conn()
    row = conn.execute("SELECT * FROM scans WHERE id = ?", (scan_id,)).fetchone()
    conn.close()
    if not row:
        return

    mode = row["mode"]
    settings = json.loads(row["settings_json"])
    input_count = max(row["input_count"], 1)

    stages_by_mode = {
        "photo_scan": [
            ("extracting_frames", 12, f"Validating {input_count} input images & EXIF focal lengths"),
            ("ai_masking", 26, "Running AI Object Masking (BiRefNet foreground segmentation)" if settings.get("ai_masking") else "Skipping AI Object Masking"),
            ("colmap_sfm", 48, "COLMAP Feature Extraction & Sparse Structure-from-Motion bundle adjustment"),
            ("dense_mvs", 70, f"OpenMVS Dense Point Cloud & Surface Reconstruction ({settings.get('mesh_quality', 'high')} quality)"),
            ("texturing_pbr", 86, f"Baking {settings.get('texture_resolution', '4k').upper()} UVs & PBR Maps (Albedo, Normal, Roughness, AO)"),
            ("retopology_export", 96, "Quad-Mesh Retopology & packaging multi-format exports" if settings.get("quad_retopology") else "Optimizing mesh & packaging exports"),
        ],
        "3dgs": [
            ("extracting_frames", 14, "Extracting sharp keyframes & running blur rejection filter"),
            ("colmap_sfm", 34, "Estimating 6-DoF camera trajectory with COLMAP SfM"),
            ("training_3dgs", 68, "Training 3D Gaussian Splatting radiance field (gsplat 30k iterations)"),
            ("mesh_extraction", 86, "Extracting surface mesh from Gaussians (3DGS-to-Mesh)" if settings.get("generate_mesh_from_3dgs") else "Pruning low-opacity Gaussians"),
            ("retopology_export", 96, "Compressing .PLY splat + GLB companion mesh"),
        ],
        "featureless": [
            ("ai_masking", 20, "Isolating shiny/reflective object silhouettes with AI Masking"),
            ("colmap_sfm", 42, "Calibrating camera poses across low-texture surfaces"),
            ("neural_surface", 74, "Neural Surface Reconstruction (2DGS / SDF specular solver)"),
            ("texturing_pbr", 92, f"Extracting clean mesh + {settings.get('texture_resolution', '4k').upper()} PBR specular/roughness maps"),
        ],
        "lidar": [
            ("depth_fusion", 35, "Fusing depth keyframes into TSDF volumetric grid"),
            ("mesh_extraction", 70, "Marching Cubes surface extraction & floor plane detection"),
            ("retopology_export", 95, "Aligning metric scale & exporting spatial mesh"),
        ],
    }

    preset_by_mode = {
        "photo_scan": "sculpt_bust",
        "3dgs": "splat_artifact",
        "featureless": "ceramic_vessel",
        "lidar": "lidar_room",
    }

    steps = stages_by_mode.get(mode, stages_by_mode["photo_scan"])
    add_log(
        scan_id,
        "No external NVIDIA GPU worker online — running Local Preview Pipeline. Connect the Phase 2 Docker CUDA worker for real reconstruction.",
        stage="queued",
        level="warn",
    )

    for stage_name, pct, msg in steps:
        await asyncio.sleep(1.1)
        conn = get_conn()
        exists = conn.execute("SELECT id FROM scans WHERE id = ?", (scan_id,)).fetchone()
        if not exists:
            conn.close()
            return
        conn.execute(
            "UPDATE scans SET status = 'processing', stage = ?, progress = ?, updated_at = ? WHERE id = ?",
            (stage_name, pct, utc_now(), scan_id),
        )
        conn.commit()
        conn.close()
        add_log(scan_id, msg, stage=stage_name)

    await asyncio.sleep(0.8)
    quality_tris = {"low": 15000, "medium": 35000, "high": 65000, "ultra": 120000}
    tris = settings.get("target_polycount") if settings.get("quad_retopology") else quality_tris.get(settings.get("mesh_quality", "high"), 50000)
    tex_map = {"1k": "1024 × 1024", "2k": "2048 × 2048", "4k": "4096 × 4096", "8k": "8192 × 8192"}

    stats = {
        "vertices": int(tris * 0.52),
        "triangles": int(tris),
        "texture_size": tex_map.get(settings.get("texture_resolution", "4k"), "4096 × 4096"),
        "pbr_maps": ["Albedo", "Normal", "Roughness", "AO"] if settings.get("generate_pbr") else ["Albedo"],
        "processing_time": "Preview Pipeline (8s)",
        "file_size_mb": round(max(4.2, tris / 3200.0), 1),
        "topology": "Quad-Mesh" if settings.get("quad_retopology") else ("3DGS + Mesh" if mode == "3dgs" else "Triangulated Mesh"),
        "pipeline_engine": "local_preview",
    }

    conn = get_conn()
    conn.execute(
        """
        UPDATE scans
        SET status = 'completed', stage = 'completed', progress = 100,
            preset_model = COALESCE(preset_model, ?), stats_json = ?, updated_at = ?
        WHERE id = ?
        """,
        (preset_by_mode.get(mode, "sculpt_bust"), json.dumps(stats), utc_now(), scan_id),
    )
    conn.commit()
    conn.close()
    add_log(scan_id, "Reconstruction complete — ready to inspect, crop, and export in 3D Studio.", stage="completed")


@app.post("/api/scans/{scan_id}/start")
async def start_scan(scan_id: str, background_tasks: BackgroundTasks) -> Dict[str, Any]:
    conn = get_conn()
    row = conn.execute("SELECT * FROM scans WHERE id = ?", (scan_id,)).fetchone()
    if not row:
        conn.close()
        raise HTTPException(status_code=404, detail="Scan not found")

    workers = active_workers()
    now = utc_now()
    conn.execute(
        "UPDATE scans SET status = 'queued', stage = 'queued', progress = 3, error_message = NULL, updated_at = ? WHERE id = ?",
        (now, scan_id),
    )
    conn.commit()
    conn.close()

    if workers:
        add_log(scan_id, f"Queued for GPU worker ({workers[0]['gpu_name']}).", stage="queued")
    else:
        background_tasks.add_task(run_local_preview_pipeline, scan_id)

    return get_scan(scan_id)


@app.get("/api/scans/{scan_id}/files/{kind}/{filename}")
def get_scan_file(scan_id: str, kind: str, filename: str) -> FileResponse:
    if kind not in ("input", "output"):
        raise HTTPException(status_code=400, detail="Invalid file kind")
    safe_name = Path(filename).name
    path = SCANS_DIR / scan_id / kind / safe_name
    if not path.exists() or not path.is_file():
        raise HTTPException(status_code=404, detail="File not found")
    return FileResponse(str(path), filename=safe_name)


# --- Phase 2 GPU Worker Protocol Endpoints ---


@app.post("/api/workers/heartbeat")
def worker_heartbeat(payload: WorkerHeartbeatRequest) -> Dict[str, Any]:
    conn = get_conn()
    conn.execute(
        """
        INSERT INTO worker_nodes (id, name, gpu_name, vram_gb, capabilities_json, status, current_scan_id, last_heartbeat)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            name = excluded.name,
            gpu_name = excluded.gpu_name,
            vram_gb = excluded.vram_gb,
            capabilities_json = excluded.capabilities_json,
            status = excluded.status,
            current_scan_id = excluded.current_scan_id,
            last_heartbeat = excluded.last_heartbeat
        """,
        (
            payload.id,
            payload.name,
            payload.gpu_name,
            payload.vram_gb,
            json.dumps(payload.capabilities),
            payload.status,
            payload.current_scan_id,
            utc_now(),
        ),
    )
    conn.commit()
    conn.close()
    return {"ok": True}


@app.post("/api/workers/claim")
def worker_claim_job(worker_id: str = Query(...)) -> Dict[str, Any]:
    conn = get_conn()
    row = conn.execute(
        "SELECT * FROM scans WHERE status = 'queued' ORDER BY created_at ASC LIMIT 1"
    ).fetchone()
    if not row:
        conn.close()
        return {"job": None}

    scan_id = row["id"]
    now = utc_now()
    conn.execute(
        "UPDATE scans SET status = 'processing', stage = 'claimed_by_gpu', progress = 5, updated_at = ? WHERE id = ?",
        (now, scan_id),
    )
    conn.execute(
        "UPDATE worker_nodes SET status = 'busy', current_scan_id = ?, last_heartbeat = ? WHERE id = ?",
        (scan_id, now, worker_id),
    )
    conn.commit()
    claimed = conn.execute("SELECT * FROM scans WHERE id = ?", (scan_id,)).fetchone()
    conn.close()

    add_log(scan_id, f"Job claimed by GPU worker '{worker_id}'.", stage="claimed_by_gpu")
    return {"job": row_to_scan(claimed)}


@app.post("/api/workers/jobs/{scan_id}/progress")
def worker_update_progress(scan_id: str, payload: WorkerProgressRequest) -> Dict[str, Any]:
    conn = get_conn()
    row = conn.execute("SELECT * FROM scans WHERE id = ?", (scan_id,)).fetchone()
    if not row:
        conn.close()
        raise HTTPException(status_code=404, detail="Scan not found")

    updates = ["status = ?", "stage = ?", "progress = ?", "updated_at = ?"]
    params: List[Any] = [payload.status, payload.stage, payload.progress, utc_now()]

    if payload.stats is not None:
        updates.append("stats_json = ?")
        params.append(json.dumps(payload.stats))
    if payload.output_file is not None:
        updates.append("output_file = ?")
        params.append(payload.output_file)
    if payload.error_message is not None:
        updates.append("error_message = ?")
        params.append(payload.error_message)

    params.append(scan_id)
    conn.execute(f"UPDATE scans SET {', '.join(updates)} WHERE id = ?", params)
    conn.commit()
    conn.close()

    if payload.message:
        level = "error" if payload.status == "failed" else "info"
        add_log(scan_id, payload.message, stage=payload.stage, level=level)

    return {"ok": True}


@app.get("/api/workers/jobs/{scan_id}/inputs")
def worker_list_inputs(scan_id: str) -> Dict[str, Any]:
    input_dir = SCANS_DIR / scan_id / "input"
    if not input_dir.exists():
        raise HTTPException(status_code=404, detail="Scan input directory not found")
    files = sorted([f.name for f in input_dir.iterdir() if f.is_file()])
    return {
        "scan_id": scan_id,
        "files": [
            {"filename": name, "url": f"/api/scans/{scan_id}/files/input/{name}"}
            for name in files
        ],
    }


@app.post("/api/workers/jobs/{scan_id}/upload-result")
async def worker_upload_result(
    scan_id: str,
    file: UploadFile = File(...),
    primary: bool = Query(default=True),
) -> Dict[str, Any]:
    conn = get_conn()
    row = conn.execute("SELECT id FROM scans WHERE id = ?", (scan_id,)).fetchone()
    if not row:
        conn.close()
        raise HTTPException(status_code=404, detail="Scan not found")

    output_dir = SCANS_DIR / scan_id / "output"
    output_dir.mkdir(parents=True, exist_ok=True)
    safe_name = Path(file.filename or "model.glb").name
    dest = output_dir / safe_name
    dest.write_bytes(await file.read())

    if primary:
        conn.execute(
            "UPDATE scans SET output_file = ?, updated_at = ? WHERE id = ?",
            (safe_name, utc_now(), scan_id),
        )
        conn.commit()
    conn.close()

    add_log(scan_id, f"Worker uploaded reconstructed asset '{safe_name}'.", stage="upload_result")
    return {"ok": True, "filename": safe_name, "size_bytes": dest.stat().st_size}


class ReprocessRequest(BaseModel):
    quad_retopology: bool = True
    target_polycount: int = 40000
    generate_pbr: bool = True
    texture_resolution: str = "4k"
    export_formats: List[str] = Field(default_factory=lambda: ["glb", "usdz", "fbx", "obj", "stl", "ply"])


@app.post("/api/scans/{scan_id}/reprocess")
async def reprocess_scan(
    scan_id: str,
    payload: ReprocessRequest,
    background_tasks: BackgroundTasks,
) -> Dict[str, Any]:
    conn = get_conn()
    row = conn.execute("SELECT * FROM scans WHERE id = ?", (scan_id,)).fetchone()
    if not row:
        conn.close()
        raise HTTPException(status_code=404, detail="Scan not found")

    settings = json.loads(row["settings_json"])
    settings.update(payload.model_dump())

    workers = active_workers()
    now = utc_now()
    conn.execute(
        """
        UPDATE scans
        SET settings_json = ?, status = 'queued', stage = 'retopology_export', progress = 10, updated_at = ?
        WHERE id = ?
        """,
        (json.dumps(settings), now, scan_id),
    )
    conn.commit()
    conn.close()

    add_log(
        scan_id,
        f"Queued Step 3A Pro Post-Process (Quad={payload.quad_retopology}, {payload.target_polycount:,} faces, "
        f"{payload.texture_resolution.upper()} PBR, formats={','.join(payload.export_formats).upper()}).",
        stage="retopology_export",
    )

    if not workers:
        background_tasks.add_task(run_local_preview_pipeline, scan_id)

    return get_scan(scan_id)


