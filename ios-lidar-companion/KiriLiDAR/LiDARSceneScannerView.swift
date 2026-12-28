import ARKit
import AVFoundation
import MetalKit
import ModelIO
import RealityKit
import SwiftUI
import UIKit

/// Upgraded Standalone ARKit LiDAR Scene Scanner for iPhone 13 Pro Max:
/// - Projects live 12MP RGB camera pixels (YCbCr -> RGB) onto LiDAR mesh vertices (Colored .PLY!)
/// - Adjustable Max Scan Distance Filter (1.5m - 5.0m) to reject distant background walls
/// - Built-in Flashlight/Torch toggle, Wireframe overlay toggle, Haptics & Tracking speed warnings
final class LiDARScanController: NSObject, ObservableObject {
    @Published var anchorCount: Int = 0
    @Published var triangleEstimate: Int = 0
    @Published var isScanning: Bool = true
    @Published var statusMessage: String = "Walk slowly around the object or room"
    @Published var trackingWarning: String? = nil
    @Published var maxRangeMeters: Float = 3.5
    @Published var showMeshOverlay: Bool = true
    @Published var torchEnabled: Bool = false
    @Published var exportVertexColors: Bool = true

    weak var arView: ARView?

    // Stores sampled RGB vertex colors keyed by quantized 2cm 3D voxel cell
    private var voxelColors: [SIMD3<Int32>: SIMD3<UInt8>] = [:]
    private var lastColorSampleTime: TimeInterval = 0
    private var scanOrigin: SIMD3<Float>? = nil
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    func startSession(on view: ARView) {
        self.arView = view
        guard ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) else {
            statusMessage = "LiDAR scanner not detected on this device."
            isScanning = false
            return
        }

