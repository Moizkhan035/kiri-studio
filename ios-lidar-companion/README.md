# KiriLiDAR — iPhone 13 Pro Max Native LiDAR Companion App (Step 3B)

Native SwiftUI iOS 16+ companion app built specifically for **iPhone 13 Pro Max** (and any LiDAR-equipped iPhone/iPad Pro) that captures real-time hardware LiDAR geometry and uploads directly over Wi-Fi to your **AMD Ryzen 7 7000 Series KIRI Studio** server.

## Included Capture Modes
1. **LiDAR Scene & Object Mesh (`ARKit` + `RealityKit` + `ModelIO`):** Live 3D mesh reconstruction with wireframe visualization; exports metric-scale `.OBJ` straight to KIRI Studio (`/api/scans/{id}/upload`).
2. **LiDAR Room & Floor Plan (`RoomPlan`):** Parametric wall/door/window/furniture room scanning with `.USDZ` export to KIRI Studio.

## How to Build onto Your iPhone 13 Pro Max
*(Native iOS apps require macOS + Xcode 15/16 and a free Apple ID to sign and install via USB.)*

### Option 1 — One-Command XcodeGen (Recommended)
```bash
cd ios-lidar-companion
brew install xcodegen
xcodegen generate
open KiriLiDAR.xcodeproj
```

### Option 2 — Manual Xcode Project
1. In Xcode, choose **File → New → Project → iOS App (SwiftUI)** named `KiriLiDAR` (iOS 16.0+).
2. Drag all `.swift` files from `KiriLiDAR/` into the project.
3. Add `NSCameraUsageDescription` and `NSLocalNetworkUsageDescription` to `Info.plist`, and enable `App Transport Security -> Allow Arbitrary Loads = YES` for local LAN HTTP (`http://<YOUR_PC_IP>:8000`).
4. Connect your **iPhone 13 Pro Max** via USB, select your Apple ID under **Signing & Capabilities**, and press **Run (⌘R)**.

### Connect to Your Ryzen 7 PC
1. Start KIRI Studio on your Ryzen 7 PC: `docker compose --profile cpu up --build`
2. Open **KiriLiDAR** on your iPhone 13 Pro Max, enter `http://<YOUR_PC_IP>:8000`, tap **Test Server Connection**, and scan!
