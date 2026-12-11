import Foundation
import ModelIO
import SceneKit
import SceneKit.ModelIO
import simd
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

private struct PackedVec3 {
    var x: Float
    var y: Float
    var z: Float
}

enum ExportFormat: String, CaseIterable, Identifiable {
    case usdz
    case obj
    case stl
    case watertightSTL
    case ply

    var id: String { rawValue }

    var fileName: String {
        switch self {
        case .usdz: return "model.usdz"
        case .obj: return "model.obj"
        case .stl: return "model.stl"
        case .watertightSTL: return "model_watertight.stl"
        case .ply: return "model.ply"
        }
    }

    var title: String {
        switch self {
        case .usdz: return "USDZ (Apple / AR)"
        case .obj: return "OBJ (Universal)"
        case .stl: return "STL (Malla directa)"
        case .watertightSTL: return "STL Sólido (Impresión 3D)"
        case .ply: return "PLY (Nube / Malla)"
        }
    }

    var subtitle: String {
        switch self {
        case .usdz: return "QuickLook, Reality Composer, Blender"
        case .obj: return "Blender, Maya, Unity, Unreal"
        case .stl: return "CAD e impresión 3D estándar"
        case .watertightSTL: return "Cierra huecos con voxelización para slicers"
        case .ply: return "MeshLab, CloudCompare, Blender"
        }
    }
}

enum MeshExportError: LocalizedError {
    case emptyMesh
    case formatNotSupported(String)
    case voxelizationFailed

    var errorDescription: String? {
        switch self {
        case .emptyMesh:
            return "La malla 3D está vacía y no se puede exportar."
        case .formatNotSupported(let ext):
            return "El sistema no pudo exportar al formato .\(ext)."
        case .voxelizationFailed:
            return "No se pudo cerrar la malla (voxelización fallida)."
        }
    }
}

enum MeshExporter {

    // MARK: - Unified Conversion

    static func convert(primaryURL: URL, outputFolder: URL, format: ExportFormat) throws -> URL {
        let outURL = outputFolder.appendingPathComponent(format.fileName)
        if FileManager.default.fileExists(atPath: outURL.path) {
            return outURL
        }

        switch format {
        case .usdz:
            if primaryURL.pathExtension.lowercased() == "usdz" && primaryURL.lastPathComponent == format.fileName {
                return primaryURL
            }
            let mesh = try MeshData.from(url: primaryURL)
            try exportUSDZ(meshData: mesh, to: outURL)

        case .obj:
            if primaryURL.pathExtension.lowercased() == "usdz" {
                try exportOBJFromAsset(usdzURL: primaryURL, to: outURL)
            } else {
                let mesh = try MeshData.from(url: primaryURL)
                try exportOBJ(meshData: mesh, to: outURL)
            }

        case .stl:
            let mesh = try MeshData.from(url: primaryURL)
            try exportBinarySTL(meshData: mesh, to: outURL)

        case .watertightSTL:
            let mesh = try MeshData.from(url: primaryURL)
            let closed = try makeWatertight(meshData: mesh, divisions: 96)
            try exportBinarySTL(meshData: closed, to: outURL)

        case .ply:
            let mesh = try MeshData.from(url: primaryURL)
            try exportPLY(meshData: mesh, to: outURL)
        }

        return outURL
    }

    // MARK: - ModelIO Mesh Builder

