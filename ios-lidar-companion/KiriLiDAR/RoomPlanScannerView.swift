import RoomPlan
import SwiftUI

/// Standalone Offline Apple RoomPlan Scanner for iPhone 13 Pro Max.
/// Saves parametric .USDZ rooms & floor plans directly to LocalScanStore on-device.
final class RoomPlanController: NSObject, RoomCaptureViewDelegate, RoomCaptureSessionDelegate, ObservableObject {
    @Published var isDone = false
    @Published var finalRoom: CapturedRoom?
    weak var captureView: RoomCaptureView?

    override init() {
        super.init()
    }

    required init?(coder: NSCoder) {
        super.init()
    }

    func encode(with coder: NSCoder) {}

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
        true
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
            .appendingPathComponent("room_\(Int(Date().timeIntervalSince1970)).usdz")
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
    @ObservedObject var store: LocalScanStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = RoomPlanController()
    @State private var roomTitle = "Room Floor Plan"
    @State private var errorMessage: String?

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
                    VStack(spacing: 10) {
                        TextField("Room Name", text: $roomTitle)
                            .textFieldStyle(.roundedBorder)
                        Button {
                            saveRoomLocally()
                        } label: {
                            Text("Save Room Plan (.USDZ) Offline")
                                .fontWeight(.bold)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(StudioTheme.accent)
                                .foregroundColor(StudioTheme.accentInk)
                                .cornerRadius(12)
                        }
                    }
                    .padding()
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .padding()
                }
            }
        }
        .alert("RoomPlan Error", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func saveRoomLocally() {
        do {
            let usdzURL = try controller.exportUSDZ()
            try store.saveScan(
                title: roomTitle,
                mode: .roomPlan,
                sourceFileURL: usdzURL,
                notes: "Offline Apple RoomPlan parametric layout (.USDZ)"
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
