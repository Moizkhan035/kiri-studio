import Foundation
import RealityKit
import SwiftUI

/// 100% On-Device Photogrammetry Scanner for iPhone 13 Pro Max (iOS 17+).
/// Uses Apple's ObjectCaptureSession (LiDAR-guided bounding box + 360° orbit guidance)
/// followed immediately by offline on-device PhotogrammetrySession reconstruction to textured .USDZ!
@MainActor
final class StandaloneObjectCaptureController: ObservableObject {
    enum Phase {
        case capturing
        case reconstructing(progress: Double, message: String)
        case completed(URL)
        case failed(String)
    }

    @Published var session: ObjectCaptureSession?
    @Published var phase: Phase = .capturing
    @Published var shotCount: Int = 0
    @Published var isCompletedPass: Bool = false

    private var imagesFolder: URL?
    private var checkpointsFolder: URL?
    private var photogrammetrySession: PhotogrammetrySession?

    func startCapture() {
        guard ObjectCaptureSession.isSupported else {
            phase = .failed("On-device Object Capture requires an iPhone with LiDAR running iOS 17 or later.")
            return
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ObjectCapture_\(UUID().uuidString.prefix(8))", isDirectory: true)
        let imgs = workDir.appendingPathComponent("Images", isDirectory: true)
        let ckpts = workDir.appendingPathComponent("Checkpoints", isDirectory: true)
        try? FileManager.default.createDirectory(at: imgs, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: ckpts, withIntermediateDirectories: true)

        self.imagesFolder = imgs
        self.checkpointsFolder = ckpts

        let captureSession = ObjectCaptureSession()
        var config = ObjectCaptureSession.Configuration()
        config.checkpointDirectory = ckpts
        config.isOverCaptureEnabled = false
        captureSession.start(imagesDirectory: imgs, configuration: config)
        self.session = captureSession
        self.phase = .capturing

        observeSession(captureSession)
    }

    private func observeSession(_ captureSession: ObjectCaptureSession) {
        Task { [weak self] in
            for await count in captureSession.numberOfShotsTakenUpdates {
                self?.shotCount = count
            }
        }
        Task { [weak self] in
            for await passed in captureSession.userCompletedScanPassUpdates {
                self?.isCompletedPass = passed
            }
        }
        Task { [weak self] in
            for await state in captureSession.stateUpdates {
                guard let self else { return }
                switch state {
                case .completed:
                    await self.startOnDeviceReconstruction()
                case .failed(let error):
                    self.phase = .failed("Capture failed: \(error.localizedDescription)")
                default:
                    break
                }
            }
        }
    }

    func startDetecting() {
        _ = session?.startDetecting()
    }

    func startCapturing() {
        session?.startCapturing()
    }

    func beginNewPassAfterFlip() {
        session?.beginNewScanPassAfterFlip()
    }

    func finishCapture() {
        session?.finish()
    }

    func cancelAll() {
        session?.cancel()
        photogrammetrySession?.cancel()
        session = nil
        photogrammetrySession = nil
    }

    private func startOnDeviceReconstruction() async {
        guard let imagesFolder else {
            phase = .failed("Missing captured images folder.")
            return
        }

        session = nil
        phase = .reconstructing(progress: 0.05, message: "Preparing on-device neural photogrammetry...")

        let outputURL = imagesFolder
            .deletingLastPathComponent()
            .appendingPathComponent("object_scan.usdz")

        do {
            var config = PhotogrammetrySession.Configuration()
            config.checkpointDirectory = checkpointsFolder
            let pgSession = try PhotogrammetrySession(input: imagesFolder, configuration: config)
            self.photogrammetrySession = pgSession

            try pgSession.process(requests: [
                .modelFile(url: outputURL, detail: .reduced)
            ])

            for try await output in pgSession.outputs {
                switch output {
                case .requestProgress(_, let fraction):
                    self.phase = .reconstructing(
                        progress: max(0.05, min(0.99, fraction)),
                        message: "Reconstructing textured 3D mesh on iPhone (\(Int(fraction * 100))%)..."
                    )
                case .requestComplete(_, let result):
                    if case .modelFile(let url) = result {
                        self.phase = .completed(url)
                    }
                case .requestError(_, let err):
                    self.phase = .failed("Reconstruction failed: \(err.localizedDescription)")
                case .processingCancelled:
                    self.phase = .failed("Reconstruction cancelled.")
                default:
                    break
                }
            }
        } catch {
            self.phase = .failed("Photogrammetry error: \(error.localizedDescription)")
        }
    }
}

struct ObjectCaptureScannerView: View {
    @ObservedObject var store: LocalScanStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = StandaloneObjectCaptureController()
    @State private var scanTitle = "3D Object Scan"
    @State private var savedNotice: String?

