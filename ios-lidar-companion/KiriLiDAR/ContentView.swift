import ARKit
import RealityKit
import RoomPlan
import SwiftUI

struct ContentView: View {
    @StateObject private var store = LocalScanStore()
    @AppStorage("kiriServerURL") private var serverURL = "http://192.168.1.42:8000"

    @State private var selectedTab = 0
    @State private var showObjectCapture = false
    @State private var showLiDARScanner = false
    @State private var showRoomPlanScanner = false
    @State private var showPCSettings = false

    var body: some View {
        TabView(selection: $selectedTab) {
            // TAB 1: Offline Local Scan Library (Works 100% standalone, no PC needed!)
            NavigationStack {
                Group {
                    if store.scans.isEmpty {
                        VStack(spacing: 14) {
                            Image(systemName: "cube.transparent")
                                .font(.system(size: 46))
                                .foregroundColor(StudioTheme.accent)
                            Text("No 3D Scans Yet")
                                .font(.title3.weight(.bold))
                                .foregroundColor(StudioTheme.primaryText)
                            Text("Capture photorealistic objects, LiDAR rooms, or floor plans 100% offline right on your iPhone 13 Pro Max.")
                                .font(.subheadline)
                                .foregroundColor(StudioTheme.secondaryText)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 28)
                            Button {
                                selectedTab = 1
                            } label: {
                                Label("Start First 3D Scan", systemImage: "plus")
                                    .fontWeight(.bold)
                                    .padding(.horizontal, 22)
                                    .padding(.vertical, 12)
                                    .background(StudioTheme.accent)
                                    .foregroundColor(StudioTheme.accentInk)
                                    .cornerRadius(10)
                            }
                            .padding(.top, 6)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(StudioTheme.canvas.ignoresSafeArea())
                    } else {
                        List {
                            ForEach(store.scans) { scan in
                                NavigationLink(destination: ScanDetail3DView(scan: scan, store: store)) {
                                    HStack(spacing: 12) {
                                        Image(systemName: scan.mode.systemIcon)
                                            .font(.title3)
                                            .foregroundColor(StudioTheme.accent)
                                            .frame(width: 40, height: 40)
                                            .background(StudioTheme.accent.opacity(0.14))
                                            .cornerRadius(10)

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(scan.title)
                                                .font(.headline)
                                                .foregroundColor(StudioTheme.primaryText)
                                            Text("\(scan.mode.rawValue) • .\(scan.fileExtension) • \(scan.formattedSize)")
                                                .font(.caption.monospaced())
                                                .foregroundColor(StudioTheme.secondaryText)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                }
                            }
                            .onDelete { offsets in
                                for index in offsets {
                                    store.deleteScan(store.scans[index])
                                }
                            }
                        }
                        .scrollContentBackground(.hidden)
                        .background(StudioTheme.canvas)
                    }
                }
                .navigationTitle("KIRI Scanner")
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            showPCSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                                .foregroundColor(StudioTheme.secondaryText)
                        }
                    }
                }
            }
            .tabItem {
                Label("Scans", systemImage: "square.grid.2x2")
            }
            .tag(0)

            // TAB 2: 3 Standalone Offline Scan Modes
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("100% On-Device — No PC or Internet Required")
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundColor(StudioTheme.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(StudioTheme.accent.opacity(0.14), in: Capsule())

                        CaptureModeCard(
                            icon: "camera.viewfinder",
                            title: "Object Capture (Photogrammetry)",
                            subtitle: "Best for detailed objects (shoes, figurines, gadgets). LiDAR-guided 360° capture with on-device photorealistic textured .USDZ reconstruction.",
                            badge: ObjectCaptureSession.isSupported ? "Recommended" : "iOS 17+ LiDAR"
                        ) {
                            showObjectCapture = true
                        }

                        CaptureModeCard(
                            icon: "cube.transparent",
                            title: "LiDAR Scene Mesh",
                            subtitle: "Instant metric 3D geometry of rooms, furniture, and large objects with live motion-speed guardrails. Exports .OBJ/.STL/.PLY offline.",
                            badge: ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) ? "LiDAR Ready" : "Pro iPhone"
                        ) {
                            showLiDARScanner = true
                        }

                        CaptureModeCard(
                            icon: "square.split.bottomrightquarter",
                            title: "Room & Floor Plan (RoomPlan)",
                            subtitle: "Captures walls, doors, windows, and furniture into a clean architectural .USDZ floor plan on-device.",
                            badge: RoomCaptureSession.isSupported ? "RoomPlan Ready" : "LiDAR Required"
                        ) {
                            showRoomPlanScanner = true
                        }
                    }
                    .padding(18)
                }
                .background(StudioTheme.canvas.ignoresSafeArea())
                .navigationTitle("New 3D Scan")
            }
            .tabItem {
                Label("Scan", systemImage: "viewfinder.circle.fill")
            }
            .tag(1)
        }
        .tint(StudioTheme.accent)
        .fullScreenCover(isPresented: $showObjectCapture) {
            ObjectCaptureScannerView(store: store)
        }
        .fullScreenCover(isPresented: $showLiDARScanner) {
            LiDARSceneScannerView(store: store)
        }
        .fullScreenCover(isPresented: $showRoomPlanScanner) {
            RoomPlanScannerView(store: store)
        }
        .sheet(isPresented: $showPCSettings) {
            NavigationStack {
                Form {
                    Section("Optional Ryzen 7 PC Sync") {
                        TextField("http://<YOUR_PC_IP>:8000", text: $serverURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        Text("Not required for scanning. Only needed if you choose to send a saved scan to your Ryzen 7 PC for 8K Blender Quad Retopology or FBX baking.")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }
                .navigationTitle("Settings")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showPCSettings = false }
                    }
                }
            }
        }
    }
}

private struct CaptureModeCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let badge: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon)
                        .font(.title3)
                        .foregroundColor(StudioTheme.accent)
                    Text(title)
                        .font(.headline)
                        .foregroundColor(StudioTheme.primaryText)
                    Spacer()
                    Text(badge)
                        .font(.caption2.monospaced().weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(StudioTheme.accent.opacity(0.14))
                        .foregroundColor(StudioTheme.accent)
                        .cornerRadius(6)
                }
                Text(subtitle)
                    .font(.footnote)
                    .foregroundColor(StudioTheme.secondaryText)
                    .multilineTextAlignment(.leading)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(StudioTheme.surface)
            .cornerRadius(14)
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(StudioTheme.border, lineWidth: 1)
            )
        }
    }
}
