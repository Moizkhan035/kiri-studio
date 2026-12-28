import Foundation
import Metal
import MetalKit
import ModelIO
import SceneKit
import simd
import UIKit

struct MeshMetrics {
    let widthMeters: Float
    let heightMeters: Float
    let depthMeters: Float
    let vertexCount: Int
    let triangleCount: Int
}

enum CropMode {
    case floorPlane(minY: Float, flip: Bool)
    case sphere(radius: Float, centerY: Float, keepOutside: Bool)
    case autoFloorAlign
}

/// Pure on-device 3D geometry & rendering utilities for iPhone 13 Pro Max.
/// Handles metric bounding-box inspection, offscreen 3D studio thumbnail rendering,
/// RGB vertex-colored PLY writing, and real triangle-level Floor/Sphere mesh cropping.
enum MeshProcessor {

    /// Inspects real-world metric dimensions (meters) and polygon count of a saved 3D model.
    static func inspectMesh(url: URL) -> MeshMetrics {
        guard let scene = try? SCNScene(url: url, options: [.checkConsistency: false]) else {
            return MeshMetrics(widthMeters: 0, heightMeters: 0, depthMeters: 0, vertexCount: 0, triangleCount: 0)
        }
        let (minV, maxV) = scene.rootNode.boundingBox
        let w = max(0, maxV.x - minV.x)
        let h = max(0, maxV.y - minV.y)
        let d = max(0, maxV.z - minV.z)

        var totalVerts = 0
        var totalTris = 0
        scene.rootNode.enumerateChildNodes { node, _ in
            guard let geom = node.geometry else { return }
            if let posSrc = geom.sources(for: .vertex).first {
                totalVerts += posSrc.vectorCount
            }
            for element in geom.elements {
                totalTris += element.primitiveCount
            }
        }
        return MeshMetrics(
            widthMeters: w,
            heightMeters: h,
            depthMeters: d,
            vertexCount: totalVerts,
            triangleCount: totalTris
        )
    }

