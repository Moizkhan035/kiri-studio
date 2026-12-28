import Foundation
import Metal
import MetalKit
import ModelIO
import SceneKit
import SceneKit.ModelIO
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
/// Supports USDZ, OBJ, STL, and Colored ASCII PLY across SceneKit viewport, thumbnails,
/// metric inspection, and triangle-level Floor/Sphere cropping.
enum MeshProcessor {

    /// Universal 3D loader for iOS SceneKit:
    /// - Colored ASCII .PLY -> native SCNGeometry with per-vertex RGB colors & smooth normals
    /// - .USDZ / .OBJ -> SCNScene(url:)
    /// - .STL / fallback -> MDLAsset -> SCNScene(mdlAsset:)
    static func loadScene(from url: URL) -> SCNScene? {
        let ext = url.pathExtension.lowercased()
        if ext == "ply" {
            if let plyScene = loadColoredPLYScene(from: url) {
                return plyScene
            }
        }

        if let direct = try? SCNScene(url: url, options: [.checkConsistency: false]) {
            if !direct.rootNode.childNodes.isEmpty {
                return direct
            }
        }

        if let device = MTLCreateSystemDefaultDevice() {
            let allocator = MTKMeshBufferAllocator(device: device)
            let asset = MDLAsset(url: url, vertexDescriptor: nil, bufferAllocator: allocator)
            asset.loadTextures()
            let scene = SCNScene(mdlAsset: asset)
            if !scene.rootNode.childNodes.isEmpty {
                return scene
            }
        }
        return nil
    }

    /// Parses our ASCII Colored .PLY into a real SceneKit scene with vivid per-vertex RGB colors.
    private static func loadColoredPLYScene(from url: URL) -> SCNScene? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let lines = text.split(whereSeparator: \.isNewline)
        var vertexCount = 0
        var faceCount = 0
        var hasColor = false
        var headerEndIdx = -1