    static func makeMDLMesh(from meshData: MeshData) throws -> MDLMesh {
        guard !meshData.isEmpty else { throw MeshExportError.emptyMesh }

        let allocator = MDLMeshBufferDataAllocator()
        let vertexCount = meshData.vertices.count
        var packed = [PackedVertex]()
        packed.reserveCapacity(vertexCount)

        let hasNormals = meshData.normals.count == vertexCount
        for i in 0..<vertexCount {
            let v = meshData.vertices[i]
            let n = hasNormals ? meshData.normals[i] : SIMD3<Float>(0, 1, 0)
            packed.append(PackedVertex(px: v.x, py: v.y, pz: v.z, nx: n.x, ny: n.y, nz: n.z))
        }

        let vertexData = packed.withUnsafeBytes { Data($0) }
        let vertexBuffer = allocator.newBuffer(with: vertexData, type: .vertex)

        var indices = [UInt32]()
        indices.reserveCapacity(meshData.faces.count * 3)
        for face in meshData.faces {
            indices.append(face.x)
            indices.append(face.y)
            indices.append(face.z)
        }
        let indexData = indices.withUnsafeBytes { Data($0) }
        let indexBuffer = allocator.newBuffer(with: indexData, type: .index)

        let descriptor = MDLVertexDescriptor()
        descriptor.attributes[0] = MDLVertexAttribute(
            name: MDLVertexAttributePosition,
            format: .float3,
            offset: 0,
            bufferIndex: 0
        )
        descriptor.attributes[1] = MDLVertexAttribute(
            name: MDLVertexAttributeNormal,
            format: .float3,
            offset: 12,
            bufferIndex: 0
        )
        descriptor.layouts[0] = MDLVertexBufferLayout(stride: MemoryLayout<PackedVertex>.stride)

        let scattering = MDLPhysicallyPlausibleScatteringFunction()
        scattering.baseColor.float3Value = SIMD3<Float>(0.78, 0.82, 0.86)
        scattering.roughness.floatValue = 0.55
        scattering.metallic.floatValue = 0.05

        let material = MDLMaterial(name: "LidarForgeMaterial", scatteringFunction: scattering)
        let submesh = MDLSubmesh(
            indexBuffer: indexBuffer,
            indexCount: indices.count,
            indexType: .uInt32,
            geometryType: .triangles,
            material: material
        )

        return MDLMesh(
            vertexBuffer: vertexBuffer,
            vertexCount: vertexCount,
            descriptor: descriptor,
            submeshes: [submesh]
        )
    }

    // MARK: - Exporters

    private static func fileHasContent(_ url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int64 else {
            return false
        }
        return size > 0
    }

    static func makeSCNGeometry(from meshData: MeshData) throws -> SCNGeometry {
        guard !meshData.isEmpty else { throw MeshExportError.emptyMesh }

        let vertexCount = meshData.vertices.count
        var packedPositions = [PackedVec3]()
        packedPositions.reserveCapacity(vertexCount)
        for v in meshData.vertices {
            packedPositions.append(PackedVec3(x: v.x, y: v.y, z: v.z))
        }
        let posData = packedPositions.withUnsafeBytes { Data($0) }
        let vertexSource = SCNGeometrySource(
            data: posData,
            semantic: .vertex,
            vectorCount: vertexCount,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.stride,
            dataOffset: 0,
            dataStride: MemoryLayout<PackedVec3>.stride
        )

        var sources: [SCNGeometrySource] = [vertexSource]

        let hasNormals = meshData.normals.count == vertexCount
        var packedNormals = [PackedVec3]()
        packedNormals.reserveCapacity(vertexCount)
        for i in 0..<vertexCount {
            let n = hasNormals ? meshData.normals[i] : SIMD3<Float>(0, 1, 0)
            packedNormals.append(PackedVec3(x: n.x, y: n.y, z: n.z))
        }
        let normData = packedNormals.withUnsafeBytes { Data($0) }
        let normalSource = SCNGeometrySource(
            data: normData,
            semantic: .normal,
            vectorCount: vertexCount,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.stride,
            dataOffset: 0,
            dataStride: MemoryLayout<PackedVec3>.stride
        )
        sources.append(normalSource)

        let hasColors = meshData.colors?.count == vertexCount
        if hasColors, let colors = meshData.colors {
            var packedColors = [PackedVec3]()
            packedColors.reserveCapacity(vertexCount)
            for c in colors {
                packedColors.append(PackedVec3(x: c.x, y: c.y, z: c.z))
            }
            let colorData = packedColors.withUnsafeBytes { Data($0) }
            let colorSource = SCNGeometrySource(
                data: colorData,
                semantic: .color,
                vectorCount: vertexCount,
                usesFloatComponents: true,
                componentsPerVector: 3,
                bytesPerComponent: MemoryLayout<Float>.stride,
                dataOffset: 0,
                dataStride: MemoryLayout<PackedVec3>.stride
            )
            sources.append(colorSource)
        }

        var indices = [UInt32]()
        indices.reserveCapacity(meshData.faces.count * 3)
        for f in meshData.faces {
            indices.append(f.x)
            indices.append(f.y)
            indices.append(f.z)
        }
        let indexData = indices.withUnsafeBytes { Data($0) }
        let element = SCNGeometryElement(
            data: indexData,
            primitiveType: .triangles,
            primitiveCount: meshData.faces.count,
            bytesPerIndex: MemoryLayout<UInt32>.stride
        )

        let geometry = SCNGeometry(sources: sources, elements: [element])
        let material = SCNMaterial()
        material.isDoubleSided = true
        material.lightingModel = .physicallyBased
        material.roughness.contents = 0.75
        material.metalness.contents = 0.05
        #if canImport(UIKit)
        material.diffuse.contents = hasColors
            ? UIColor.white
            : UIColor(red: 0.78, green: 0.82, blue: 0.86, alpha: 1.0)
        #elseif canImport(AppKit)
        material.diffuse.contents = hasColors
            ? NSColor.white
            : NSColor(red: 0.78, green: 0.82, blue: 0.86, alpha: 1.0)
        #endif
        geometry.materials = [material]
        return geometry
    }

