import json
import os
import sqlite3
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional

BASE_DIR = Path(__file__).resolve().parent
DATA_DIR = BASE_DIR / "data"
SCANS_DIR = DATA_DIR / "scans"
DB_PATH = DATA_DIR / "kiri_studio.db"


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def get_conn() -> sqlite3.Connection:
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    SCANS_DIR.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(DB_PATH), check_same_thread=False)
    conn.row_factory = sqlite3.Row
    return conn


def init_db() -> None:
    conn = get_conn()
    cur = conn.cursor()

    cur.execute(
        """
        CREATE TABLE IF NOT EXISTS scans (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            description TEXT DEFAULT '',
            mode TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'draft',
            stage TEXT NOT NULL DEFAULT 'created',
            progress INTEGER NOT NULL DEFAULT 0,
            input_count INTEGER NOT NULL DEFAULT 0,
            input_type TEXT NOT NULL DEFAULT 'photos',
            settings_json TEXT NOT NULL,
            stats_json TEXT NOT NULL,
            editor_state_json TEXT NOT NULL,
            preset_model TEXT DEFAULT NULL,
            output_file TEXT DEFAULT NULL,
            thumbnail_url TEXT DEFAULT NULL,
            error_message TEXT DEFAULT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        )
        """
    )

    cur.execute(
        """
        CREATE TABLE IF NOT EXISTS job_logs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            scan_id TEXT NOT NULL,
            level TEXT NOT NULL DEFAULT 'info',
            stage TEXT NOT NULL DEFAULT 'system',
            message TEXT NOT NULL,
            created_at TEXT NOT NULL,
            FOREIGN KEY (scan_id) REFERENCES scans(id) ON DELETE CASCADE
        )
        """
    )

    cur.execute(
        """
        CREATE TABLE IF NOT EXISTS worker_nodes (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            gpu_name TEXT NOT NULL,
            vram_gb REAL NOT NULL DEFAULT 0,
            capabilities_json TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'idle',
            current_scan_id TEXT DEFAULT NULL,
            last_heartbeat TEXT NOT NULL
        )
        """
    )

    conn.commit()
    seed_demo_scans(conn)
    conn.close()