        let config = ARWorldTrackingConfiguration()
        config.sceneReconstruction = .meshWithClassification
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .automatic
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }

        view.debugOptions.insert(.showSceneUnderstanding)
        view.session.delegate = self
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        isScanning = true
        haptic.prepare()
        statusMessage = "LiDAR active — capturing metric geometry + RGB color"
    }

    func toggleMeshOverlay() {
        showMeshOverlay.toggle()
        if showMeshOverlay {
            arView?.debugOptions.insert(.showSceneUnderstanding)
        } else {
            arView?.debugOptions.remove(.showSceneUnderstanding)
        }
    }

    func toggleTorch() {
        setTorch(!torchEnabled)
    }

    func setTorch(_ on: Bool) {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
        do {
            try device.lockForConfiguration()
            if on {
                try device.setTorchModeOn(level: 0.75)
            } else {
                device.torchMode = .off
            }
            device.unlockForConfiguration()
            DispatchQueue.main.async { self.torchEnabled = on }
        } catch {
            // Torch may be temporarily locked by ARKit
        }
    }

    func stopSession() {
        setTorch(false)
        arView?.session.pause()
        isScanning = false
    }

    private func voxelKey(for p: SIMD3<Float>) -> SIMD3<Int32> {
        SIMD3<Int32>(
            Int32(floor(p.x * 50.0)),
            Int32(floor(p.y * 50.0)),
            Int32(floor(p.z * 50.0))
        )
    }

    /// Samples RGB colors from the current ARFrame's YCbCr camera image onto visible LiDAR vertices.
    private func sampleColors(from frame: ARFrame) {
        let now = frame.timestamp
        guard now - lastColorSampleTime > 0.35 else { return }
        lastColorSampleTime = now

        let pixelBuffer = frame.capturedImage
        let pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
        guard pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ||
              pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange else {
            return
        }

        let imgWidth = CVPixelBufferGetWidth(pixelBuffer)
        let imgHeight = CVPixelBufferGetHeight(pixelBuffer)
        let imageSize = CGSize(width: imgWidth, height: imgHeight)

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let yBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0),
              let cbcrBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1) else {
            return
        }

        let yStride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        let cbcrStride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)
        let yPtr = yBase.assumingMemoryBound(to: UInt8.self)
        let cbcrPtr = cbcrBase.assumingMemoryBound(to: UInt8.self)

        let cam = frame.camera
        let camPos = SIMD3<Float>(cam.transform.columns.3.x, cam.transform.columns.3.y, cam.transform.columns.3.z)
        if scanOrigin == nil { scanOrigin = camPos }

        let meshAnchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        let maxDist = maxRangeMeters

        for anchor in meshAnchors {
            let vertices = anchor.geometry.vertices
            let step = max(1, vertices.count / 120)
            var idx = 0
            while idx < vertices.count {
                let ptr = vertices.buffer.contents().advanced(by: vertices.offset + vertices.stride * idx)
                let local = ptr.assumingMemoryBound(to: SIMD3<Float>.self).pointee
                let w4 = anchor.transform * SIMD4<Float>(local.x, local.y, local.z, 1.0)
                let worldPos = SIMD3<Float>(w4.x, w4.y, w4.z)

                if simd_distance(worldPos, camPos) <= maxDist {
                    let pt = cam.projectPoint(worldPos, orientation: .landscapeRight, viewportSize: imageSize)
                    let px = Int(pt.x)
                    let py = Int(pt.y)
                    if px >= 0, px < imgWidth, py >= 0, py < imgHeight {
                        let yVal = Float(yPtr[py * yStride + px])
                        let cbIdx = (py / 2) * cbcrStride + (px / 2) * 2
                        let cbVal = Float(cbcrPtr[cbIdx]) - 128.0
                        let crVal = Float(cbcrPtr[cbIdx + 1]) - 128.0

                        let r = UInt8(max(0, min(255, yVal + 1.402 * crVal)))
                        let g = UInt8(max(0, min(255, yVal - 0.344136 * cbVal - 0.714136 * crVal)))
                        let b = UInt8(max(0, min(255, yVal + 1.772 * cbVal)))

                        voxelColors[voxelKey(for: worldPos)] = SIMD3<UInt8>(r, g, b)
                    }
                }
                idx += step
            }
        }
    }

    /// Exports LiDAR geometry filtered by Max Distance, with per-vertex RGB colors (.PLY) or .OBJ.
    func exportCapturedMesh() throws -> URL {
        guard let frame = arView?.session.currentFrame else {
            throw NSError(domain: "KiriLiDAR", code: 1, userInfo: [NSLocalizedDescriptionKey: "No active AR frame"])
        }

        let meshAnchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        guard !meshAnchors.isEmpty else {
            throw NSError(domain: "KiriLiDAR", code: 2, userInfo: [NSLocalizedDescriptionKey: "No LiDAR geometry captured yet. Scan longer before saving."])
        }

        let camPos = SIMD3<Float>(
            frame.camera.transform.columns.3.x,
            frame.camera.transform.columns.3.y,
            frame.camera.transform.columns.3.z
        )
        let origin = scanOrigin ?? camPos
        let rangeLimit = maxRangeMeters + 1.2

        var allPositions: [SIMD3<Float>] = []
        var allColors: [SIMD3<UInt8>] = []
        var allTriangles: [(Int, Int, Int)] = []

        for anchor in meshAnchors {
            let geom = anchor.geometry
            let vertices = geom.vertices
            let faces = geom.faces

            let baseVertexOffset = allPositions.count
            var anchorVerts: [SIMD3<Float>] = []
            anchorVerts.reserveCapacity(vertices.count)

            for idx in 0..<vertices.count {
                let ptr = vertices.buffer.contents().advanced(by: vertices.offset + vertices.stride * idx)
                let local = ptr.assumingMemoryBound(to: SIMD3<Float>.self).pointee
                let w4 = anchor.transform * SIMD4<Float>(local.x, local.y, local.z, 1.0)
                let wp = SIMD3<Float>(w4.x, w4.y, w4.z)
                anchorVerts.append(wp)
                allPositions.append(wp)

                let color = voxelColors[voxelKey(for: wp)] ?? SIMD3<UInt8>(188, 196, 206)
                allColors.append(color)
            }

            let bpi = faces.bytesPerIndex
            let faceBuf = faces.buffer.contents()
            func readIdx(_ offset: Int) -> Int {
                if bpi == 4 {
                    return Int(faceBuf.advanced(by: offset * 4).assumingMemoryBound(to: UInt32.self).pointee)
                } else {
                    return Int(faceBuf.advanced(by: offset * 2).assumingMemoryBound(to: UInt16.self).pointee)
                }
            }

            for f in 0..<faces.count {
                let i0 = readIdx(f * 3)
                let i1 = readIdx(f * 3 + 1)
                let i2 = readIdx(f * 3 + 2)
                if i0 < anchorVerts.count, i1 < anchorVerts.count, i2 < anchorVerts.count {
                    let centroid = (anchorVerts[i0] + anchorVerts[i1] + anchorVerts[i2]) / 3.0
                    if simd_distance(centroid, origin) <= rangeLimit {
                        allTriangles.append((
                            baseVertexOffset + i0,
                            baseVertexOffset + i1,
                            baseVertexOffset + i2
                        ))
                    }
                }
            }
        }

        guard !allTriangles.isEmpty else {
            throw NSError(domain: "KiriLiDAR", code: 3, userInfo: [NSLocalizedDescriptionKey: "All triangles were outside your Max Scan Range (\(String(format: "%.1f", maxRangeMeters))m). Increase the range slider and try again."])
        }

        if exportVertexColors {
            let outURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("lidar_color_\(Int(Date().timeIntervalSince1970)).ply")
            try MeshProcessor.writeColoredPLY(
                positions: allPositions,
                colors: allColors,
                triangleIndices: allTriangles,
                to: outURL
            )
            return outURL
        } else {
            var obj = "# KIRI Scanner LiDAR Mesh\n"
            obj.reserveCapacity(allPositions.count * 32 + allTriangles.count * 22)
            for p in allPositions {
                obj += String(format: "v %.5f %.5f %.5f\n", p.x, p.y, p.z)
            }
            for (a, b, c) in allTriangles {
                obj += "f \(a + 1) \(b + 1) \(c + 1)\n"
            }
            let outURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("lidar_mesh_\(Int(Date().timeIntervalSince1970)).obj")
            try obj.write(to: outURL, atomically: true, encoding: .utf8)
            return outURL
        }
    }
}

