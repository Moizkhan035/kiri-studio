import Foundation
import MetalKit
import ModelIO

enum ExportFormat: String, CaseIterable, Identifiable {
    case usdz = "usdz"
    case obj = "obj"
    case stl = "stl"
    case ply = "ply"

    var id: String { rawValue }
    var label: String { ".\(rawValue.uppercased())" }
}

/// On-device 3D format converter using Apple ModelIO (100% offline on iPhone).
enum ModelExporter {
    static func convert(sourceURL: URL, to format: ExportFormat, baseName: String) throws -> URL {
        let safeBase = baseName
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        let filename = "\(safeBase.isEmpty ? "kiri_scan" : safeBase).\(format.rawValue)"
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent(filename)

        if FileManager.default.fileExists(atPath: outURL.path) {
            try FileManager.default.removeItem(at: outURL)
        }

        // Fast path: source is already in requested format
        if sourceURL.pathExtension.lowercased() == format.rawValue {
            try FileManager.default.copyItem(at: sourceURL, to: outURL)
            return outURL
        }

        guard let device = MTLCreateSystemDefaultDevice() else {
            throw NSError(domain: "KiriExporter", code: 1, userInfo: [NSLocalizedDescriptionKey: "Metal device unavailable"])
        }
        let allocator = MTKMeshBufferAllocator(device: device)
        let asset = MDLAsset(url: sourceURL, vertexDescriptor: nil, bufferAllocator: allocator)

        guard MDLAsset.canExportFileExtension(format.rawValue) else {
            throw NSError(
                domain: "KiriExporter",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "iOS ModelIO cannot export to .\(format.rawValue.uppercased()) from this source."]
            )
        }

        try asset.export(to: outURL)
        return outURL
    }
}
