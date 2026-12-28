import ARKit
import RoomPlan
import SwiftUI

struct ContentView: View {
    @AppStorage("kiriServerURL") private var serverURL = "http://192.168.1.42:8000"
    @State private var healthStatus: String = "Not tested"
    @State private var isOnline = false
    @State private var showLiDARScanner = false
    @State private var showRoomPlanScanner = false

    private var hasLiDAR: Bool {
        ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Server Connection Card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Circle()
                                .fill(isOnline ? Color.green : Color.orange)
                                .frame(width: 9, height: 9)
                            Text("Ryzen 7 KIRI Studio Server")
                                .font(.headline)
                                .foregroundColor(StudioTheme.primaryText)
                            Spacer()
                            Text(healthStatus)
                                .font(.caption.monospaced())
                                .foregroundColor(StudioTheme.secondaryText)
                        }

                        TextField("http://<YOUR_PC_IP>:8000", text: $serverURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .padding(10)
                            .background(StudioTheme.canvas)
                            .cornerRadius(8)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(StudioTheme.border, lineWidth: 1)
                            )

                        Button {
                            testConnection()
                        } label: {
                            Text("Test Server Connection")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(StudioTheme.accent)
                                .foregroundColor(StudioTheme.accentInk)
                                .cornerRadius(8)
                        }
                    }
                    .padding(16)
                    .background(StudioTheme.surface)
                    .cornerRadius(14)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(StudioTheme.border, lineWidth: 1)
                    )

                    Text("iPhone 13 Pro Max LiDAR Capture")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(StudioTheme.secondaryText)
                        .padding(.top, 4)

                    // Mode 1: ARKit LiDAR Scene Mesh
                    CaptureModeCard(
                        icon: "cube.transparent",
                        title: "LiDAR Scene & Object Mesh",
                        subtitle: "Real-time metric 3D mesh reconstruction via ARKit LiDAR. Exports .OBJ directly to your Ryzen 7 KIRI Studio.",
                        badge: hasLiDAR ? "LiDAR Ready" : "Requires Pro iPhone"
                    ) {
                        showLiDARScanner = true
                    }

                    // Mode 2: Apple RoomPlan
                    CaptureModeCard(
                        icon: "square.split.bottomrightquarter",
                        title: "LiDAR Room & Floor Plan",
                        subtitle: "Apple RoomPlan captures walls, doors, windows, and furniture into a clean parametric .USDZ layout.",
                        badge: RoomCaptureSession.isSupported ? "RoomPlan Ready" : "iOS 16+ LiDAR"
                    ) {
                        showRoomPlanScanner = true
                    }

                    // Hint Card for Web Photogrammetry / 3DGS
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Photogrammetry & 3DGS")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(StudioTheme.primaryText)
                        Text("For high-poly Photo Scan or 3D Gaussian Splatting, open KIRI Studio Web at port 5173 in Safari on this iPhone to upload 4K photos or orbit videos to your Ryzen 7 Docker worker.")
                            .font(.footnote)
                            .foregroundColor(StudioTheme.secondaryText)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(StudioTheme.surface)
                    .cornerRadius(12)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(StudioTheme.border, lineWidth: 1)
                    )
                }
                .padding(18)
            }
            .background(StudioTheme.canvas.ignoresSafeArea())
            .navigationTitle("KIRI LiDAR")
        }
        .fullScreenCover(isPresented: $showLiDARScanner) {
            LiDARSceneScannerView(serverURL: serverURL)
        }
        .fullScreenCover(isPresented: $showRoomPlanScanner) {
            RoomPlanScannerView(serverURL: serverURL)
        }
        .onAppear { testConnection() }
    }

    private func testConnection() {
        Task {
            guard let client = KiriAPIClient(serverURLString: serverURL) else {
                await MainActor.run {
                    isOnline = false
                    healthStatus = "Invalid URL"
                }
                return
            }
            do {
                let res = try await client.checkHealth()
                await MainActor.run {
                    isOnline = res.status == "ok"
                    healthStatus = res.gpu_workers_online > 0
                        ? "Online (\(res.gpu_workers_online) worker)"
                        : "Online (Preview)"
                }
            } catch {
                await MainActor.run {
                    isOnline = false
                    healthStatus = "Offline"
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