extension LiDARScanController: ARSessionDelegate {
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        if exportVertexColors {
            sampleColors(from: frame)
        }
    }

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        updateMetrics(session)
    }

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        updateMetrics(session)
    }

    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let warning: String?
        switch camera.trackingState {
        case .normal:
            warning = nil
        case .limited(.excessiveMotion):
            warning = "Move slower — excessive motion blurs depth"
        case .limited(.insufficientFeatures):
            warning = "Point at textured surfaces or turn on Torch"
        case .limited(.initializing), .limited(.relocalizing):
            warning = "Stabilizing LiDAR tracking..."
        default:
            warning = "Tracking interrupted"
        }
        DispatchQueue.main.async {
            self.trackingWarning = warning
        }
    }

    private func updateMetrics(_ session: ARSession) {
        let meshAnchors = session.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
        let tris = meshAnchors.reduce(0) { $0 + $1.geometry.faces.count }
        let prevCount = anchorCount
        DispatchQueue.main.async {
            self.anchorCount = meshAnchors.count
            self.triangleEstimate = tris
            if meshAnchors.count > 0 && meshAnchors.count % 25 == 0 && meshAnchors.count != prevCount {
                self.haptic.impactOccurred()
            }
        }
    }
}

struct LiDARARViewRepresentable: UIViewRepresentable {
    let controller: LiDARScanController

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero)
        controller.startSession(on: view)
        return view
    }

    func updateUIView(_ uiView: ARView, context: Context) {}

    static func dismantleUIView(_ uiView: ARView, coordinator: ()) {
        uiView.session.pause()
    }
}