    static func exportUSDZ(meshData: MeshData, to url: URL) throws {
        try? FileManager.default.removeItem(at: url)

        // Prefer SceneKit export first so per-vertex colors and double-sided shading persist in USDZ
        let geometry = try makeSCNGeometry(from: meshData)
        let scene = SCNScene()
        scene.rootNode.addChildNode(SCNNode(geometry: geometry))
        let ok = scene.write(to: url, options: nil, delegate: nil, progressHandler: nil)
        if ok && fileHasContent(url) {
            return
        }

        try? FileManager.default.removeItem(at: url)
        if MDLAsset.canExportFileExtension("usdz") {
            let allocator = MDLMeshBufferDataAllocator()
            let asset = MDLAsset(bufferAllocator: allocator)
            let mesh = try makeMDLMesh(from: meshData)
            asset.add(mesh)
            try? asset.export(to: url)
            if fileHasContent(url) {
                return
            }
        }

        throw MeshExportError.formatNotSupported("usdz")
    }

    static func exportOBJFromAsset(usdzURL: URL, to objURL: URL) throws {
        if MDLAsset.canExportFileExtension("obj") {
            let asset = MDLAsset(url: usdzURL)
            if (try? asset.export(to: objURL)) != nil,
               let attrs = try? FileManager.default.attributesOfItem(atPath: objURL.path),
               let size = attrs[.size] as? Int64,
               size > 64 {
                return
            }
        }
        let mesh = try MeshData.from(url: usdzURL)
        try exportOBJ(meshData: mesh, to: objURL)
    }

