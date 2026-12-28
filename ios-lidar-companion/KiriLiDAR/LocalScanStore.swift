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

    var shortBadge: String {
        switch self {
        case .objectCapture: return "Object"
        case .lidarMesh: return "LiDAR"
        case .roomPlan: return "RoomPlan"
        }
    }
}

struct LocalScanRecord: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    var mode: LocalScanMode
    var fileName: String
    var thumbnailFileName: String?
    var createdAt: Date
    var fileSizeBytes: Int64
    var widthMeters: Float
    var heightMeters: Float
    var depthMeters: Float
    var vertexCount: Int
    var triangleCount: Int
    var notes: String

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }

    var fileExtension: String {
        (fileName as NSString).pathExtension.uppercased()
    }

    func formattedDimensions(useInches: Bool = false) -> String {
        guard widthMeters > 0.001 || heightMeters > 0.001 else { return "Metric" }
        if useInches {
            let factor: Float = 39.3701
            return String(format: "%.1f × %.1f × %.1f in", widthMeters * factor, heightMeters * factor, depthMeters * factor)
        }
        return String(format: "%.0f × %.0f × %.0f cm", widthMeters * 100, heightMeters * 100, depthMeters * 100)
    }
}

/// 100% offline local scan library stored in Documents/KiriScans (visible in iOS Files app).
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

    func thumbnailURL(for scan: LocalScanRecord) -> URL? {
        guard let name = scan.thumbnailFileName else { return nil }
        let url = scansDirectory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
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
        let prefix = String(id.uuidString.prefix(8))
        let fileName = "\(prefix).\(ext)"
        let destURL = scansDirectory.appendingPathComponent(fileName)

        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: sourceFileURL, to: destURL)

        let attrs = try FileManager.default.attributesOfItem(atPath: destURL.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0

        let metrics = MeshProcessor.inspectMesh(url: destURL)
        let thumbName = "\(prefix)_thumb.jpg"
        let thumbDest = scansDirectory.appendingPathComponent(thumbName)
        let hasThumb = MeshProcessor.generateThumbnail(for: destURL, outputURL: thumbDest)

        let record = LocalScanRecord(
            id: id,
            title: finalTitle,
            mode: mode,
            fileName: fileName,
            thumbnailFileName: hasThumb ? thumbName : nil,
            createdAt: Date(),
            fileSizeBytes: size,
            widthMeters: metrics.widthMeters,
            heightMeters: metrics.heightMeters,
            depthMeters: metrics.depthMeters,
            vertexCount: metrics.vertexCount,
            triangleCount: metrics.triangleCount,
            notes: notes
        )
        scans.insert(record, at: 0)
        persist()
        return record
    }

    /// Replaces the geometry file of an existing scan (for example, after Floor/Sphere Cropping)
    /// and regenerates its 3D thumbnail and metric dimensions.
    @discardableResult
    func replaceScanFile(for scan: LocalScanRecord, with newFileURL: URL) throws -> LocalScanRecord {
        guard let idx = scans.firstIndex(where: { $0.id == scan.id }) else {
            return scan
        }
        let ext = newFileURL.pathExtension.isEmpty ? "obj" : newFileURL.pathExtension.lowercased()
        let prefix = String(scan.id.uuidString.prefix(8))
        let newFileName = "\(prefix)_edited.\(ext)"
        let destURL = scansDirectory.appendingPathComponent(newFileName)

        let oldURL = fileURL(for: scan)
        if oldURL != destURL {
            try? FileManager.default.removeItem(at: oldURL)
        }
        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: newFileURL, to: destURL)

        let attrs = try FileManager.default.attributesOfItem(atPath: destURL.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let metrics = MeshProcessor.inspectMesh(url: destURL)

        let thumbName = "\(prefix)_thumb.jpg"
        let thumbDest = scansDirectory.appendingPathComponent(thumbName)
        let hasThumb = MeshProcessor.generateThumbnail(for: destURL, outputURL: thumbDest)

        scans[idx].fileName = newFileName
        scans[idx].fileSizeBytes = size
        scans[idx].widthMeters = metrics.widthMeters
        scans[idx].heightMeters = metrics.heightMeters
        scans[idx].depthMeters = metrics.depthMeters
        scans[idx].vertexCount = metrics.vertexCount
        scans[idx].triangleCount = metrics.triangleCount
        scans[idx].thumbnailFileName = hasThumb ? thumbName : scans[idx].thumbnailFileName
        persist()
        return scans[idx]
    }

    func deleteScan(_ scan: LocalScanRecord) {
        try? FileManager.default.removeItem(at: fileURL(for: scan))
        if let thumb = scan.thumbnailFileName {
            try? FileManager.default.removeItem(at: scansDirectory.appendingPathComponent(thumb))
        }
        scans.removeAll { $0.id == scan.id }
        persist()
    }

    func renameScan(_ scan: LocalScanRecord, to newTitle: String) {
        guard let idx = scans.firstIndex(where: { $0.id == scan.id }) else { return }
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        scans[idx].title = trimmed
        persist()
    }
}
