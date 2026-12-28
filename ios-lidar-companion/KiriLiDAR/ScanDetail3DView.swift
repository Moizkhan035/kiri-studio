import QuickLook
import SceneKit
import simd
import SwiftUI

enum ViewportShading: String, CaseIterable, Identifiable {
    case textured = "Textured"
    case clay = "Clay"
    case wireframe = "Wire"
    var id: String { rawValue }
}

enum ViewportLighting: String, CaseIterable, Identifiable {
    case studio = "Studio"
    case warm = "Warm"
    case cool = "Cool"
    var id: String { rawValue }
}

enum StudioToolTab: String, CaseIterable, Identifiable {
    case inspect = "Inspect"
    case crop = "Crop"
    case measure = "Measure"
    case export = "Export"
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .inspect: return "eye"
        case .crop: return "crop"
        case .measure: return "ruler"
        case .export: return "square.and.arrow.up"
        }
    }
}

enum ActiveCropShape: String, CaseIterable, Identifiable {
    case floorPlane = "Floor Cut"
    case sphere = "Sphere Crop"
    var id: String { rawValue }
}

/// Interactive SceneKit 3D Studio Viewport with Shading, Lighting, Floor Grid,
/// Live Crop Plane / Sphere Gizmos, and Tap-to-Measure 3D Tape Measure.
struct SceneKitStudioViewport: UIViewRepresentable {
    let fileURL: URL
    let reloadToken: Int
    let shading: ViewportShading
    let lighting: ViewportLighting
    let showGrid: Bool
    let autoRotate: Bool
    let resetCameraToken: Int
    let activeTool: StudioToolTab
    let cropShape: ActiveCropShape
    let floorCutY: Float
    let sphereRadius: Float
    let sphereCenterY: Float
    let measurePoints: [SIMD3<Float>]
    let onTapMeasurePoint: (SIMD3<Float>) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onTapMeasurePoint: onTapMeasurePoint)
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = UIColor(red: 0.085, green: 0.098, blue: 0.122, alpha: 1)
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        context.coordinator.scnView = view

        loadScene(into: view, coordinator: context.coordinator)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.onTapMeasurePoint = onTapMeasurePoint
        context.coordinator.measureModeEnabled = (activeTool == .measure)

        if context.coordinator.loadedToken != reloadToken || context.coordinator.loadedURL != fileURL {
            loadScene(into: view, coordinator: context.coordinator)
        }

        if context.coordinator.lastResetToken != resetCameraToken {
            context.coordinator.lastResetToken = resetCameraToken
            resetCamera(view: view, maxDim: context.coordinator.modelMaxDim)
        }

        // Update Shading
        view.debugOptions = (shading == .wireframe) ? [.renderAsWireframe] : []
        if let modelNode = context.coordinator.modelContainer {
            applyShading(shading, to: modelNode, originalMaterials: context.coordinator.originalMaterials)
            if autoRotate && activeTool == .inspect {
                if modelNode.action(forKey: "turntable") == nil {
                    let spin = SCNAction.repeatForever(SCNAction.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 15))
                    modelNode.runAction(spin, forKey: "turntable")
                }
            } else {
                modelNode.removeAction(forKey: "turntable")
            }
        }

        // Update Lighting
        applyLighting(lighting, coordinator: context.coordinator)

        // Update Floor Grid
        context.coordinator.gridNode?.isHidden = !showGrid

        // Update Crop Gizmos
        let showCrop = (activeTool == .crop)
        context.coordinator.floorPlaneGizmo?.isHidden = !(showCrop && cropShape == .floorPlane)
        context.coordinator.floorPlaneGizmo?.position = SCNVector3(0, floorCutY, 0)

        context.coordinator.sphereGizmo?.isHidden = !(showCrop && cropShape == .sphere)
        context.coordinator.sphereGizmo?.position = SCNVector3(0, sphereCenterY, 0)
        context.coordinator.sphereGizmo?.scale = SCNVector3(sphereRadius, sphereRadius, sphereRadius)

        // Update 3D Measurement Pins & Line
        updateMeasureOverlay(coordinator: context.coordinator, points: measurePoints)
    }

    private func loadScene(into view: SCNView, coordinator: Coordinator) {
        coordinator.loadedToken = reloadToken
        coordinator.loadedURL = fileURL
        coordinator.originalMaterials.removeAll()

        let rootScene = SCNScene()
        rootScene.background.contents = UIColor(red: 0.085, green: 0.098, blue: 0.122, alpha: 1)

        // Studio Lights
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 420
        rootScene.rootNode.addChildNode(ambient)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 1050
        key.eulerAngles = SCNVector3(-0.7, 0.55, 0)
        rootScene.rootNode.addChildNode(key)

        let rim = SCNNode()
        rim.light = SCNLight()
        rim.light?.type = .directional
        rim.light?.intensity = 520
        rim.eulerAngles = SCNVector3(0.4, -2.5, 0)
        rootScene.rootNode.addChildNode(rim)

        coordinator.ambientLight = ambient.light
        coordinator.keyLight = key.light
        coordinator.rimLight = rim.light

        // Load Model (supports USDZ, OBJ, STL, and Colored LiDAR PLY)
        let modelContainer = SCNNode()
        modelContainer.name = "KiriModelRoot"
        if let loaded = MeshProcessor.loadScene(from: fileURL) {
            for child in loaded.rootNode.childNodes {
                modelContainer.addChildNode(child)
            }
        }

        let (minV, maxV) = modelContainer.boundingBox
        let cx = (minV.x + maxV.x) * 0.5
        let cy = (minV.y + maxV.y) * 0.5
        let cz = (minV.z + maxV.z) * 0.5
        let maxDim = max(0.15, max(maxV.x - minV.x, max(maxV.y - minV.y, maxV.z - minV.z)))
        coordinator.modelMaxDim = maxDim

        for child in modelContainer.childNodes {
            child.position.x -= cx
            child.position.y -= cy
            child.position.z -= cz
        }

        modelContainer.enumerateChildNodes { node, _ in
            if let geom = node.geometry {
                coordinator.originalMaterials[ObjectIdentifier(geom)] = geom.materials
            }
        }
        rootScene.rootNode.addChildNode(modelContainer)
        coordinator.modelContainer = modelContainer

        // Reference Floor Grid
        let gridSize = CGFloat(maxDim * 2.2)
        let gridPlane = SCNPlane(width: gridSize, height: gridSize)
        let gridMat = SCNMaterial()
        gridMat.diffuse.contents = UIColor(red: 0.16, green: 0.22, blue: 0.26, alpha: 0.35)
        gridMat.isDoubleSided = true
        gridPlane.materials = [gridMat]
        let gridNode = SCNNode(geometry: gridPlane)
        gridNode.eulerAngles.x = -.pi / 2
        gridNode.position.y = -(maxV.y - minV.y) * 0.5 - 0.01
        rootScene.rootNode.addChildNode(gridNode)
        coordinator.gridNode = gridNode

        // Crop Plane Gizmo
        let cutPlane = SCNPlane(width: CGFloat(maxDim * 1.8), height: CGFloat(maxDim * 1.8))
        let cutMat = SCNMaterial()
        cutMat.diffuse.contents = UIColor(red: 0.96, green: 0.62, blue: 0.05, alpha: 0.32)
        cutMat.isDoubleSided = true
        cutPlane.materials = [cutMat]
        let floorGizmo = SCNNode(geometry: cutPlane)
        floorGizmo.eulerAngles.x = -.pi / 2
        floorGizmo.isHidden = true
        rootScene.rootNode.addChildNode(floorGizmo)
        coordinator.floorPlaneGizmo = floorGizmo

        // Crop Sphere Gizmo
        let sphere = SCNSphere(radius: 1.0)
        let sphereMat = SCNMaterial()
        sphereMat.diffuse.contents = UIColor(red: 0.08, green: 0.72, blue: 0.65, alpha: 0.22)
        sphereMat.fillMode = .lines
        sphere.materials = [sphereMat]
        let sphereNode = SCNNode(geometry: sphere)
        sphereNode.isHidden = true
        rootScene.rootNode.addChildNode(sphereNode)
        coordinator.sphereGizmo = sphereNode

        // Measure Overlay Container
        let measureContainer = SCNNode()
        rootScene.rootNode.addChildNode(measureContainer)
        coordinator.measureContainer = measureContainer

        // Camera
        let camNode = SCNNode()
        camNode.name = "StudioCamera"
        camNode.camera = SCNCamera()
        camNode.camera?.fieldOfView = 40
        camNode.camera?.zNear = 0.005
        camNode.camera?.zFar = 200
        camNode.position = SCNVector3(0, maxDim * 0.35, maxDim * 2.15)
        camNode.look(at: SCNVector3Zero)
        rootScene.rootNode.addChildNode(camNode)

        view.scene = rootScene
        view.pointOfView = camNode
    }

    private func resetCamera(view: SCNView, maxDim: Float) {
        guard let cam = view.pointOfView else { return }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.35
        cam.position = SCNVector3(0, maxDim * 0.35, maxDim * 2.15)
        cam.look(at: SCNVector3Zero)
        SCNTransaction.commit()
    }

    private func applyShading(_ mode: ViewportShading, to node: SCNNode, originalMaterials: [ObjectIdentifier: [SCNMaterial]]) {
        let clayMat = SCNMaterial()
        clayMat.diffuse.contents = UIColor(red: 0.75, green: 0.77, blue: 0.80, alpha: 1.0)
        clayMat.roughness.contents = 0.78
        clayMat.lightingModel = .physicallyBased
        clayMat.isDoubleSided = true

        node.enumerateChildNodes { child, _ in
            guard let geom = child.geometry else { return }
            if mode == .clay {
                geom.materials = [clayMat]
            } else if let originals = originalMaterials[ObjectIdentifier(geom)] {
                geom.materials = originals
            }
        }
    }

    private func applyLighting(_ preset: ViewportLighting, coordinator: Coordinator) {
        switch preset {
        case .studio:
            coordinator.keyLight?.color = UIColor.white
            coordinator.rimLight?.color = UIColor(red: 0.38, green: 0.90, blue: 0.84, alpha: 1)
        case .warm:
            coordinator.keyLight?.color = UIColor(red: 1.0, green: 0.94, blue: 0.84, alpha: 1)
            coordinator.rimLight?.color = UIColor(red: 0.98, green: 0.68, blue: 0.30, alpha: 1)
        case .cool:
            coordinator.keyLight?.color = UIColor(red: 0.88, green: 0.95, blue: 1.0, alpha: 1)
            coordinator.rimLight?.color = UIColor(red: 0.36, green: 0.76, blue: 0.98, alpha: 1)
        }
    }

    private func updateMeasureOverlay(coordinator: Coordinator, points: [SIMD3<Float>]) {
        guard let container = coordinator.measureContainer else { return }
        container.childNodes.forEach { $0.removeFromParentNode() }

        let pinRadius = CGFloat(max(0.008, coordinator.modelMaxDim * 0.018))
        let pinMat = SCNMaterial()
        pinMat.diffuse.contents = UIColor(red: 0.08, green: 0.82, blue: 0.74, alpha: 1)
        pinMat.emission.contents = UIColor(red: 0.08, green: 0.72, blue: 0.65, alpha: 0.5)

        for pt in points {
            let dot = SCNSphere(radius: pinRadius)
            dot.materials = [pinMat]
            let n = SCNNode(geometry: dot)
            n.simdPosition = pt
            container.addChildNode(n)
        }

        if points.count == 2 {
            let a = points[0]
            let b = points[1]
            let dist = simd_distance(a, b)
            if dist > 0.0001 {
                let cyl = SCNCylinder(radius: pinRadius * 0.32, height: CGFloat(dist))
                cyl.materials = [pinMat]
                let lineNode = SCNNode(geometry: cyl)
                lineNode.simdPosition = (a + b) * 0.5
                let dir = simd_normalize(b - a)
                let upVec = abs(dir.y) > 0.98 ? SIMD3<Float>(1, 0, 0) : SIMD3<Float>(0, 1, 0)
                lineNode.simdLook(at: b, up: upVec, localFront: SIMD3<Float>(0, 1, 0))
                container.addChildNode(lineNode)
            }
        }
    }

    final class Coordinator: NSObject {
        weak var scnView: SCNView?
        var modelContainer: SCNNode?
        var gridNode: SCNNode?
        var floorPlaneGizmo: SCNNode?
        var sphereGizmo: SCNNode?
        var measureContainer: SCNNode?
        var ambientLight: SCNLight?
        var keyLight: SCNLight?
        var rimLight: SCNLight?
        var originalMaterials: [ObjectIdentifier: [SCNMaterial]] = [:]
        var loadedToken: Int = -1
        var loadedURL: URL?
        var lastResetToken: Int = 0
        var modelMaxDim: Float = 1.0
        var measureModeEnabled: Bool = false
        var onTapMeasurePoint: (SIMD3<Float>) -> Void

        init(onTapMeasurePoint: @escaping (SIMD3<Float>) -> Void) {
            self.onTapMeasurePoint = onTapMeasurePoint
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard measureModeEnabled, let view = scnView else { return }
            let loc = gesture.location(in: view)
            let hits = view.hitTest(loc, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            if let hit = hits.first(where: { $0.node != floorPlaneGizmo && $0.node != sphereGizmo && $0.node != gridNode }) {
                onTapMeasurePoint(hit.simdWorldCoordinates)
            }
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
    @State var scan: LocalScanRecord
    @ObservedObject var store: LocalScanStore
    @AppStorage("kiriServerURL") private var serverURL = "http://192.168.1.42:8000"
    @AppStorage("useInches") private var useInches = false

    @State private var activeTool: StudioToolTab = .inspect
    @State private var shading: ViewportShading = .textured
    @State private var lighting: ViewportLighting = .studio
    @State private var showGrid = true
    @State private var autoRotate = true
    @State private var resetCameraToken = 0
    @State private var reloadToken = 0

    // Crop Tool State
    @State private var cropShape: ActiveCropShape = .floorPlane
    @State private var floorCutY: Float = -0.35
    @State private var flipFloorCut = false
    @State private var sphereRadius: Float = 0.85
    @State private var sphereCenterY: Float = 0.0
    @State private var keepOutsideSphere = false
    @State private var isCropping = false

    // 3D Tape Measure State
    @State private var measurePoints: [SIMD3<Float>] = []

    // Export / Rename / PC Sync State
    @State private var quickLookURL: URL?
    @State private var shareURL: URL?
    @State private var statusBanner: String?
    @State private var syncingToPC = false
    @State private var showRenameAlert = false
    @State private var renameDraft = ""

    private var fileURL: URL { store.fileURL(for: scan) }

    private var measuredDistanceText: String? {
        guard measurePoints.count == 2 else { return nil }
        let meters = simd_distance(measurePoints[0], measurePoints[1])
        let cm = meters * 100.0
        let inches = meters * 39.3701
        return String(format: "%.1f cm  (%.2f in)", cm, inches)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top Interactive 3D Viewport with Floating KIRI HUD
            ZStack {
                SceneKitStudioViewport(
                    fileURL: fileURL,
                    reloadToken: reloadToken,
                    shading: shading,
                    lighting: lighting,
                    showGrid: showGrid,
                    autoRotate: autoRotate,
                    resetCameraToken: resetCameraToken,
                    activeTool: activeTool,
                    cropShape: cropShape,
                    floorCutY: floorCutY,
                    sphereRadius: sphereRadius,
                    sphereCenterY: sphereCenterY,
                    measurePoints: measurePoints,
                    onTapMeasurePoint: { pt in
                        if measurePoints.count >= 2 {
                            measurePoints = [pt]
                        } else {
                            measurePoints.append(pt)
                        }
                    }
                )

                VStack {
                    // Top HUD Row: Shading + Lighting + Reset
                    HStack(spacing: 6) {
                        HStack(spacing: 2) {
                            ForEach(ViewportShading.allCases) { m in
                                Button(m.rawValue) {
                                    shading = m
                                }
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(shading == m ? StudioTheme.accent : Color.clear, in: Capsule())
                                .foregroundColor(shading == m ? StudioTheme.accentInk : .white)
                            }
                        }
                        .padding(3)
                        .background(.ultraThinMaterial, in: Capsule())

                        Spacer()

                        Button {
                            lighting = lighting == .studio ? .warm : (lighting == .warm ? .cool : .studio)
                        } label: {
                            Image(systemName: "sun.max")
                                .font(.caption.weight(.bold))
                                .padding(8)
                                .background(.ultraThinMaterial, in: Circle())
                                .foregroundColor(.white)
                        }

                        Button {
                            showGrid.toggle()
                        } label: {
                            Image(systemName: "grid")
                                .font(.caption.weight(.bold))
                                .padding(8)
                                .background(showGrid ? StudioTheme.accent : Color.black.opacity(0.45), in: Circle())
                                .foregroundColor(showGrid ? StudioTheme.accentInk : .white)
                        }

                        Button {
                            resetCameraToken += 1
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.caption.weight(.bold))
                                .padding(8)
                                .background(.ultraThinMaterial, in: Circle())
                                .foregroundColor(.white)
                        }
                    }
                    .padding(10)

                    Spacer()

                    // Bottom Viewport Telemetry Strip
                    HStack {
                        HStack(spacing: 10) {
                            Text(scan.formattedDimensions(useInches: useInches))
                            if scan.triangleCount > 0 {
                                Text("• \(scan.triangleCount.formatted()) tris")
                            }
                        }
                        .font(.caption2.monospaced().weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())

                        Spacer()

                        Button {
                            autoRotate.toggle()
                        } label: {
                            Image(systemName: autoRotate ? "pause.fill" : "play.fill")
                                .font(.caption2.weight(.bold))
                                .padding(8)
                                .background(.ultraThinMaterial, in: Circle())
                                .foregroundColor(.white)
                        }
                    }
                    .padding(10)
                }
            }
            .frame(height: 360)

            // Tool Tab Switcher (Inspect · Crop · Measure · Export)
            HStack(spacing: 4) {
                ForEach(StudioToolTab.allCases) { tab in
                    Button {
                        activeTool = tab
                        if tab != .inspect { autoRotate = false }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: tab.icon)
                                .font(.subheadline)
                            Text(tab.rawValue)
                                .font(.caption2.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(activeTool == tab ? StudioTheme.accent.opacity(0.16) : Color.clear)
                        .foregroundColor(activeTool == tab ? StudioTheme.accent : StudioTheme.secondaryText)
                        .cornerRadius(9)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(StudioTheme.surface)
            .overlay(Divider(), alignment: .bottom)

            // Contextual Tool Drawer
            ScrollView {
                VStack(spacing: 14) {
                    switch activeTool {
                    case .inspect:
                        inspectDrawer
                    case .crop:
                        cropDrawer
                    case .measure:
                        measureDrawer
                    case .export:
                        exportDrawer
                    }

                    if let statusBanner {
                        Text(statusBanner)
                            .font(.footnote.weight(.medium))
                            .foregroundColor(StudioTheme.accent)
                            .padding(.horizontal)
                    }
                }
                .padding(16)
            }
            .background(StudioTheme.canvas)
        }
        .navigationTitle(scan.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    renameDraft = scan.title
                    showRenameAlert = true
                } label: {
                    Image(systemName: "pencil")
                }
            }
        }
        .alert("Rename Scan", isPresented: $showRenameAlert) {
            TextField("Scan title", text: $renameDraft)
            Button("Save") {
                store.renameScan(scan, to: renameDraft)
                scan.title = renameDraft
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: Binding(get: { quickLookURL != nil }, set: { if !$0 { quickLookURL = nil } })) {
            if let url = quickLookURL {
                ARQuickLookSheet(url: url)
            }
        }
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let url = shareURL {
                ShareSheet(items: [url])
            }
        }
    }

    private var inspectDrawer: some View {
        VStack(spacing: 12) {
            Button {
                do {
                    quickLookURL = try ModelExporter.convert(sourceURL: fileURL, to: .usdz, baseName: scan.title)
                    statusBanner = nil
                } catch {
                    statusBanner = "AR Quick Look conversion failed: \(error.localizedDescription)"
                }
            } label: {
                Label("View in Augmented Reality (AR Quick Look)", systemImage: "arkit")
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(StudioTheme.accent)
                    .foregroundColor(StudioTheme.accentInk)
                    .cornerRadius(12)
            }

            VStack(spacing: 10) {
                HStack {
                    Text("Dimensions (\(useInches ? "in" : "cm"))")
                        .foregroundColor(StudioTheme.secondaryText)
                    Spacer()
                    Text(scan.formattedDimensions(useInches: useInches))
                        .font(.subheadline.monospaced().weight(.semibold))
                        .foregroundColor(StudioTheme.primaryText)
                }
                Divider()
                HStack {
                    Text("Format & File Size")
                        .foregroundColor(StudioTheme.secondaryText)
                    Spacer()
                    Text(".\(scan.fileExtension) • \(scan.formattedSize)")
                        .font(.subheadline.monospaced().weight(.semibold))
                        .foregroundColor(StudioTheme.primaryText)
                }
                Divider()
                Toggle("Show Measurements in Inches", isOn: $useInches)
                    .tint(StudioTheme.accent)
            }
            .font(.subheadline)
            .padding(14)
            .background(StudioTheme.surface)
            .cornerRadius(14)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioTheme.border, lineWidth: 1))
        }
    }

    private var cropDrawer: some View {
        VStack(spacing: 12) {
            Picker("Crop Mode", selection: $cropShape) {
                ForEach(ActiveCropShape.allCases) { s in
                    Text(s.rawValue).tag(s)
                }
            }
            .pickerStyle(.segmented)

            VStack(spacing: 10) {
                if cropShape == .floorPlane {
                    HStack {
                        Text("Floor Cut Height (Y)")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text(String(format: "%.2f m", floorCutY))
                            .font(.caption.monospaced())
                    }
                    Slider(value: $floorCutY, in: -1.5...1.5, step: 0.02)
                        .tint(StudioTheme.accent)
                    Toggle("Keep Below Plane (Flip)", isOn: $flipFloorCut)
                        .font(.subheadline)
                        .tint(StudioTheme.accent)
                } else {
                    HStack {
                        Text("Sphere Radius")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text(String(format: "%.2f m", sphereRadius))
                            .font(.caption.monospaced())
                    }
                    Slider(value: $sphereRadius, in: 0.15...2.5, step: 0.03)
                        .tint(StudioTheme.accent)

                    HStack {
                        Text("Sphere Center Y")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text(String(format: "%.2f m", sphereCenterY))
                            .font(.caption.monospaced())
                    }
                    Slider(value: $sphereCenterY, in: -1.2...1.2, step: 0.03)
                        .tint(StudioTheme.accent)

                    Toggle("Keep Outside Sphere", isOn: $keepOutsideSphere)
                        .font(.subheadline)
                        .tint(StudioTheme.accent)
                }

                HStack(spacing: 10) {
                    Button {
                        applyCrop(mode: .autoFloorAlign)
                    } label: {
                        Text("Align Floor")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(StudioTheme.elevated)
                            .foregroundColor(StudioTheme.primaryText)
                            .cornerRadius(10)
                    }
                    .disabled(isCropping)

                    Button {
                        let mode: CropMode = cropShape == .floorPlane
                            ? .floorPlane(minY: floorCutY, flip: flipFloorCut)
                            : .sphere(radius: sphereRadius, centerY: sphereCenterY, keepOutside: keepOutsideSphere)
                        applyCrop(mode: mode)
                    } label: {
                        HStack {
                            if isCropping { ProgressView().tint(StudioTheme.accentInk) }
                            Text(isCropping ? "Cropping..." : "Apply & Save Crop")
                                .font(.subheadline.weight(.bold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(StudioTheme.accent)
                        .foregroundColor(StudioTheme.accentInk)
                        .cornerRadius(10)
                    }
                    .disabled(isCropping)
                }
            }
            .padding(14)
            .background(StudioTheme.surface)
            .cornerRadius(14)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioTheme.border, lineWidth: 1))
        }
    }

    private var measureDrawer: some View {
        VStack(spacing: 12) {
            VStack(spacing: 8) {
                Text("3D Metric Tape Measure")
                    .font(.headline)
                    .foregroundColor(StudioTheme.primaryText)
                Text("Tap any 2 points directly on the 3D model above to measure exact distance.")
                    .font(.footnote)
                    .foregroundColor(StudioTheme.secondaryText)
                    .multilineTextAlignment(.center)

                if let result = measuredDistanceText {
                    Text(result)
                        .font(.title2.monospaced().weight(.bold))
                        .foregroundColor(StudioTheme.accent)
                        .padding(.vertical, 6)
                } else {
                    Text(measurePoints.isEmpty ? "Tap Point A on the model" : "Point A set — tap Point B")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(StudioTheme.secondaryAccent)
                        .padding(.vertical, 6)
                }

                if !measurePoints.isEmpty {
                    Button("Clear Measurement") {
                        measurePoints = []
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(StudioTheme.primaryText)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(StudioTheme.elevated, in: Capsule())
                }
            }
            .frame(maxWidth: .infinity)
            .padding(16)
            .background(StudioTheme.surface)
            .cornerRadius(14)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioTheme.border, lineWidth: 1))
        }
    }

    private var exportDrawer: some View {
        VStack(spacing: 12) {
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
                                .padding(.vertical, 12)
                                .background(StudioTheme.elevated)
                                .foregroundColor(StudioTheme.primaryText)
                                .cornerRadius(9)
                        }
                    }
                }
            }
            .padding(14)
            .background(StudioTheme.surface)
            .cornerRadius(14)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioTheme.border, lineWidth: 1))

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
                    .background(StudioTheme.elevated)
                    .foregroundColor(StudioTheme.primaryText)
                    .cornerRadius(10)
                }
                .disabled(syncingToPC)
            }
            .padding(14)
            .background(StudioTheme.surface)
            .cornerRadius(14)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioTheme.border, lineWidth: 1))
        }
    }

    private func applyCrop(mode: CropMode) {
        isCropping = true
        statusBanner = nil
        let source = fileURL
        Task.detached(priority: .userInitiated) {
            do {
                let croppedURL = try MeshProcessor.cropMesh(sourceURL: source, mode: mode)
                await MainActor.run {
                    do {
                        let updated = try store.replaceScanFile(for: scan, with: croppedURL)
                        self.scan = updated
                        self.reloadToken += 1
                        self.activeTool = .inspect
                        self.statusBanner = "Crop applied & saved (\(updated.triangleCount.formatted()) tris)."
                    } catch {
                        self.statusBanner = "Could not save cropped mesh: \(error.localizedDescription)"
                    }
                    self.isCropping = false
                }
            } catch {
                await MainActor.run {
                    self.statusBanner = error.localizedDescription
                    self.isCropping = false
                }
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
                guard let api = KiriAPIClient(serverURLString: serverURL) else { throw URLError(.badURL) }
                let remoteId = try await api.uploadLiDARScan(title: scan.title, description: scan.notes, fileURL: fileURL)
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
