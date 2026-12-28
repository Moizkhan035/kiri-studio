import ARKit
import MetalKit
import ModelIO
import RealityKit
import SwiftUI

/// Live ARKit + RealityKit LiDAR Mesh Scanner for iPhone 13 Pro Max.
/// Captures metric 3D geometry using ARWorldTrackingConfiguration.sceneReconstruction
/// and exports a clean .OBJ mesh directly to KIRI Studio.
final class LiDARScanController: NSObject, ObservableObject {
    @Published var anchorCount: Int = 0
    @Published var isScanning: Bool = true
    @Published var statusMessage: String = "Move slowly around the object or room..."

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
        statusMessage = "LiDAR active — capturing 3D mesh anchors"
    }

    func stopSession() {
        arView?.session.pause()
        isScanning = false
    }

    /// Converts all captured ARMeshAnchors into a single metric-scale .OBJ file using ModelIO.
    func exportMeshToOBJ() throws -> URL {
        guard let frame = arView?.session.currentFrame else {
            throw NSError(domain: "KiriLiDAR", code: 1, userInfo: [NSLocalizedDescriptionKey: "No active AR frame"])
        }

        let meshAnchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        guard !meshAnchors.isEmpty else {
            throw NSError(domain: "KiriLiDAR", code: 2, userInfo: [NSLocalizedDescriptionKey: "No LiDAR geometry captured yet. Scan longer before exporting."])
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

            // Transform vertices from anchor-local space into world space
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

        let filename = "iphone13pm_lidar_\(Int(Date().timeIntervalSince1970)).obj"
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
    let serverURL: String
    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = LiDARScanController()
    @State private var scanTitle = "iPhone 13 Pro Max LiDAR Scan"
    @State private var isUploading = false
    @State private var alertMessage: String?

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
                    Text("\(controller.anchorCount) mesh patches")
                        .font(.caption.monospaced())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .padding()

                Spacer()

                VStack(spacing: 12) {
                    Text(controller.statusMessage)
                        .font(.footnote)
                        .foregroundColor(.white)

                    TextField("Scan Name", text: $scanTitle)
                        .textFieldStyle(.roundedBorder)

                    Button {
                        exportAndUpload()
                    } label: {
                        HStack {
                            if isUploading { ProgressView().tint(StudioTheme.accentInk) }
                            Text(isUploading ? "Uploading to Ryzen 7..." : "Finish & Send .OBJ to KIRI Studio")
                                .fontWeight(.bold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(StudioTheme.accent)
                        .foregroundColor(StudioTheme.accentInk)
                        .cornerRadius(10)
                    }
                    .disabled(isUploading || controller.anchorCount == 0)
                }
                .padding()
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding()
            }
        }
        .alert("LiDAR Export", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("OK") {
                if alertMessage?.contains("Uploaded") == true { dismiss() }
            }
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private func exportAndUpload() {
        isUploading = true
        controller.stopSession()
        Task {
            do {
                let objURL = try controller.exportMeshToOBJ()
                guard let api = KiriAPIClient(serverURLString: serverURL) else {
                    throw URLError(.badURL)
                }
                let scanId = try await api.uploadLiDARScan(
                    title: scanTitle,
                    description: "Captured on iPhone 13 Pro Max ARKit LiDAR (\(controller.anchorCount) patches)",
                    fileURL: objURL
                )
                await MainActor.run {
                    isUploading = false
                    alertMessage = "Uploaded successfully to KIRI Studio (ID: \(scanId)). Open 3D Studio to crop, retopologize, or export!"
                }
            } catch {
                await MainActor.run {
                    isUploading = false
                    alertMessage = "Export failed: \(error.localizedDescription)"
                }
            }
        }
    }
}