    /// Renders a studio-lit 3D preview JPEG offscreen using SceneKit's Metal SCNRenderer.
    static func generateThumbnail(for modelURL: URL, outputURL: URL) -> Bool {
        guard let device = MTLCreateSystemDefaultDevice(),
              let srcScene = try? SCNScene(url: modelURL, options: [.checkConsistency: false]) else {
            return false
        }

        let scene = SCNScene()
        scene.background.contents = UIColor(red: 0.10, green: 0.12, blue: 0.15, alpha: 1.0)

        let container = SCNNode()
        for child in srcScene.rootNode.childNodes {
            container.addChildNode(child)
        }

        let (minV, maxV) = container.boundingBox
        let cx = (minV.x + maxV.x) * 0.5
        let cy = (minV.y + maxV.y) * 0.5
        let cz = (minV.z + maxV.z) * 0.5
        let maxDim = max(0.05, max(maxV.x - minV.x, max(maxV.y - minV.y, maxV.z - minV.z)))

        container.position = SCNVector3(-cx, -cy, -cz)
        let wrapper = SCNNode()
        wrapper.addChildNode(container)
        wrapper.eulerAngles = SCNVector3(-0.22, 0.55, 0)
        scene.rootNode.addChildNode(wrapper)

        // Three-point studio lighting
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 450
        scene.rootNode.addChildNode(ambient)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 1100
        key.eulerAngles = SCNVector3(-0.7, 0.6, 0)
        scene.rootNode.addChildNode(key)

        let rim = SCNNode()
        rim.light = SCNLight()
        rim.light?.type = .directional
        rim.light?.intensity = 500
        rim.light?.color = UIColor(red: 0.45, green: 0.90, blue: 0.85, alpha: 1)
        rim.eulerAngles = SCNVector3(0.4, -2.4, 0)
        scene.rootNode.addChildNode(rim)

        let camNode = SCNNode()
        camNode.camera = SCNCamera()
        camNode.camera?.fieldOfView = 38
        camNode.camera?.zNear = 0.01
        camNode.camera?.zFar = 100
        camNode.position = SCNVector3(0, 0, maxDim * 2.1)
        scene.rootNode.addChildNode(camNode)

        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camNode
        renderer.autoenablesDefaultLighting = true

        let image = renderer.snapshot(atTime: 0, with: CGSize(width: 480, height: 360), antialiasingMode: .multisampling4X)
        guard let jpegData = image.jpegData(compressionQuality: 0.86) else { return false }
        do {
            try jpegData.write(to: outputURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Writes a fast, standard ASCII .PLY mesh with per-vertex RGB colors (compatible with Blender, MeshLab, KIRI Studio).
    static func writeColoredPLY(
        positions: [SIMD3<Float>],
        colors: [SIMD3<UInt8>],
        triangleIndices: [(Int, Int, Int)],
        to outputURL: URL
    ) throws {
        var out = String()
        out.reserveCapacity(positions.count * 38 + triangleIndices.count * 22 + 256)
        out += "ply\n"
        out += "format ascii 1.0\n"
        out += "comment Generated offline by KIRI Scanner (iPhone 13 Pro Max LiDAR + RGB)\n"
        out += "element vertex \(positions.count)\n"
        out += "property float x\n"
        out += "property float y\n"
        out += "property float z\n"
        out += "property uchar red\n"
        out += "property uchar green\n"
        out += "property uchar blue\n"
        out += "element face \(triangleIndices.count)\n"
        out += "property list uchar int vertex_indices\n"
        out += "end_header\n"

        for i in 0..<positions.count {
            let p = positions[i]
            let c = i < colors.count ? colors[i] : SIMD3<UInt8>(195, 200, 208)
            out += String(format: "%.5f %.5f %.5f %u %u %u\n", p.x, p.y, p.z, c.x, c.y, c.z)
        }
        for (a, b, c) in triangleIndices {
            out += "3 \(a) \(b) \(c)\n"
        }

        try out.write(to: outputURL, atomically: true, encoding: .utf8)
    }

    /// Performs real on-device triangle-level cropping (Floor Plane Slice, Sphere Crop, or Auto Floor Alignment)
    /// and outputs a clean centered .OBJ mesh.
    static func cropMesh(sourceURL: URL, mode: CropMode) throws -> URL {
        guard let scene = try? SCNScene(url: sourceURL, options: [.checkConsistency: false]) else {
            throw NSError(domain: "KiriCrop", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not read 3D mesh for cropping."])
        }

        // Gather all world-space triangles from SceneKit geometry sources
        var rawTriangles: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = []
        var minBounds = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var maxBounds = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)

        scene.rootNode.enumerateChildNodes { node, _ in
            guard let geom = node.geometry,
                  let vSource = geom.sources(for: .vertex).first else { return }

            let worldTransform = node.simdWorldTransform
            var verts: [SIMD3<Float>] = []
            verts.reserveCapacity(vSource.vectorCount)

            vSource.data.withUnsafeBytes { rawBuf in
                let base = rawBuf.baseAddress!
                for idx in 0..<vSource.vectorCount {
                    let offset = vSource.dataOffset + idx * vSource.dataStride
                    let ptr = base.advanced(by: offset).assumingMemoryBound(to: Float.self)
                    let local = SIMD4<Float>(ptr[0], ptr[1], ptr[2], 1.0)
                    let w = worldTransform * local
                    let p = SIMD3<Float>(w.x, w.y, w.z)
                    verts.append(p)
                    minBounds = simd_min(minBounds, p)
                    maxBounds = simd_max(maxBounds, p)
                }
            }

            for element in geom.elements where element.primitiveType == .triangles {
                let triCount = element.primitiveCount
                let bpi = element.bytesPerIndex
                element.data.withUnsafeBytes { idxBuf in
                    let base = idxBuf.baseAddress!
                    func readIndex(_ i: Int) -> Int {
                        if bpi == 4 {
                            return Int(base.advanced(by: i * 4).assumingMemoryBound(to: UInt32.self).pointee)
                        } else {
                            return Int(base.advanced(by: i * 2).assumingMemoryBound(to: UInt16.self).pointee)
                        }
                    }
                    for t in 0..<triCount {
                        let i0 = readIndex(t * 3)
                        let i1 = readIndex(t * 3 + 1)
                        let i2 = readIndex(t * 3 + 2)
                        if i0 < verts.count, i1 < verts.count, i2 < verts.count {
                            rawTriangles.append((verts[i0], verts[i1], verts[i2]))
                        }
                    }
                }
            }
        }

        guard !rawTriangles.isEmpty else {
            throw NSError(domain: "KiriCrop", code: 2, userInfo: [NSLocalizedDescriptionKey: "No triangle geometry found in model."])
        }

        // Center mesh around origin (with Y centered) so gizmo coordinates match viewport coordinates
        let center = (minBounds + maxBounds) * 0.5
        let centeredTris = rawTriangles.map { (a, b, c) in
            (a - center, b - center, c - center)
        }

        let filtered: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)]
        switch mode {
        case .floorPlane(let minY, let flip):
            filtered = centeredTris.filter { (a, b, c) in
                let cy = (a.y + b.y + c.y) / 3.0
                return flip ? (cy <= minY) : (cy >= minY)
            }
        case .sphere(let radius, let centerY, let keepOutside):
            let rSq = radius * radius
            let sc = SIMD3<Float>(0, centerY, 0)
            filtered = centeredTris.filter { (a, b, c) in
                let centroid = (a + b + c) / 3.0
                let dSq = simd_length_squared(centroid - sc)
                return keepOutside ? (dSq >= rSq) : (dSq <= rSq)
            }
        case .autoFloorAlign:
            filtered = centeredTris
        }

        guard !filtered.isEmpty else {
            throw NSError(domain: "KiriCrop", code: 3, userInfo: [NSLocalizedDescriptionKey: "Crop removed all geometry — widen the crop region and try again."])
        }

        // Recompute bounds and align floor to Y = 0
        var newMin = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var newMax = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for (a, b, c) in filtered {
            newMin = simd_min(newMin, simd_min(a, simd_min(b, c)))
            newMax = simd_max(newMax, simd_max(a, simd_max(b, c)))
        }
        let alignOffset = SIMD3<Float>((newMin.x + newMax.x) * 0.5, newMin.y, (newMin.z + newMax.z) * 0.5)

        // Write clean ASCII OBJ file
        var obj = "# Cropped offline in KIRI Scanner (iPhone 13 Pro Max)\n"
        obj.reserveCapacity(filtered.count * 120)
        var vIdx = 1
        for (a, b, c) in filtered {
            let pa = a - alignOffset
            let pb = b - alignOffset
            let pc = c - alignOffset
            obj += String(format: "v %.5f %.5f %.5f\n", pa.x, pa.y, pa.z)
            obj += String(format: "v %.5f %.5f %.5f\n", pb.x, pb.y, pb.z)
            obj += String(format: "v %.5f %.5f %.5f\n", pc.x, pc.y, pc.z)
            obj += "f \(vIdx) \(vIdx + 1) \(vIdx + 2)\n"
            vIdx += 3
        }

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cropped_\(Int(Date().timeIntervalSince1970)).obj")
        try obj.write(to: outURL, atomically: true, encoding: .utf8)
        return outURL
    }
}