def seed_demo_scans(conn: sqlite3.Connection) -> None:
    cur = conn.cursor()
    cur.execute("SELECT COUNT(*) FROM scans")
    count = cur.fetchone()[0]
    if count > 0:
        return

    now = utc_now()
    demos = [
        {
            "id": "demo-photogrammetry-bust",
            "title": "Classical Relic Bust",
            "description": "High-detail turntable photogrammetry capture with 4K PBR maps and quad retopology.",
            "mode": "photo_scan",
            "status": "completed",
            "stage": "completed",
            "progress": 100,
            "input_count": 78,
            "input_type": "photos",
            "preset_model": "sculpt_bust",
            "settings": {
                "mesh_quality": "high",
                "texture_resolution": "4k",
                "ai_masking": True,
                "quad_retopology": True,
                "target_polycount": 45000,
                "generate_pbr": True,
                "generate_mesh_from_3dgs": False,
                "auto_rigging": False,
                "export_formats": ["glb", "obj", "fbx"],
            },
            "stats": {
                "vertices": 24860,
                "triangles": 49120,
                "texture_size": "4096 × 4096",
                "pbr_maps": ["Albedo", "Normal", "Roughness", "AO"],
                "processing_time": "2m 44s",
                "file_size_mb": 18.4,
                "topology": "Quad-Dominant",
            },
        },
        {
            "id": "demo-3dgs-sneaker",
            "title": "Urban Trail Sneaker (3DGS + Mesh)",
            "description": "42-second handheld orbit video reconstructed with 3D Gaussian Splatting and Mesh Extraction.",
            "mode": "3dgs",
            "status": "completed",
            "stage": "completed",
            "progress": 100,
            "input_count": 140,
            "input_type": "video",
            "preset_model": "splat_artifact",
            "settings": {
                "mesh_quality": "high",
                "texture_resolution": "4k",
                "ai_masking": True,
                "quad_retopology": False,
                "target_polycount": 80000,
                "generate_pbr": True,
                "generate_mesh_from_3dgs": True,
                "auto_rigging": False,
                "export_formats": ["ply", "glb", "obj"],
            },
            "stats": {
                "vertices": 184200,
                "triangles": 64200,
                "splat_count": 184200,
                "texture_size": "4096 × 4096",
                "pbr_maps": ["Albedo", "Normal", "Roughness"],
                "processing_time": "3m 18s",
                "file_size_mb": 34.2,
                "topology": "3DGS + Extracted Mesh",
            },
        },
        {
            "id": "demo-featureless-ceramic",
            "title": "Glazed Studio Vessel (NSR)",
            "description": "Glossy reflective ceramic object reconstructed via Featureless Neural Surface Reconstruction.",
            "mode": "featureless",
            "status": "completed",
            "stage": "completed",
            "progress": 100,
            "input_count": 64,
            "input_type": "photos",
            "preset_model": "ceramic_vessel",
            "settings": {
                "mesh_quality": "ultra",
                "texture_resolution": "4k",
                "ai_masking": True,
                "quad_retopology": True,
                "target_polycount": 32000,
                "generate_pbr": True,
                "generate_mesh_from_3dgs": False,
                "auto_rigging": False,
                "export_formats": ["glb", "stl", "usdz"],
            },
            "stats": {
                "vertices": 16440,
                "triangles": 32880,
                "texture_size": "4096 × 4096",
                "pbr_maps": ["Albedo", "Normal", "Roughness", "Metalness"],
                "processing_time": "4m 05s",
                "file_size_mb": 14.1,
                "topology": "Clean Quads",
            },
        },
        {
            "id": "demo-lidar-studio",
            "title": "Architect Loft Room Scan",
            "description": "Depth & LiDAR spatial room layout with metric floor plan alignment and wall geometry.",
            "mode": "lidar",
            "status": "completed",
            "stage": "completed",
            "progress": 100,
            "input_count": 1,
            "input_type": "depth",
            "preset_model": "lidar_room",
            "settings": {
                "mesh_quality": "medium",
                "texture_resolution": "2k",
                "ai_masking": False,
                "quad_retopology": False,
                "target_polycount": 25000,
                "generate_pbr": False,
                "generate_mesh_from_3dgs": False,
                "auto_rigging": False,
                "export_formats": ["glb", "obj", "usdz"],
            },
            "stats": {
                "vertices": 12480,
                "triangles": 24100,
                "texture_size": "2048 × 2048",
                "pbr_maps": ["Albedo"],
                "processing_time": "0m 28s",
                "file_size_mb": 6.8,
                "topology": "Metric Spatial Mesh",
            },
        },
    ]

    default_editor_state = {
        "crop_sphere": {"enabled": False, "radius": 2.2, "x": 0, "y": 0, "z": 0, "invert": False},
        "plane_slice": {"enabled": False, "axis": "y", "offset": -1.5, "flip": False},
        "transform": {"scale": 1.0, "rotY": 0, "floorAligned": True},
        "material": {"roughness": 0.48, "metalness": 0.08, "normalStrength": 1.0},
    }

    for item in demos:
        cur.execute(
            """
            INSERT INTO scans (
                id, title, description, mode, status, stage, progress,
                input_count, input_type, settings_json, stats_json, editor_state_json,
                preset_model, output_file, thumbnail_url, error_message, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                item["id"],
                item["title"],
                item["description"],
                item["mode"],
                item["status"],
                item["stage"],
                item["progress"],
                item["input_count"],
                item["input_type"],
                json.dumps(item["settings"]),
                json.dumps(item["stats"]),
                json.dumps(default_editor_state),
                item["preset_model"],
                None,
                None,
                None,
                now,
                now,
            ),
        )
        cur.execute(
            """
            INSERT INTO job_logs (scan_id, level, stage, message, created_at)
            VALUES (?, 'info', 'completed', ?, ?)
            """,
            (
                item["id"],
                f"Sample scan ready ({item['stats']['topology']}, {item['stats']['triangles']:,} tris).",
                now,
            ),
        )

    conn.commit()


def row_to_scan(row: sqlite3.Row) -> Dict[str, Any]:
    return {
        "id": row["id"],
        "title": row["title"],
        "description": row["description"],
        "mode": row["mode"],
        "status": row["status"],
        "stage": row["stage"],
        "progress": row["progress"],
        "input_count": row["input_count"],
        "input_type": row["input_type"],
        "settings": json.loads(row["settings_json"]),
        "stats": json.loads(row["stats_json"]),
        "editor_state": json.loads(row["editor_state_json"]),
        "preset_model": row["preset_model"],
        "output_file": row["output_file"],
        "thumbnail_url": row["thumbnail_url"],
        "error_message": row["error_message"],
        "created_at": row["created_at"],
        "updated_at": row["updated_at"],
    }


def add_log(scan_id: str, message: str, stage: str = "system", level: str = "info") -> None:
    conn = get_conn()
    conn.execute(
        "INSERT INTO job_logs (scan_id, level, stage, message, created_at) VALUES (?, ?, ?, ?, ?)",
        (scan_id, level, stage, message, utc_now()),
    )
    conn.commit()
    conn.close()


def get_logs(scan_id: str, limit: int = 80) -> List[Dict[str, Any]]:
    conn = get_conn()
    rows = conn.execute(
        "SELECT id, scan_id, level, stage, message, created_at FROM job_logs WHERE scan_id = ? ORDER BY id DESC LIMIT ?",
        (scan_id, limit),
    ).fetchall()
    conn.close()
    return [dict(r) for r in reversed(rows)]