struct LiDARSceneScannerView: View {
    @ObservedObject var store: LocalScanStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = LiDARScanController()
    @State private var scanTitle = "LiDAR Scene Scan"
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            LiDARARViewRepresentable(controller: controller)
                .ignoresSafeArea()

            VStack(spacing: 10) {
                // Top Pro HUD Bar
                HStack(spacing: 8) {
                    Button {
                        controller.stopSession()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.bold))
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }

                    Spacer()

                    Text("\((controller.triangleEstimate / 1000))k tris • \(controller.anchorCount) patches")
                        .font(.caption.monospaced().weight(.semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())

                    Button {
                        controller.toggleMeshOverlay()
                    } label: {
                        Image(systemName: controller.showMeshOverlay ? "grid" : "grid.circle")
                            .font(.subheadline.weight(.semibold))
                            .padding(9)
                            .background(controller.showMeshOverlay ? StudioTheme.accent.opacity(0.85) : Color.black.opacity(0.45), in: Circle())
                            .foregroundColor(controller.showMeshOverlay ? StudioTheme.accentInk : .white)
                    }

                    Button {
                        controller.toggleTorch()
                    } label: {
                        Image(systemName: controller.torchEnabled ? "flashlight.on.fill" : "flashlight.off.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(9)
                            .background(controller.torchEnabled ? StudioTheme.warning : Color.black.opacity(0.45), in: Circle())
                            .foregroundColor(controller.torchEnabled ? .black : .white)
                    }
                }
                .padding(.horizontal)
                .padding(.top, 8)

                if let warn = controller.trackingWarning {
                    Label(warn, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(StudioTheme.warning.opacity(0.95), in: Capsule())
                        .foregroundColor(.black)
                }

                Spacer()

                // Bottom Control Drawer
                VStack(spacing: 11) {
                    HStack {
                        Text("Max Depth Range")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white.opacity(0.9))
                        Spacer()
                        Text(String(format: "%.1f m", controller.maxRangeMeters))
                            .font(.caption.monospaced().weight(.bold))
                            .foregroundColor(StudioTheme.accent)
                    }
                    Slider(value: $controller.maxRangeMeters, in: 1.5...5.0, step: 0.5)
                        .tint(StudioTheme.accent)

                    Toggle(isOn: $controller.exportVertexColors) {
                        Text("Capture RGB Vertex Colors (.PLY)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white)
                    }
                    .tint(StudioTheme.accent)

                    TextField("Scan Name", text: $scanTitle)
                        .textFieldStyle(.roundedBorder)

                    Button {
                        saveLocally()
                    } label: {
                        HStack {
                            if isSaving { ProgressView().tint(StudioTheme.accentInk) }
                            Text(isSaving ? "Building Colored Mesh..." : "Finish & Save Offline on iPhone")
                                .fontWeight(.bold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(StudioTheme.accent)
                        .foregroundColor(StudioTheme.accentInk)
                        .cornerRadius(10)
                    }
                    .disabled(isSaving || controller.anchorCount == 0)
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal)
                .padding(.bottom, 10)
            }
        }
        .onDisappear { controller.stopSession() }
        .alert("LiDAR Save Error", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func saveLocally() {
        isSaving = true
        controller.stopSession()
        do {
            let meshURL = try controller.exportCapturedMesh()
            try store.saveScan(
                title: scanTitle,
                mode: .lidarMesh,
                sourceFileURL: meshURL,
                notes: "Offline LiDAR \(controller.exportVertexColors ? "RGB Colored PLY" : "OBJ") (range \(String(format: "%.1f", controller.maxRangeMeters))m)"
            )
            isSaving = false
            dismiss()
        } catch {
            isSaving = false
            errorMessage = error.localizedDescription
        }
    }
}
