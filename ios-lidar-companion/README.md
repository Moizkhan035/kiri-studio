# KIRI Scanner — Standalone Offline iPhone 13 Pro Max App

A **100% standalone, offline** native SwiftUI 3D scanner app for **iPhone 13 Pro Max** (iOS 17+). **No PC, no server, and no internet connection required.**

## Built-In Offline Features
1. **Object Capture (Photogrammetry + LiDAR):** Apple's on-device `ObjectCaptureSession` + `PhotogrammetrySession` guides you 360° around an object and reconstructs a photorealistic textured `.USDZ` 3D mesh right on your iPhone.
2. **LiDAR Scene Mesh (`ARKit` + `RealityKit`):** Real-time metric 3D room/scene mesh with live motion-blur speed warnings, saved locally as `.OBJ`.
3. **Room & Floor Plan (`RoomPlan`):** Parametric walls, windows, doors, and furniture saved offline as `.USDZ`.
4. **Offline Scan Library & 3D Viewer:** Built-in `SceneKit` 3D viewer (Textured / Wireframe / Auto-Rotate), native **AR Quick Look**, Files app visibility, and on-device export/share to **`.USDZ`**, **`.OBJ`**, **`.STL`**, and **`.PLY`**.
5. **Optional Ryzen 7 PC Sync:** Optionally send any saved scan over Wi-Fi to your KIRI Studio PC for 8K Blender Quad Retopology / FBX baking.

---

## How to Install on Your iPhone 13 Pro Max

### Option A — From Windows (NO Mac Required!) via GitHub Actions + Sideloadly / AltStore
1. Open the **Actions** tab on GitHub (`Moizkhan035/kiri-studio` → **Build Standalone iPhone App (.ipa)**).
2. Download the **`KIRI-Scanner-iOS-IPA`** zip artifact and extract `KIRI-Scanner-iPhone13ProMax-unsigned.ipa`.
3. Connect your **iPhone 13 Pro Max** to your Windows PC via USB and install the `.ipa` using **[Sideloadly](https://sideloadly.io/)** or **AltStore** with your free Apple ID.
4. On iPhone: **Settings → General → VPN & Device Management** → Trust your Apple ID developer certificate, and enable **Developer Mode** under Privacy & Security if prompted.

### Option B — Directly from macOS + Xcode
```bash
cd ios-lidar-companion
brew install xcodegen
xcodegen generate
open KiriLiDAR.xcodeproj
```
Select your Apple ID under **Signing & Capabilities**, select your iPhone 13 Pro Max, and press **Run (⌘R)**.
