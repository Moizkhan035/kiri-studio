import Foundation
import MetalKit
import ModelIO
import SceneKit

enum ExportFormat: String, CaseIterable, Identifiable {
    case usdz = "usdz"
    case obj = "obj"
    case stl = "stl"
    case ply = "ply"

    var id: String { rawValue }
    var label: String { ".\(rawValue.uppercased())" }
}

/// On-device 3D format converter supporting USDZ (via SceneKit), OBJ, STL, and PLY (via ModelIO).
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

        // Native iOS USDZ export via SceneKit (works for OBJ, PLY, and STL sources!)
        if format == .usdz {
            guard let scene = MeshProcessor.loadScene(from: sourceURL) else {
                throw NSError(domain: "KiriExporter", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not load 3D scene for USDZ export."])
            }
            let ok = scene.write(to: outURL, options: nil, delegate: nil, progressHandler: nil)
            if ok && FileManager.default.fileExists(atPath: outURL.path) {
                return outURL
            }
            throw NSError(domain: "KiriExporter", code: 4, userInfo: [NSLocalizedDescriptionKey: "iOS SceneKit could not write USDZ from this mesh."])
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
