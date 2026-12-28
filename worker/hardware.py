import os
import platform
import shutil
import subprocess
from dataclasses import dataclass
from typing import List


@dataclass
class HardwareProfile:
    cpu_model: str
    cpu_threads: int
    accelerator: str  # "cuda" | "rocm" | "cpu"
    device_name: str
    vram_gb: float
    capabilities: List[str]


def _read_cpu_model() -> str:
    try:
        with open("/proc/cpuinfo", "r", encoding="utf-8") as fh:
            for line in fh:
                if line.lower().startswith("model name"):
                    return line.split(":", 1)[1].strip()
    except OSError:
        pass
    return platform.processor() or "x86_64 Multi-Core CPU"


def _detect_cuda() -> tuple[bool, str, float]:
    if not shutil.which("nvidia-smi"):
        return False, "", 0.0
    try:
        out = subprocess.check_output(
            [
                "nvidia-smi",
                "--query-gpu=name,memory.total",
                "--format=csv,noheader,nounits",
            ],
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=5,
        ).strip()
        if out:
            name, mem_mb = out.splitlines()[0].split(",", 1)
            return True, name.strip(), round(float(mem_mb.strip()) / 1024.0, 1)
    except Exception:
        pass
    return False, "", 0.0


def _detect_rocm() -> tuple[bool, str, float]:
    if not shutil.which("rocm-smi"):
        return False, "", 0.0
    try:
        out = subprocess.check_output(
            ["rocm-smi", "--showproductname"],
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=5,
        )
        for line in out.splitlines():
            if "Card series" in line or "Radeon" in line:
                return True, line.split(":")[-1].strip(), 8.0
    except Exception:
        pass
    return False, "", 0.0


def detect_hardware() -> HardwareProfile:
    cpu_model = os.environ.get("KIRI_CPU_LABEL") or _read_cpu_model()
    threads = int(os.environ.get("WORKER_THREADS") or (os.cpu_count() or 8))

    has_cuda, cuda_name, cuda_vram = _detect_cuda()
    has_rocm, rocm_name, rocm_vram = (False, "", 0.0) if has_cuda else _detect_rocm()

    if has_cuda:
        accelerator = "cuda"
        device_name = cuda_name
        vram_gb = cuda_vram
    elif has_rocm:
        accelerator = "rocm"
        device_name = f"{rocm_name} (ROCm)"
        vram_gb = rocm_vram
    else:
        accelerator = "cpu"
        short_cpu = cpu_model.replace("Processor", "").replace("with Radeon Graphics", "").strip()
        device_name = f"{short_cpu[:34]} ({threads}T CPU)"
        vram_gb = 0.0

    caps: List[str] = [accelerator]
    binary_checks = {
        "colmap": "colmap",
        "openmvs": "DensifyPointCloud",
        "opensplat": "opensplat",
        "ffmpeg": "ffmpeg",
        "blender": "blender",
    }
    for cap_name, binary in binary_checks.items():
        if shutil.which(binary):
            caps.append(cap_name)

    try:
        import rembg  # noqa: F401
        caps.append("rembg")
    except Exception:
        pass

    return HardwareProfile(
        cpu_model=cpu_model,
        cpu_threads=threads,
        accelerator=accelerator,
        device_name=device_name,
        vram_gb=vram_gb,
        capabilities=caps,
    )
