import Foundation

enum LocalScanMode: String, Codable, CaseIterable, Identifiable {
    case objectCapture = "Object Capture"
    case lidarMesh = "LiDAR Scene"
    case roomPlan = "RoomPlan"

    var id: String { rawValue }

    var systemIcon: String {
        switch self {
        case .objectCapture: return "camera.viewfinder"
        case .lidarMesh: return "cube.transparent"
        case .roomPlan: return "square.split.bottomrightquarter"
        }
    }
}

struct LocalScanRecord: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    var mode: LocalScanMode
    var fileName: String
    var createdAt: Date
    var fileSizeBytes: Int64
    var notes: String

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }

    var fileExtension: String {
        (fileName as NSString).pathExtension.uppercased()
    }
}

/// 100% offline local scan library stored in the iPhone's Documents/KiriScans folder.
/// Also visible in the iOS Files app because UIFileSharingEnabled = true.
@MainActor
final class LocalScanStore: ObservableObject {
    @Published private(set) var scans: [LocalScanRecord] = []

    let scansDirectory: URL
    private let indexURL: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.scansDirectory = docs.appendingPathComponent("KiriScans", isDirectory: true)
        self.indexURL = scansDirectory.appendingPathComponent("index.json")
        try? FileManager.default.createDirectory(at: scansDirectory, withIntermediateDirectories: true)
        load()
    }

    func fileURL(for scan: LocalScanRecord) -> URL {
        scansDirectory.appendingPathComponent(scan.fileName)
    }

    func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([LocalScanRecord].self, from: data) else {
            scans = []
            return
        }
        scans = decoded.filter { FileManager.default.fileExists(atPath: fileURL(for: $0).path) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(scans) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    @discardableResult
    func saveScan(
        title: String,
        mode: LocalScanMode,
        sourceFileURL: URL,
        notes: String = ""
    ) throws -> LocalScanRecord {
        let id = UUID()
        let ext = sourceFileURL.pathExtension.isEmpty ? "usdz" : sourceFileURL.pathExtension.lowercased()
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = cleanTitle.isEmpty ? "\(mode.rawValue) Scan" : cleanTitle
        let fileName = "\(id.uuidString.prefix(8)).\(ext)"
        let destURL = scansDirectory.appendingPathComponent(fileName)

        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: sourceFileURL, to: destURL)

        let attrs = try FileManager.default.attributesOfItem(atPath: destURL.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0

        let record = LocalScanRecord(
            id: id,
            title: finalTitle,
            mode: mode,
            fileName: fileName,
            createdAt: Date(),
            fileSizeBytes: size,
            notes: notes
        )
        scans.insert(record, at: 0)
        persist()
        return record
    }

    func deleteScan(_ scan: LocalScanRecord) {
        try? FileManager.default.removeItem(at: fileURL(for: scan))
        scans.removeAll { $0.id == scan.id }
        persist()
    }

    func renameScan(_ scan: LocalScanRecord, to newTitle: String) {
        guard let idx = scans.firstIndex(where: { $0.id == scan.id }) else { return }
        scans[idx].title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        persist()
    }
}