    static func exportOBJ(meshData: MeshData, to url: URL) throws {
        guard !meshData.isEmpty else { throw MeshExportError.emptyMesh }

        var lines: [String] = []
        lines.reserveCapacity(meshData.vertices.count * 2 + meshData.faces.count + 4)
        lines.append("# Exported by LidarForge")
        lines.append("o LidarForgeMesh")

        let colors = (meshData.colors?.count == meshData.vertices.count) ? meshData.colors : nil
        for i in 0..<meshData.vertices.count {
            let v = meshData.vertices[i]
            if let c = colors?[i] {
                lines.append(String(format: "v %.6f %.6f %.6f %.4f %.4f %.4f", v.x, v.y, v.z, c.x, c.y, c.z))
            } else {
                lines.append(String(format: "v %.6f %.6f %.6f", v.x, v.y, v.z))
            }
        }

        let hasNormals = meshData.normals.count == meshData.vertices.count
        if hasNormals {
            for n in meshData.normals {
                lines.append(String(format: "vn %.5f %.5f %.5f", n.x, n.y, n.z))
            }
        }

        for f in meshData.faces {
            let a = f.x + 1
            let b = f.y + 1
            let c = f.z + 1
            if hasNormals {
                lines.append("f \(a)//\(a) \(b)//\(b) \(c)//\(c)")
            } else {
                lines.append("f \(a) \(b) \(c)")
            }
        }

        let content = lines.joined(separator: "\n") + "\n"
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    static func exportBinarySTL(meshData: MeshData, to url: URL) throws {
        guard !meshData.isEmpty else { throw MeshExportError.emptyMesh }

        let faceCount = UInt32(meshData.faces.count)
        var data = Data(capacity: 84 + Int(faceCount) * 50)

        // 80-byte header
        let headerString = "LidarForge Binary STL (units: meters)"
        var headerBytes = [UInt8](headerString.utf8)
        if headerBytes.count < 80 {
            headerBytes.append(contentsOf: repeatElement(0, count: 80 - headerBytes.count))
        } else if headerBytes.count > 80 {
            headerBytes = Array(headerBytes.prefix(80))
        }
        data.append(contentsOf: headerBytes)

        var leCount = faceCount.littleEndian
        withUnsafeBytes(of: &leCount) { data.append(contentsOf: $0) }

        func appendFloat32(_ value: Float) {
            var bits = value.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
        }

        func appendVec3(_ v: SIMD3<Float>) {
            appendFloat32(v.x)
            appendFloat32(v.y)
            appendFloat32(v.z)
        }

        let vertexCount = meshData.vertices.count
        for face in meshData.faces {
            let i0 = Int(face.x)
            let i1 = Int(face.y)
            let i2 = Int(face.z)
            guard i0 < vertexCount, i1 < vertexCount, i2 < vertexCount else { continue }

            let v0 = meshData.vertices[i0]
            let v1 = meshData.vertices[i1]
            let v2 = meshData.vertices[i2]

            let rawNormal = simd_cross(v1 - v0, v2 - v0)
            let len = simd_length(rawNormal)
            let normal = len > 1e-7 ? (rawNormal / len) : SIMD3<Float>(0, 1, 0)

            appendVec3(normal)
            appendVec3(v0)
            appendVec3(v1)
            appendVec3(v2)

            var attrByteCount: UInt16 = 0
            withUnsafeBytes(of: &attrByteCount) { data.append(contentsOf: $0) }
        }

        try data.write(to: url, options: .atomic)
    }

    static func exportPLY(meshData: MeshData, to url: URL) throws {
        guard !meshData.isEmpty else { throw MeshExportError.emptyMesh }

        let hasNormals = meshData.normals.count == meshData.vertices.count
        let hasColors = meshData.colors?.count == meshData.vertices.count

        var lines: [String] = []
        lines.reserveCapacity(meshData.vertices.count + meshData.faces.count + 16)
        lines.append("ply")
        lines.append("format ascii 1.0")
        lines.append("comment Exported by LidarForge")
        lines.append("element vertex \(meshData.vertices.count)")
        lines.append("property float x")
        lines.append("property float y")
        lines.append("property float z")
        if hasNormals {
            lines.append("property float nx")
            lines.append("property float ny")
            lines.append("property float nz")
        }
        if hasColors {
            lines.append("property uchar red")
            lines.append("property uchar green")
            lines.append("property uchar blue")
        }
        lines.append("element face \(meshData.faces.count)")
        lines.append("property list uchar int vertex_indices")
        lines.append("end_header")

        for i in 0..<meshData.vertices.count {
            let v = meshData.vertices[i]
            var row = String(format: "%.6f %.6f %.6f", v.x, v.y, v.z)
            if hasNormals {
                let n = meshData.normals[i]
                row += String(format: " %.5f %.5f %.5f", n.x, n.y, n.z)
            }
            if hasColors, let c = meshData.colors?[i] {
                let r = Int(min(max(c.x * 255.0, 0), 255))
                let g = Int(min(max(c.y * 255.0, 0), 255))
                let b = Int(min(max(c.z * 255.0, 0), 255))
                row += " \(r) \(g) \(b)"
            }
            lines.append(row)
        }

        for f in meshData.faces {
            lines.append("3 \(f.x) \(f.y) \(f.z)")
        }

        let content = lines.joined(separator: "\n") + "\n"
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: - Watertight Repair for 3D Printing

    static func makeWatertight(meshData: MeshData, divisions: Int32 = 96) throws -> MeshData {
        let allocator = MDLMeshBufferDataAllocator()
        let asset = MDLAsset(bufferAllocator: allocator)
        let mdlMesh = try makeMDLMesh(from: meshData)
        asset.add(mdlMesh)

        let voxelArray = MDLVoxelArray(asset: asset, divisions: divisions, patchRadius: 0.0)
        guard let closedMesh = voxelArray.mesh(using: allocator) else {
            throw MeshExportError.voxelizationFailed
        }
        let repaired = MeshData.from(mdlMesh: closedMesh)
        guard !repaired.isEmpty else {
            throw MeshExportError.voxelizationFailed
        }
        return repaired
    }
}
