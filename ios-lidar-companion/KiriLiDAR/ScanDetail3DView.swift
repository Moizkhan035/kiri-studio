import QuickLook
import SceneKit
import SwiftUI

/// Interactive on-device 3D SceneKit Viewer with Wireframe, Auto-Rotate,
/// Native AR Quick Look, Offline Export (.USDZ/.OBJ/.STL/.PLY), and Optional PC Sync.
struct SceneKitViewport: UIViewRepresentable {
    let fileURL: URL
    let wireframe: Bool
    let autoRotate: Bool

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = UIColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1)
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X

        if let scene = try? SCNScene(url: fileURL, options: [.checkConsistency: false]) {
            view.scene = scene
            centerScene(scene)
        }
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        view.debugOptions = wireframe ? [.renderAsWireframe] : []
        guard let root = view.scene?.rootNode else { return }
        if autoRotate {
            if root.action(forKey: "turntable") == nil {
                let spin = SCNAction.repeatForever(SCNAction.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 14))
                root.runAction(spin, forKey: "turntable")
            }
        } else {
            root.removeAction(forKey: "turntable")
        }
    }

    private func centerScene(_ scene: SCNScene) {
        let (minVec, maxVec) = scene.rootNode.boundingBox
        let center = SCNVector3(
            (minVec.x + maxVec.x) * 0.5,
            (minVec.y + maxVec.y) * 0.5,
            (minVec.z + maxVec.z) * 0.5
        )
        for child in scene.rootNode.childNodes {
            child.position.x -= center.x
            child.position.y -= center.y
            child.position.z -= center.z
        }
    }
}

struct ARQuickLookSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let ctrl = QLPreviewController()
        ctrl.dataSource = context.coordinator
        return ctrl
    }

    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct ScanDetail3DView: View {
    let scan: LocalScanRecord
    @ObservedObject var store: LocalScanStore
    @AppStorage("kiriServerURL") private var serverURL = "http://192.168.1.42:8000"

    @State private var wireframe = false
    @State private var autoRotate = true
    @State private var showQuickLook = false
    @State private var shareURL: URL?
    @State private var statusBanner: String?
    @State private var syncingToPC = false

    private var fileURL: URL { store.fileURL(for: scan) }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Interactive 3D Viewport
                ZStack(alignment: .topTrailing) {
                    SceneKitViewport(fileURL: fileURL, wireframe: wireframe, autoRotate: autoRotate)
                        .frame(height: 370)
                        .cornerRadius(16)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(StudioTheme.border, lineWidth: 1)
                        )

                    HStack(spacing: 8) {
                        Button {
                            wireframe.toggle()
                        } label: {
                            Text(wireframe ? "Solid" : "Wire")
                                .font(.caption.monospaced().weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        Button {
                            autoRotate.toggle()
                        } label: {
                            Image(systemName: autoRotate ? "pause.fill" : "arrow.triangle.2.circlepath")
                                .font(.caption)
                                .padding(8)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                    }
                    .padding(12)
                }

                // Native AR Quick Look button
                Button {
                    showQuickLook = true
                } label: {
                    Label("View in Augmented Reality (AR Quick Look)", systemImage: "arkit")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(StudioTheme.accent)
                        .foregroundColor(StudioTheme.accentInk)
                        .cornerRadius(12)
                }

                // Offline Export Formats
                VStack(alignment: .leading, spacing: 10) {
                    Text("Export & Share Offline (Files / AirDrop / Blender)")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(StudioTheme.primaryText)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(ExportFormat.allCases) { fmt in
                            Button {
                                exportAndShare(format: fmt)
                            } label: {
                                Label("Export \(fmt.label)", systemImage: "square.and.arrow.up")
                                    .font(.caption.monospaced().weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(StudioTheme.canvas)
                                    .foregroundColor(StudioTheme.primaryText)
                                    .cornerRadius(8)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(StudioTheme.border, lineWidth: 1)
                                    )
                            }
                        }
                    }
                }
                .padding(16)
                .background(StudioTheme.surface)
                .cornerRadius(14)
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioTheme.border, lineWidth: 1))

                // Optional Ryzen 7 PC Sync
                VStack(alignment: .leading, spacing: 8) {
                    Text("Optional: Send to Ryzen 7 PC (Blender 8K / FBX)")
                        .font(.caption.weight(.bold))
                        .foregroundColor(StudioTheme.secondaryText)
                    Button {
                        sendToOptionalPC()
                    } label: {
                        HStack {
                            if syncingToPC { ProgressView() }
                            Label(
                                syncingToPC ? "Sending over Wi-Fi..." : "Upload to Local KIRI Studio PC",
                                systemImage: "desktopcomputer"
                            )
                            .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(StudioTheme.canvas)
                        .foregroundColor(StudioTheme.primaryText)
                        .cornerRadius(10)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioTheme.border, lineWidth: 1))
                    }
                    .disabled(syncingToPC)
                }
                .padding(14)
                .background(StudioTheme.surface)
                .cornerRadius(14)
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioTheme.border, lineWidth: 1))

                if let statusBanner {
                    Text(statusBanner)
                        .font(.footnote)
                        .foregroundColor(StudioTheme.secondaryText)
                        .padding(.horizontal)
                }
            }
            .padding(16)
        }
        .background(StudioTheme.canvas.ignoresSafeArea())
        .navigationTitle(scan.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showQuickLook) {
            ARQuickLookSheet(url: fileURL)
        }
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let url = shareURL {
                ShareSheet(items: [url])
            }
        }
    }

    private func exportAndShare(format: ExportFormat) {
        do {
            let exported = try ModelExporter.convert(sourceURL: fileURL, to: format, baseName: scan.title)
            shareURL = exported
            statusBanner = nil
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    private func sendToOptionalPC() {
        syncingToPC = true
        statusBanner = nil
        Task {
            do {
                guard let api = KiriAPIClient(serverURLString: serverURL) else {
                    throw URLError(.badURL)
                }
                let remoteId = try await api.uploadLiDARScan(
                    title: scan.title,
                    description: scan.notes,
                    fileURL: fileURL
                )
                await MainActor.run {
                    syncingToPC = false
                    statusBanner = "Synced to PC KIRI Studio (ID: \(remoteId))."
                }
            } catch {
                await MainActor.run {
                    syncingToPC = false
                    statusBanner = "PC sync failed (optional): \(error.localizedDescription)"
                }
            }
        }
    }
}