    var body: some View {
        ZStack {
            StudioTheme.canvas.ignoresSafeArea()

            switch controller.phase {
            case .capturing:
                if let session = controller.session {
                    ObjectCaptureView(session: session)
                        .ignoresSafeArea()

                    VStack {
                        HStack {
                            Button {
                                controller.cancelAll()
                                dismiss()
                            } label: {
                                Label("Close", systemImage: "xmark")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }
                            Spacer()
                            Text("\(controller.shotCount) shots")
                                .font(.caption.monospaced().weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .padding()

                        Spacer()

                        captureControls(for: session)
                            .padding()
                    }
                } else {
                    ProgressView("Initializing Object Capture...")
                }

            case .reconstructing(let progress, let message):
                VStack(spacing: 18) {
                    ProgressView(value: progress)
                        .tint(StudioTheme.accent)
                        .frame(maxWidth: 280)
                    Text("Building 3D Model Offline")
                        .font(.title3.weight(.bold))
                        .foregroundColor(StudioTheme.primaryText)
                    Text(message)
                        .font(.footnote)
                        .foregroundColor(StudioTheme.secondaryText)
                        .multilineTextAlignment(.center)
                    Button("Cancel") {
                        controller.cancelAll()
                        dismiss()
                    }
                    .foregroundColor(.red)
                    .padding(.top, 8)
                }
                .padding(28)

            case .completed(let usdzURL):
                VStack(spacing: 16) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 48))
                        .foregroundColor(StudioTheme.accent)
                    Text("Textured 3D Model Ready!")
                        .font(.title3.weight(.bold))
                        .foregroundColor(StudioTheme.primaryText)
                    TextField("Name this scan", text: $scanTitle)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 300)
                    Button {
                        do {
                            try store.saveScan(
                                title: scanTitle,
                                mode: .objectCapture,
                                sourceFileURL: usdzURL,
                                notes: "On-device Apple Object Capture (\(controller.shotCount) photos, textured USDZ)"
                            )
                            dismiss()
                        } catch {
                            savedNotice = error.localizedDescription
                        }
                    } label: {
                        Text("Save to iPhone Scan Library")
                            .fontWeight(.bold)
                            .frame(maxWidth: 300)
                            .padding(.vertical, 14)
                            .background(StudioTheme.accent)
                            .foregroundColor(StudioTheme.accentInk)
                            .cornerRadius(12)
                    }
                }
                .padding(24)

            case .failed(let err):
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                        .foregroundColor(.orange)
                    Text(err)
                        .font(.subheadline)
                        .foregroundColor(StudioTheme.primaryText)
                        .multilineTextAlignment(.center)
                    Button("Back") { dismiss() }
                        .buttonStyle(.borderedProminent)
                        .tint(StudioTheme.accent)
                }
                .padding(28)
            }
        }
        .onAppear { controller.startCapture() }
        .onDisappear { controller.cancelAll() }
        .alert("Save Error", isPresented: Binding(get: { savedNotice != nil }, set: { if !$0 { savedNotice = nil } })) {
            Button("OK") {}
        } message: {
            Text(savedNotice ?? "")
        }
    }

    @ViewBuilder
    private func captureControls(for session: ObjectCaptureSession) -> some View {
        VStack(spacing: 10) {
            if session.state == .ready {
                Button {
                    controller.startDetecting()
                } label: {
                    Text("Continue — Detect Object Bounds")
                        .fontWeight(.bold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(StudioTheme.accent)
                        .foregroundColor(StudioTheme.accentInk)
                        .cornerRadius(10)
                }
            } else if session.state == .detecting {
                Button {
                    controller.startCapturing()
                } label: {
                    Text("Start 360° Guided Capture")
                        .fontWeight(.bold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(StudioTheme.accent)
                        .foregroundColor(StudioTheme.accentInk)
                        .cornerRadius(10)
                }
            } else if session.state == .capturing {
                HStack(spacing: 10) {
                    if controller.isCompletedPass {
                        Button {
                            controller.beginNewPassAfterFlip()
                        } label: {
                            Text("Flip & Scan Bottom")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(StudioTheme.surface)
                                .foregroundColor(StudioTheme.primaryText)
                                .cornerRadius(10)
                        }
                    }

                    Button {
                        controller.finishCapture()
                    } label: {
                        Text("Finish & Reconstruct")
                            .fontWeight(.bold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(StudioTheme.accent)
                            .foregroundColor(StudioTheme.accentInk)
                            .cornerRadius(10)
                    }
                    .disabled(controller.shotCount < 15)
                }
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}
