import argparse
import os
import shutil
import tempfile
import threading
import time
import traceback
from pathlib import Path
from typing import Any, Dict

import requests

from hardware import HardwareProfile, detect_hardware
from pipelines.photogrammetry import run_photogrammetry_pipeline
from pipelines.postprocess import run_pro_postprocess
from pipelines.preprocess import VIDEO_EXTS, prepare_images_and_masks
from pipelines.splatting import run_3dgs_pipeline


class KiriWorkerClient:
    def __init__(self, api_url: str, worker_id: str, hw: HardwareProfile) -> None:
        self.api_url = api_url.rstrip("/")
        self.worker_id = worker_id
        self.hw = hw
        self.current_scan_id: str | None = None
        self.status = "idle"
        self.session = requests.Session()

    def send_heartbeat(self) -> None:
        payload = {
            "id": self.worker_id,
            "name": self.worker_id,
            "gpu_name": self.hw.device_name,
            "vram_gb": self.hw.vram_gb,
            "capabilities": self.hw.capabilities,
            "status": self.status,
            "current_scan_id": self.current_scan_id,
        }
        try:
            self.session.post(f"{self.api_url}/api/workers/heartbeat", json=payload, timeout=5)
        except Exception:
            pass

    def claim_job(self) -> Dict[str, Any] | None:
        res = self.session.post(
            f"{self.api_url}/api/workers/claim",
            params={"worker_id": self.worker_id},
            timeout=10,
        )
        res.raise_for_status()
        return res.json().get("job")

    def report_progress(
        self,
        scan_id: str,
        status: str,
        stage: str,
        progress: int,
        message: str | None = None,
        stats: Dict[str, Any] | None = None,
        output_file: str | None = None,
        error_message: str | None = None,
    ) -> None:
        payload: Dict[str, Any] = {
            "status": status,
            "stage": stage,
            "progress": progress,
            "message": message,
            "stats": stats,
            "output_file": output_file,
            "error_message": error_message,
        }
        try:
            self.session.post(
                f"{self.api_url}/api/workers/jobs/{scan_id}/progress",
                json=payload,
                timeout=10,
            )
        except Exception as exc:
            print(f"[warn] failed to report progress: {exc}", flush=True)

    def download_inputs(self, scan_id: str, dest_dir: Path) -> int:
        dest_dir.mkdir(parents=True, exist_ok=True)
        res = self.session.get(f"{self.api_url}/api/workers/jobs/{scan_id}/inputs", timeout=15)
        res.raise_for_status()
        files = res.json().get("files", [])
        for entry in files:
            fname = entry["filename"]
            url = f"{self.api_url}{entry['url']}"
            with self.session.get(url, stream=True, timeout=60) as r:
                r.raise_for_status()
                with open(dest_dir / fname, "wb") as fh:
                    for chunk in r.iter_content(chunk_size=1024 * 256):
                        if chunk:
                            fh.write(chunk)
        return len(files)

    def upload_result(self, scan_id: str, file_path: Path, primary: bool = True) -> str:
        with open(file_path, "rb") as fh:
            res = self.session.post(
                f"{self.api_url}/api/workers/jobs/{scan_id}/upload-result",
                params={"primary": str(primary).lower()},
                files={"file": (file_path.name, fh, "application/octet-stream")},
                timeout=120,
            )
        res.raise_for_status()
        return res.json()["filename"]


