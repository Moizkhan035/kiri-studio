import ARKit
import MetalKit
import ModelIO
import RealityKit
import SwiftUI

/// Standalone Offline ARKit LiDAR Scene Scanner with live motion-blur & tracking guardrails.
/// Saves metric-scale .OBJ directly into LocalScanStore on the iPhone (no PC required).
final class LiDARScanController: NSObject, ObservableObject {
    @Published var anchorCount: Int = 0
    @Published var isScanning: Bool = true
    @Published var statusMessage: String = "Move slowly around the object or room"
    @Published var trackingWarning: String? = nil

    weak var arView: ARView?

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
        statusMessage = "LiDAR active — walk slowly for clean mesh"
    }

    func stopSession() {
        arView?.session.pause()
        isScanning = false
    }

    func exportMeshToOBJ() throws -> URL {
        guard let frame = arView?.session.currentFrame else {
            throw NSError(domain: "KiriLiDAR", code: 1, userInfo: [NSLocalizedDescriptionKey: "No active AR frame"])
        }

        let meshAnchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        guard !meshAnchors.isEmpty else {
            throw NSError(domain: "KiriLiDAR", code: 2, userInfo: [NSLocalizedDescriptionKey: "No LiDAR geometry captured yet. Scan a few seconds longer."])
        }

        guard let device = MTLCreateSystemDefaultDevice() else {
            throw NSError(domain: "KiriLiDAR", code: 3, userInfo: [NSLocalizedDescriptionKey: "Metal device unavailable"])
        }

        let allocator = MTKMeshBufferAllocator(device: device)
        let asset = MDLAsset(bufferAllocator: allocator)

        for anchor in meshAnchors {
            let geom = anchor.geometry
            let vertices = geom.vertices
            let faces = geom.faces

            var worldPositions = [SIMD3<Float>]()
            worldPositions.reserveCapacity(vertices.count)
            for idx in 0..<vertices.count {
                let ptr = vertices.buffer.contents().advanced(by: vertices.offset + vertices.stride * idx)
                let local = ptr.assumingMemoryBound(to: SIMD3<Float>.self).pointee
                let world4 = anchor.transform * SIMD4<Float>(local.x, local.y, local.z, 1.0)
                worldPositions.append(SIMD3<Float>(world4.x, world4.y, world4.z))
            }

            let vertexData = worldPositions.withUnsafeBytes { Data($0) }
            let vertexBuffer = allocator.newBuffer(with: vertexData, type: .vertex)

            let indexLength = faces.count * faces.indexCountPerPrimitive * faces.bytesPerIndex
            let indexData = Data(bytes: faces.buffer.contents(), count: indexLength)
            let indexBuffer = allocator.newBuffer(with: indexData, type: .index)

            let submesh = MDLSubmesh(
                indexBuffer: indexBuffer,
                indexCount: faces.count * faces.indexCountPerPrimitive,
                indexType: faces.bytesPerIndex == 4 ? .uInt32 : .uInt16,
                geometryType: .triangles,
                material: nil
            )

            let descriptor = MDLVertexDescriptor()
            descriptor.attributes[0] = MDLVertexAttribute(
                name: MDLVertexAttributePosition,
                format: .float3,
                offset: 0,
                bufferIndex: 0
            )
            descriptor.layouts[0] = MDLVertexBufferLayout(stride: MemoryLayout<SIMD3<Float>>.stride)

            let mdlMesh = MDLMesh(
                vertexBuffer: vertexBuffer,
                vertexCount: worldPositions.count,
                descriptor: descriptor,
                submeshes: [submesh]
            )
            asset.add(mdlMesh)
        }

        let filename = "lidar_\(Int(Date().timeIntervalSince1970)).obj"
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try asset.export(to: outURL)
        return outURL
    }
}

extension LiDARScanController: ARSessionDelegate {
    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        updateAnchorCount(session)
    }

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        updateAnchorCount(session)
    }

    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let warning: String?
        switch camera.trackingState {
        case .normal:
            warning = nil
        case .limited(.excessiveMotion):
            warning = "Move slower — excessive motion blurs depth"
        case .limited(.insufficientFeatures):
            warning = "Point at textured surfaces / improve lighting"
        case .limited(.initializing), .limited(.relocalizing):
            warning = "Stabilizing LiDAR tracking..."
        default:
            warning = "Tracking interrupted"
        }
        DispatchQueue.main.async {
            self.trackingWarning = warning
        }
    }

    private func updateAnchorCount(_ session: ARSession) {
        let count = session.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor }.count ?? 0
        DispatchQueue.main.async {
            self.anchorCount = count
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

            VStack {
                HStack {
                    Button {
                        controller.stopSession()
                        dismiss()
                    } label: {
                        Label("Close", systemImage: "xmark")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    Spacer()
                    Text("\(controller.anchorCount) patches")
                        .font(.caption.monospaced().weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .padding()

                if let warn = controller.trackingWarning {
                    Text(warn)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.orange.opacity(0.9), in: Capsule())
                        .foregroundColor(.black)
                }

                Spacer()

                VStack(spacing: 12) {
                    Text(controller.statusMessage)
                        .font(.footnote)
                        .foregroundColor(.white)

                    TextField("Scan Name", text: $scanTitle)
                        .textFieldStyle(.roundedBorder)

                    Button {
                        saveLocally()
                    } label: {
                        HStack {
                            if isSaving { ProgressView().tint(StudioTheme.accentInk) }
                            Text(isSaving ? "Saving .OBJ..." : "Finish & Save Offline on iPhone")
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
                .padding()
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding()
            }
        }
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
            let objURL = try controller.exportMeshToOBJ()
            try store.saveScan(
                title: scanTitle,
                mode: .lidarMesh,
                sourceFileURL: objURL,
                notes: "Offline ARKit LiDAR metric mesh (\(controller.anchorCount) patches)"
            )
            isSaving = false
            dismiss()
        } catch {
            isSaving = false
            errorMessage = error.localizedDescription
        }
    }
}
