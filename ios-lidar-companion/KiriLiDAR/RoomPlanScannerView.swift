import RoomPlan
import SwiftUI

/// Apple RoomPlan Parametric Room & Floor Plan Scanner (iPhone 13 Pro Max, iOS 16+).
/// Captures walls, openings, and furniture and exports a USDZ room model to KIRI Studio.
final class RoomPlanController: NSObject, RoomCaptureViewDelegate, RoomCaptureSessionDelegate, ObservableObject {
    @Published var isDone = false
    @Published var finalRoom: CapturedRoom?
    weak var captureView: RoomCaptureView?

    func start(on view: RoomCaptureView) {
        self.captureView = view
        view.delegate = self
        view.captureSession.delegate = self
        let config = RoomCaptureSession.Configuration()
        view.captureSession.run(configuration: config)
    }

    func finishScan() {
        captureView?.captureSession.stop()
    }

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        return true
    }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        DispatchQueue.main.async {
            self.finalRoom = processedResult
            self.isDone = true
        }
    }

    func exportUSDZ() throws -> URL {
        guard let room = finalRoom else {
            throw NSError(domain: "KiriRoomPlan", code: 1, userInfo: [NSLocalizedDescriptionKey: "Room processing not complete"])
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("iphone13pm_room_\(Int(Date().timeIntervalSince1970)).usdz")
        try room.export(to: url, exportOptions: .parametric)
        return url
    }
}

struct RoomCaptureRepresentable: UIViewRepresentable {
    let controller: RoomPlanController

    func makeUIView(context: Context) -> RoomCaptureView {
        let view = RoomCaptureView(frame: .zero)
        controller.start(on: view)
        return view
    }

    func updateUIView(_ uiView: RoomCaptureView, context: Context) {}
}

struct RoomPlanScannerView: View {
    let serverURL: String
    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = RoomPlanController()
    @State private var uploading = false
    @State private var message: String?

    var body: some View {
        ZStack {
            if RoomCaptureSession.isSupported {
                RoomCaptureRepresentable(controller: controller)
                    .ignoresSafeArea()
            } else {
                Text("Apple RoomPlan requires a LiDAR-equipped iPhone (iPhone 12 Pro / 13 Pro Max or newer).")
                    .padding()
            }

            VStack {
                HStack {
                    Button("Cancel") { dismiss() }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                    Spacer()
                    if !controller.isDone {
                        Button("Finish Room") { controller.finishScan() }
                            .fontWeight(.semibold)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(StudioTheme.accent)
                            .foregroundColor(StudioTheme.accentInk)
                            .clipShape(Capsule())
                    }
                }
                .padding()

                Spacer()

                if controller.isDone {
                    Button {
                        uploadRoom()
                    } label: {
                        HStack {
                            if uploading { ProgressView().tint(StudioTheme.accentInk) }
                            Text(uploading ? "Uploading Room .USDZ..." : "Send Room Plan (.USDZ) to KIRI Studio")
                                .fontWeight(.bold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(StudioTheme.accent)
                        .foregroundColor(StudioTheme.accentInk)
                        .cornerRadius(12)
                    }
                    .disabled(uploading)
                    .padding()
                }
            }
        }
        .alert("RoomPlan Upload", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button("OK") {
                if message?.contains("Uploaded") == true { dismiss() }
            }
        } message: {
            Text(message ?? "")
        }
    }

    private func uploadRoom() {
        uploading = true
        Task {
            do {
                let usdzURL = try controller.exportUSDZ()
                guard let api = KiriAPIClient(serverURLString: serverURL) else {
                    throw URLError(.badURL)
                }
                let scanId = try await api.uploadLiDARScan(
                    title: "iPhone 13 Pro Max Room Scan",
                    description: "Apple RoomPlan parametric LiDAR floor plan (.USDZ)",
                    fileURL: usdzURL
                )
                await MainActor.run {
                    uploading = false
                    message = "Uploaded RoomPlan scan (ID: \(scanId)) to KIRI Studio!"
                }
            } catch {
                await MainActor.run {
                    uploading = false
                    message = "Upload failed: \(error.localizedDescription)"
                }
            }
        }
    }
}
