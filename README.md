# KIRI Studio — Self-Hosted 3D Scanner (AMD Ryzen 7 7000 + iPhone 13 Pro Max)

An open-source, KIRI Engine-inspired 3D scanning workbench built for **local PC reconstruction** (AMD Ryzen 7 7000 Series CPU or NVIDIA GPU) paired with **iPhone 13 Pro Max** mobile capture over Wi-Fi.

## Architecture

- **`frontend/`** — React + TypeScript + Three.js Web App & iPhone Safari PWA (WCAG AA Light & Dark studio themes, Scan Library, Guided Capture/Upload, Interactive 3D Studio with Sphere Crop, Plane Slice, Brush Eraser, Mesh Decimation, and `.GLB`/`.OBJ`/`.STL`/`.PLY` export).
- **`backend/`** — FastAPI + SQLite job manager, file storage, and worker dispatch API.
- **`worker/`** — Containerized reconstruction worker (`COLMAP` + `OpenMVS` + `OpenSplat` + `rembg` AI Object Masking + `ffmpeg` sharp keyframe extraction).

## Quick Start on AMD Ryzen 7 7000 Series (Windows / Linux)

1. Install **Docker Desktop** (on Windows, ensure WSL2 backend is enabled).
2. From the `kiri-studio` directory, launch the full stack with the **Ryzen 7 CPU profile**:
   ```bash
   docker compose --profile cpu up --build
   ```
3. Open `http://localhost:5173` on your PC.

*(If you later run on a machine or cloud instance with an NVIDIA GPU, use `docker compose --profile gpu up --build` instead.)*

## Connecting Your iPhone 13 Pro Max (Same Wi-Fi)

1. Find your PC's local Wi-Fi IP address:
   - **Windows:** run `ipconfig` and look for `IPv4 Address` (e.g., `192.168.1.42`).
   - **Linux:** run `hostname -I`.
2. On your **iPhone 13 Pro Max**, open **Safari** and go to:
   ```
   http://<YOUR_PC_IP>:5173
   ```
3. Tap **Share → Add to Home Screen** to install KIRI Studio as a full-screen mobile app.
4. Capture **30–80 overlapping photos** or a **30–45s slow orbit video** with your iPhone 13 Pro Max camera, upload them in **New 3D Scan**, and your Ryzen 7 PC will automatically reconstruct the 3D model and stream live progress back to your iPhone!
   - *Note on iOS Safari Camera Access:* iOS Safari allows direct Photo Library / Camera Roll uploads over plain `http://`, while live in-browser WebRTC video requires `https://` (e.g., via Tailscale/Caddy/mkcert).
   - *Note on iPhone 13 Pro Max LiDAR:* Native on-device LiDAR mesh & RoomPlan scanning requires a Swift/ARKit iOS app (planned for Phase 4; requires macOS + Xcode to sign and install). You can already import `.glb`, `.obj`, `.stl`, or `.ply` scans from any iOS LiDAR app directly into KIRI Studio!