def process_job(client: KiriWorkerClient, job: Dict[str, Any]) -> None:
    scan_id = job["id"]
    mode = job.get("mode", "photo_scan")
    settings = job.get("settings", {})
    client.status = "busy"
    client.current_scan_id = scan_id
    client.send_heartbeat()

    work_root = Path(tempfile.mkdtemp(prefix=f"kiri_{scan_id}_"))
    started = time.time()

    def report(stage: str, pct: int, msg: str) -> None:
        print(f"[{scan_id}] ({pct}%) {stage}: {msg}", flush=True)
        client.report_progress(scan_id, "processing", stage, pct, message=msg)

    try:
        input_dir = work_root / "input"
        report("downloading_inputs", 8, f"Downloading scan dataset onto {client.hw.device_name}...")
        count = client.download_inputs(scan_id, input_dir)
        if count == 0:
            raise RuntimeError("No input photos or videos were uploaded for this scan.")

        has_video = any(p.suffix.lower() in VIDEO_EXTS for p in input_dir.iterdir() if p.is_file())
        report("extracting_frames", 15, f"Preprocessing {count} file(s) (quality={settings.get('mesh_quality', 'high')})...")
        images_dir, masks_dir, img_count = prepare_images_and_masks(
            input_dir=input_dir,
            work_dir=work_root,
            quality=settings.get("mesh_quality", "high"),
            ai_masking=bool(settings.get("ai_masking", True)),
            log_fn=lambda m: report("ai_masking", 22, m),
        )
        report("ai_masking", 26, f"Dataset ready: {img_count} sharp images prepared.")

        if mode == "3dgs":
            output_path, stats = run_3dgs_pipeline(
                images_dir, masks_dir, work_root, settings, client.hw, has_video, report
            )
        else:
            output_path, stats = run_photogrammetry_pipeline(
                images_dir, masks_dir, work_root, settings, client.hw, has_video, report
            )

        # Step 3A: Headless Blender Quad-Mesh Retopology, PBR Baking & USDZ/FBX Export
        primary_path, all_exports, post_stats = run_pro_postprocess(
            source_mesh=output_path,
            work_dir=work_root,
            settings=settings,
            hw=client.hw,
            report=report,
        )
        stats.update(post_stats)

        elapsed = int(time.time() - started)
        mins, secs = divmod(elapsed, 60)
        stats["processing_time"] = f"{mins}m {secs:02d}s"

        report("upload_result", 97, f"Uploading {len(all_exports)} exported asset(s) to KIRI Studio...")
        uploaded_name = client.upload_result(scan_id, primary_path, primary=True)
        for extra_file in all_exports:
            if extra_file.resolve() != primary_path.resolve() and extra_file.exists():
                client.upload_result(scan_id, extra_file, primary=False)

        client.report_progress(
            scan_id=scan_id,
            status="completed",
            stage="completed",
            progress=100,
            message=f"Reconstruction + post-processing finished in {stats['processing_time']} ({stats.get('triangles', 0):,} tris).",
            stats=stats,
            output_file=uploaded_name,
        )
    except Exception as exc:
        err_text = f"{exc}"
        print(f"[{scan_id}] ERROR: {err_text}\n{traceback.format_exc()}", flush=True)
        client.report_progress(
            scan_id=scan_id,
            status="failed",
            stage="failed",
            progress=100,
            message=f"Reconstruction failed: {err_text}",
            error_message=err_text,
        )
    finally:
        shutil.rmtree(work_root, ignore_errors=True)
        client.status = "idle"
        client.current_scan_id = None
        client.send_heartbeat()


def main() -> None:
    parser = argparse.ArgumentParser(description="KIRI Studio 3D Reconstruction Worker")
    parser.add_argument(
        "--api-url",
        default=os.environ.get("KIRI_API_URL", "http://127.0.0.1:8000"),
        help="KIRI Studio FastAPI backend URL",
    )
    parser.add_argument(
        "--worker-id",
        default=os.environ.get("WORKER_ID", "ryzen7-worker-01"),
        help="Unique worker node identifier",
    )
    parser.add_argument(
        "--poll-interval",
        type=float,
        default=3.0,
        help="Seconds between job queue polls",
    )
    parser.add_argument(
        "--check-only",
        action="store_true",
        help="Print detected hardware & binaries, send one heartbeat, and exit",
    )
    args = parser.parse_args()

    hw = detect_hardware()
    print("========================================", flush=True)
    print(f"KIRI Studio Worker: {args.worker_id}", flush=True)
    print(f"Device:       {hw.device_name}", flush=True)
    print(f"Accelerator:  {hw.accelerator.upper()} ({hw.cpu_threads} threads)", flush=True)
    print(f"Capabilities: {', '.join(hw.capabilities)}", flush=True)
    print(f"API Target:   {args.api_url}", flush=True)
    print("========================================", flush=True)

    client = KiriWorkerClient(args.api_url, args.worker_id, hw)
    client.send_heartbeat()

    if args.check_only:
        print("Heartbeat sent successfully. Exiting (--check-only).", flush=True)
        return

    # Background heartbeat thread
    def heartbeat_loop() -> None:
        while True:
            time.sleep(15)
            client.send_heartbeat()

    hb_thread = threading.Thread(target=heartbeat_loop, daemon=True)
    hb_thread.start()

    while True:
        try:
            job = client.claim_job()
            if job:
                process_job(client, job)
            else:
                time.sleep(args.poll_interval)
        except KeyboardInterrupt:
            print("Worker stopped by user.", flush=True)
            break
        except Exception as exc:
            print(f"[warn] poll error: {exc}", flush=True)
            time.sleep(args.poll_interval)


if __name__ == "__main__":
    main()
