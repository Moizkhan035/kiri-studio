import shutil
import subprocess
from pathlib import Path
from typing import Callable, List, Tuple

import cv2
import numpy as np
from PIL import Image

IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".webp", ".bmp"}
VIDEO_EXTS = {".mp4", ".mov", ".webm", ".mkv", ".avi"}

QUALITY_MAX_DIM = {
    "low": 1280,
    "medium": 1600,
    "high": 2048,
    "ultra": 3200,
}

QUALITY_MAX_FRAMES = {
    "low": 40,
    "medium": 75,
    "high": 120,
    "ultra": 200,
}


def _sharpness_score(image_path: Path) -> float:
    img = cv2.imread(str(image_path), cv2.IMREAD_GRAYSCALE)
    if img is None:
        return 0.0
    small = cv2.resize(img, (640, int(640 * img.shape[0] / max(img.shape[1], 1))))
    return float(cv2.Laplacian(small, cv2.CV_64F).var())


def extract_video_frames(
    video_path: Path,
    out_dir: Path,
    target_frames: int,
    log_fn: Callable[[str], None],
) -> List[Path]:
    raw_dir = out_dir / "_raw_video_frames"
    raw_dir.mkdir(parents=True, exist_ok=True)

    if shutil.which("ffmpeg"):
        log_fn(f"Extracting candidate frames from {video_path.name} with ffmpeg...")
        cmd = [
            "ffmpeg",
            "-y",
            "-i",
            str(video_path),
            "-vf",
            "fps=3",
            "-qscale:v",
            "2",
            str(raw_dir / "frame_%05d.jpg"),
        ]
        subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        candidates = sorted(raw_dir.glob("*.jpg"))
    else:
        log_fn(f"Extracting frames from {video_path.name} via OpenCV...")
        cap = cv2.VideoCapture(str(video_path))
        total = int(cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0)
        stride = max(1, total // max(target_frames * 2, 1)) if total > 0 else 8
        idx = 0
        saved = 0
        candidates = []
        while True:
            ok, frame = cap.read()
            if not ok:
                break
            if idx % stride == 0:
                dst = raw_dir / f"frame_{saved:05d}.jpg"
                cv2.imwrite(str(dst), frame, [int(cv2.IMWRITE_JPEG_QUALITY), 94])
                candidates.append(dst)
                saved += 1
            idx += 1
        cap.release()

    if len(candidates) <= target_frames:
        return candidates

    # Sharpness-based keyframe selection across evenly spaced temporal buckets
    log_fn(f"Scoring {len(candidates)} frames for motion blur and keeping sharpest {target_frames}...")
    bucket_size = len(candidates) / float(target_frames)
    selected: List[Path] = []
    for b in range(target_frames):
        start = int(b * bucket_size)
        end = max(start + 1, int((b + 1) * bucket_size))
        bucket = candidates[start:end]
        best = max(bucket, key=_sharpness_score)
        selected.append(best)
    return selected


def prepare_images_and_masks(
    input_dir: Path,
    work_dir: Path,
    quality: str,
    ai_masking: bool,
    log_fn: Callable[[str], None],
) -> Tuple[Path, Path | None, int]:
    """
    Normalizes photos or video inputs into work_dir/images (resized for Ryzen CPU efficiency)
    and optionally generates COLMAP-compatible binary masks in work_dir/masks using rembg.
    """
    images_dir = work_dir / "images"
    images_dir.mkdir(parents=True, exist_ok=True)
    max_dim = QUALITY_MAX_DIM.get(quality, 1600)
    max_frames = QUALITY_MAX_FRAMES.get(quality, 75)

    raw_files = sorted([p for p in input_dir.iterdir() if p.is_file()])
    source_images: List[Path] = []

    for f in raw_files:
        ext = f.suffix.lower()
        if ext in IMAGE_EXTS:
            source_images.append(f)
        elif ext in VIDEO_EXTS:
            extracted = extract_video_frames(f, work_dir, max_frames, log_fn)
            source_images.extend(extracted)

    if not source_images:
        raise RuntimeError("No supported photo or video files found in scan input directory.")

    log_fn(f"Normalizing {len(source_images)} image(s) to max {max_dim}px for reconstruction...")
    prepared: List[Path] = []
    for idx, src in enumerate(source_images):
        with Image.open(src) as im:
            im = im.convert("RGB")
            w, h = im.size
            longest = max(w, h)
            if longest > max_dim:
                scale = max_dim / float(longest)
                im = im.resize((int(w * scale), int(h * scale)), Image.Resampling.LANCZOS)
            out_path = images_dir / f"img_{idx:04d}.jpg"
            im.save(out_path, format="JPEG", quality=93)
            prepared.append(out_path)

    masks_dir: Path | None = None
    if ai_masking:
        try:
            from rembg import new_session, remove  # type: ignore

            masks_dir = work_dir / "masks"
            masks_dir.mkdir(parents=True, exist_ok=True)
            log_fn("Running AI Object Masking (rembg ONNX CPU — optimized for Zen 4 AVX-512)...")
            session = new_session("u2net")
            for idx, img_path in enumerate(prepared):
                with Image.open(img_path) as im:
                    rgba = remove(im, session=session)
                    alpha = np.array(rgba.split()[-1])
                    binary = np.where(alpha > 24, 255, 0).astype(np.uint8)
                    # COLMAP expects mask filename = "<image_filename>.png"
                    mask_path = masks_dir / f"{img_path.name}.png"
                    Image.fromarray(binary, mode="L").save(mask_path)
                if (idx + 1) % 15 == 0 or idx + 1 == len(prepared):
                    log_fn(f"AI Masking progress: {idx + 1}/{len(prepared)} images masked.")
        except ImportError:
            log_fn("rembg package not installed — continuing without AI background masks.")
            masks_dir = None

    return images_dir, masks_dir, len(prepared)
