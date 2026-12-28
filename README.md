# KIRI Studio — Self-Hosted 3D Scanner (AMD Ryzen 7 7000 + iPhone 13 Pro Max)

An open-source, KIRI Engine-inspired 3D scanning workbench built for **local PC reconstruction** (AMD Ryzen 7 7000 Series CPU or NVIDIA GPU) paired with **iPhone 13 Pro Max** mobile capture over Wi-Fi.

## Architecture

- **`frontend/`** — React + TypeScript + Three.js Web App & iPhone Safari PWA (WCAG AA Light & Dark studio themes, Scan Library, Guided Capture/Upload, Interactive 3D Studio with Sphere Crop, Plane Slice, Brush Eraser, Mesh Decimation, Blender Retopo/PBR trigger, iPhone AR `.USDZ` Quick Look, and `.GLB`/`.OBJ`/`.STL`/`.PLY` export).
- **`backend/`** — FastAPI + SQLite job manager, file storage, `/reprocess` pipeline trigger, and worker dispatch API.
- **`worker/`** — Containerized reconstruction & post-processing worker (`COLMAP` + `OpenMVS` + `OpenSplat` + `rembg` AI Object Masking + `ffmpeg` sharp keyframe extraction + **Headless Blender 4.2 LTS** for Quad-Mesh Retopology, Cycles CPU PBR Baking, and `.USDZ`/`.FBX`/`.OBJ`/`.STL`/`.GLB` export).
- **`ios-lidar-companion/`** — Native SwiftUI iOS 16+ companion app (`KiriLiDAR`) for **iPhone 13 Pro Max** using **ARKit LiDAR Scene Reconstruction** (`.OBJ`) and **Apple RoomPlan** (`.USDZ`), uploading straight over Wi-Fi to your Ryzen 7 server.

## Quick Start on AMD Ryzen 7 7000 Series (Windows / Linux)

1. Install **Docker Desktop** (on Windows, ensure WSL2 backend is enabled).
2. Clone this repository and launch the full stack with the **Ryzen 7 CPU profile**:
   ```bash
   git clone https://github.com/Moizkhan035/kiri-studio.git
   cd kiri-studio
   docker compose --profile cpu up --build
   ```
3. Open `http://localhost:5173` on your PC.

*(If you later run on a machine or cloud instance with an NVIDIA GPU, use `docker compose --profile gpu up --build` instead.)*

## Connecting Your iPhone 13 Pro Max (Same Wi-Fi)

### Option 1 — Zero-Setup Web / PWA Capture (Works Today on Windows/Linux)
1. Find your PC's local Wi-Fi IP address (`ipconfig` on Windows, `hostname -I` on Linux).
2. On your **iPhone 13 Pro Max**, open **Safari** and visit `http://<YOUR_PC_IP>:5173`, then tap **Share → Add to Home Screen**.
3. Upload **30–80 overlapping photos** or a **30–45s orbit video** — your Ryzen 7 PC reconstructs the mesh, bakes PBR maps via headless Blender, and produces an **iPhone AR Quick Look (`.USDZ`)** preview right in 3D Studio.

### Option 2 — Native Hardware LiDAR App (`ios-lidar-companion/`)
See [`ios-lidar-companion/README.md`](ios-lidar-companion/README.md) to generate the Xcode project (`xcodegen generate`) and install **KiriLiDAR** on your iPhone 13 Pro Max for real-time ARKit LiDAR mesh capture and Apple RoomPlan scanning.