        for (idx, rawLine) in lines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("element vertex ") {
                vertexCount = Int(line.split(separator: " ").last ?? "0") ?? 0
            } else if line.hasPrefix("element face ") {
                faceCount = Int(line.split(separator: " ").last ?? "0") ?? 0
            } else if line.hasPrefix("property uchar red") {
                hasColor = true
            } else if line == "end_header" {
                headerEndIdx = idx
                break
            }
        }

        guard headerEndIdx >= 0, vertexCount > 0, headerEndIdx + vertexCount < lines.count else {
            return nil
        }

        var positions = [SCNVector3]()
        positions.reserveCapacity(vertexCount)
        var colors = [SIMD4<Float>]()
        if hasColor { colors.reserveCapacity(vertexCount) }

        for i in 0..<vertexCount {
            let parts = lines[headerEndIdx + 1 + i].split(separator: " ")
            guard parts.count >= 3,
                  let x = Float(parts[0]),
                  let y = Float(parts[1]),
                  let z = Float(parts[2]) else { continue }
            positions.append(SCNVector3(x, y, z))

            if hasColor, parts.count >= 6,
               let r = Float(parts[3]),
               let g = Float(parts[4]),
               let b = Float(parts[5]) {
                colors.append(SIMD4<Float>(r / 255.0, g / 255.0, b / 255.0, 1.0))
            } else if hasColor {
                colors.append(SIMD4<Float>(0.75, 0.78, 0.82, 1.0))
            }
        }

        var indices = [UInt32]()
        indices.reserveCapacity(faceCount * 3)
        let faceStart = headerEndIdx + 1 + vertexCount
        let maxFaceLines = min(faceCount, max(0, lines.count - faceStart))
        for f in 0..<maxFaceLines {
            let parts = lines[faceStart + f].split(separator: " ")
            guard parts.count >= 4,
                  let n = Int(parts[0]), n >= 3,
                  let i0 = UInt32(parts[1]),
                  let i1 = UInt32(parts[2]),
                  let i2 = UInt32(parts[3]),
                  Int(i0) < positions.count,
                  Int(i1) < positions.count,
                  Int(i2) < positions.count else { continue }
            indices.append(i0)
            indices.append(i1)
            indices.append(i2)
        }

        guard !positions.isEmpty, !indices.isEmpty else { return nil }

        // Compute smooth vertex normals so PBR lighting looks sculpted instead of flat
        var normals = [SIMD3<Float>](repeating: SIMD3<Float>(0, 0, 0), count: positions.count)
        var t = 0
        while t + 2 < indices.count {
            let a = Int(indices[t])
            let b = Int(indices[t + 1])
            let c = Int(indices[t + 2])
            let pa = SIMD3<Float>(positions[a].x, positions[a].y, positions[a].z)
            let pb = SIMD3<Float>(positions[b].x, positions[b].y, positions[b].z)
            let pc = SIMD3<Float>(positions[c].x, positions[c].y, positions[c].z)
            let fn = simd_cross(pb - pa, pc - pa)
            normals[a] += fn
            normals[b] += fn
            normals[c] += fn
            t += 3
        }
        let scnNormals = normals.map { n -> SCNVector3 in
            let len = simd_length(n)
            if len > 1e-6 {
                let u = n / len
                return SCNVector3(u.x, u.y, u.z)
            }
            return SCNVector3(0, 1, 0)
        }

        var sources: [SCNGeometrySource] = [
            SCNGeometrySource(vertices: positions),
            SCNGeometrySource(normals: scnNormals),
        ]

        if hasColor && colors.count == positions.count {
            let colorData = colors.withUnsafeBytes { Data($0) }
            let colorSource = SCNGeometrySource(
                data: colorData,
                semantic: .color,
                vectorCount: colors.count,
                usesFloatComponents: true,
                componentsPerVector: 4,
                bytesPerComponent: MemoryLayout<Float>.size,
                dataOffset: 0,
                dataStride: MemoryLayout<SIMD4<Float>>.stride
            )
            sources.append(colorSource)
        }

        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: sources, elements: [element])

        let mat = SCNMaterial()
        mat.lightingModel = .physicallyBased
        mat.diffuse.contents = UIColor.white
        mat.roughness.contents = 0.72
        mat.metalness.contents = 0.04
        mat.isDoubleSided = true
        geometry.materials = [mat]

        let scene = SCNScene()
        let node = SCNNode(geometry: geometry)
        node.name = "ColoredLiDARMesh"
        scene.rootNode.addChildNode(node)
        return scene
    }

    /// Inspects real-world metric dimensions (meters) and polygon count of any saved 3D model.
    static func inspectMesh(url: URL) -> MeshMetrics {
        guard let scene = loadScene(from: url) else {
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
              let srcScene = loadScene(from: modelURL) else {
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

    /// Writes a standard ASCII .PLY mesh with per-vertex RGB colors.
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

    /// Performs real on-device triangle-level cropping (Floor Plane Slice, Sphere Crop, or Auto Floor Alignment).
    /// Preserves per-vertex RGB colors when cropping Colored LiDAR .PLY scans!
    static func cropMesh(sourceURL: URL, mode: CropMode) throws -> URL {
        guard let scene = loadScene(from: sourceURL) else {
            throw NSError(domain: "KiriCrop", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not read 3D mesh for cropping."])
        }

        struct Tri {
            let a: SIMD3<Float>
            let b: SIMD3<Float>
            let c: SIMD3<Float>
            let ca: SIMD3<UInt8>?
            let cb: SIMD3<UInt8>?
            let cc: SIMD3<UInt8>?
        }

        var rawTriangles: [Tri] = []
        var anyVertexColor = false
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

            var vColors: [SIMD3<UInt8>]? = nil
            if let cSource = geom.sources(for: .color).first,
               cSource.usesFloatComponents,
               cSource.componentsPerVector >= 3,
               cSource.vectorCount == vSource.vectorCount {
                anyVertexColor = true
                var arr: [SIMD3<UInt8>] = []
                arr.reserveCapacity(cSource.vectorCount)
                cSource.data.withUnsafeBytes { rawBuf in
                    let base = rawBuf.baseAddress!
                    for idx in 0..<cSource.vectorCount {
                        let offset = cSource.dataOffset + idx * cSource.dataStride
                        let ptr = base.advanced(by: offset).assumingMemoryBound(to: Float.self)
                        arr.append(SIMD3<UInt8>(
                            UInt8(max(0, min(255, ptr[0] * 255.0))),
                            UInt8(max(0, min(255, ptr[1] * 255.0))),
                            UInt8(max(0, min(255, ptr[2] * 255.0)))
                        ))
                    }
                }
                vColors = arr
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
                            rawTriangles.append(Tri(
                                a: verts[i0], b: verts[i1], c: verts[i2],
                                ca: vColors?[i0], cb: vColors?[i1], cc: vColors?[i2]
                            ))
                        }
                    }
                }
            }
        }

        guard !rawTriangles.isEmpty else {
            throw NSError(domain: "KiriCrop", code: 2, userInfo: [NSLocalizedDescriptionKey: "No triangle geometry found in model."])
        }

        let center = (minBounds + maxBounds) * 0.5
        let centered = rawTriangles.map { t in
            Tri(a: t.a - center, b: t.b - center, c: t.c - center, ca: t.ca, cb: t.cb, cc: t.cc)
        }

        let filtered: [Tri]
        switch mode {
        case .floorPlane(let minY, let flip):
            filtered = centered.filter { t in
                let cy = (t.a.y + t.b.y + t.c.y) / 3.0
                return flip ? (cy <= minY) : (cy >= minY)
            }
        case .sphere(let radius, let centerY, let keepOutside):
            let rSq = radius * radius
            let sc = SIMD3<Float>(0, centerY, 0)
            filtered = centered.filter { t in
                let centroid = (t.a + t.b + t.c) / 3.0
                let dSq = simd_length_squared(centroid - sc)
                return keepOutside ? (dSq >= rSq) : (dSq <= rSq)
            }
        case .autoFloorAlign:
            filtered = centered
        }

        guard !filtered.isEmpty else {
            throw NSError(domain: "KiriCrop", code: 3, userInfo: [NSLocalizedDescriptionKey: "Crop removed all geometry — widen the crop region and try again."])
        }

        var newMin = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var newMax = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for t in filtered {
            newMin = simd_min(newMin, simd_min(t.a, simd_min(t.b, t.c)))
            newMax = simd_max(newMax, simd_max(t.a, simd_max(t.b, t.c)))
        }
        let alignOffset = SIMD3<Float>((newMin.x + newMax.x) * 0.5, newMin.y, (newMin.z + newMax.z) * 0.5)

        if anyVertexColor {
            var posOut: [SIMD3<Float>] = []
            var colOut: [SIMD3<UInt8>] = []
            var triOut: [(Int, Int, Int)] = []
            posOut.reserveCapacity(filtered.count * 3)
            colOut.reserveCapacity(filtered.count * 3)
            triOut.reserveCapacity(filtered.count)
            for t in filtered {
                let idx = posOut.count
                posOut.append(t.a - alignOffset)
                posOut.append(t.b - alignOffset)
                posOut.append(t.c - alignOffset)
                colOut.append(t.ca ?? SIMD3<UInt8>(190, 196, 204))
                colOut.append(t.cb ?? SIMD3<UInt8>(190, 196, 204))
                colOut.append(t.cc ?? SIMD3<UInt8>(190, 196, 204))
                triOut.append((idx, idx + 1, idx + 2))
            }
            let outURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("cropped_\(Int(Date().timeIntervalSince1970)).ply")
            try writeColoredPLY(positions: posOut, colors: colOut, triangleIndices: triOut, to: outURL)
            return outURL
        }

        var obj = "# Cropped offline in KIRI Scanner (iPhone 13 Pro Max)\n"
        obj.reserveCapacity(filtered.count * 120)
        var vIdx = 1
        for t in filtered {
            let pa = t.a - alignOffset
            let pb = t.b - alignOffset
            let pc = t.c - alignOffset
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
