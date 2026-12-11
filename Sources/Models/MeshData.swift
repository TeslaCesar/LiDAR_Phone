import Foundation
import simd
#if canImport(ARKit) && os(iOS)
import ARKit
#endif
import ModelIO

/// Tightly packed 24-byte vertex layout for ModelIO / Metal buffers.
/// Never pass SIMD3<Float> directly into MDLMesh buffers because its Swift stride is 16 bytes.
struct PackedVertex {
    var px: Float
    var py: Float
    var pz: Float
    var nx: Float
    var ny: Float
    var nz: Float
}

struct MeshData {
    var vertices: [SIMD3<Float>]
    var normals: [SIMD3<Float>]
    var colors: [SIMD3<Float>]?
    var faces: [SIMD3<UInt32>]

    var isEmpty: Bool {
        vertices.isEmpty || faces.isEmpty
    }

    var boundingBox: (min: SIMD3<Float>, max: SIMD3<Float>, size: SIMD3<Float>) {
        guard let first = vertices.first else {
            return (.zero, .zero, .zero)
        }
        var minV = first
        var maxV = first
        for v in vertices {
            minV = simd_min(minV, v)
            maxV = simd_max(maxV, v)
        }
        return (minV, maxV, maxV - minV)
    }

    /// Centers the mesh horizontally (X/Z) and rests its bottom at Y = 0 if requested.
    func centered() -> MeshData {
        guard !vertices.isEmpty else { return self }
        let box = boundingBox
        let center = (box.min + box.max) * 0.5
        let offset = SIMD3<Float>(center.x, box.min.y, center.z)
        let shifted = vertices.map { $0 - offset }
        return MeshData(vertices: shifted, normals: normals, colors: colors, faces: faces)
    }

#if canImport(ARKit) && os(iOS)
    // MARK: - ARKit Extraction

    static func from(
        anchors: [ARMeshAnchor],
        excludeFloorAndWalls: Bool = false,
        maxRangeMeters: Float? = nil,
        cameraFrame: ARFrame? = nil,
        colorKeyframes: [ColorKeyframe] = []
    ) -> MeshData {
        var allVertices: [SIMD3<Float>] = []
        var allNormals: [SIMD3<Float>] = []
        var allColors: [SIMD3<Float>] = []
        var allFaces: [SIMD3<UInt32>] = []

        let cameraOrigin: SIMD3<Float> = {
            guard let frame = cameraFrame else { return .zero }
            let col = frame.camera.transform.columns.3
            return SIMD3<Float>(col.x, col.y, col.z)
        }()

        let pixelSampler = cameraFrame.flatMap { FrameColorSampler(frame: $0) }
        defer { pixelSampler?.unlock() }

        for anchor in anchors {
            let geometry = anchor.geometry
            let vertexCount = geometry.vertices.count
            let faceCount = geometry.faces.count
            guard vertexCount > 0, faceCount > 0 else { continue }

            let transform = anchor.transform
            let normalMatrix = float3x3(
                SIMD3<Float>(transform.columns.0.x, transform.columns.0.y, transform.columns.0.z),
                SIMD3<Float>(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z),
                SIMD3<Float>(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z)
            )

            let vertexPtr = geometry.vertices.buffer.contents()
            let vertexOffset = geometry.vertices.offset
            let vertexStride = geometry.vertices.stride

            let normalPtr = geometry.normals.buffer.contents()
            let normalOffset = geometry.normals.offset
            let normalStride = geometry.normals.stride

            let classificationSource = geometry.classification
            let classificationPtr = classificationSource?.buffer.contents()

            let facePtr = geometry.faces.buffer.contents()
            let bytesPerIndex = geometry.faces.bytesPerIndex
            let indicesPerFace = geometry.faces.indexCountPerPrimitive
            guard indicesPerFace == 3 else { continue }

            // Track which local vertices are actually referenced after classification filtering.
            var localToGlobal = [Int](repeating: -1, count: vertexCount)

            func worldPosition(for localIdx: Int) -> SIMD3<Float> {
                let vAddr = vertexPtr.advanced(by: vertexOffset + localIdx * vertexStride)
                let lx = vAddr.loadUnaligned(fromByteOffset: 0, as: Float.self)
                let ly = vAddr.loadUnaligned(fromByteOffset: 4, as: Float.self)
                let lz = vAddr.loadUnaligned(fromByteOffset: 8, as: Float.self)
                let worldPos4 = transform * SIMD4<Float>(lx, ly, lz, 1.0)
                return SIMD3<Float>(worldPos4.x, worldPos4.y, worldPos4.z)
            }

            func globalIndex(for localIdx: Int) -> UInt32 {
                if localToGlobal[localIdx] != -1 {
                    return UInt32(localToGlobal[localIdx])
                }

                let worldPos = worldPosition(for: localIdx)

                let nAddr = normalPtr.advanced(by: normalOffset + localIdx * normalStride)
                let nx = nAddr.loadUnaligned(fromByteOffset: 0, as: Float.self)
                let ny = nAddr.loadUnaligned(fromByteOffset: 4, as: Float.self)
                let nz = nAddr.loadUnaligned(fromByteOffset: 8, as: Float.self)
                let worldNorm = simd_normalize(normalMatrix * SIMD3<Float>(nx, ny, nz))
                let safeNorm = worldNorm.x.isNaN ? SIMD3<Float>(0, 1, 0) : worldNorm

                let color = ColorKeyframeBuffer.sampleColor(
                    in: colorKeyframes,
                    worldPos: worldPos,
                    worldNormal: safeNorm
                ) ?? pixelSampler?.sampleColor(atWorldPosition: worldPos)
                  ?? SIMD3<Float>(0.76, 0.80, 0.84)

                let globalIdx = allVertices.count
                allVertices.append(worldPos)
                allNormals.append(safeNorm)
                allColors.append(color)
                localToGlobal[localIdx] = globalIdx
                return UInt32(globalIdx)
            }

            for f in 0..<faceCount {
                if excludeFloorAndWalls,
                   let cSrc = classificationSource,
                   let cPtr = classificationPtr,
                   f < cSrc.count {
                    let classAddr = cPtr.advanced(by: cSrc.offset + f * cSrc.stride)
                    let rawClass = classAddr.loadUnaligned(fromByteOffset: 0, as: UInt8.self)
                    if let classification = ARMeshClassification(rawValue: Int(rawClass)) {
                        if classification == .floor || classification == .wall || classification == .ceiling {
                            continue
                        }
                    }
                }

                let baseByte = f * indicesPerFace * bytesPerIndex
                let i0: Int
                let i1: Int
                let i2: Int
                if bytesPerIndex == 4 {
                    i0 = Int(facePtr.loadUnaligned(fromByteOffset: baseByte, as: UInt32.self))
                    i1 = Int(facePtr.loadUnaligned(fromByteOffset: baseByte + 4, as: UInt32.self))
                    i2 = Int(facePtr.loadUnaligned(fromByteOffset: baseByte + 8, as: UInt32.self))
                } else {
                    i0 = Int(facePtr.loadUnaligned(fromByteOffset: baseByte, as: UInt16.self))
                    i1 = Int(facePtr.loadUnaligned(fromByteOffset: baseByte + 2, as: UInt16.self))
                    i2 = Int(facePtr.loadUnaligned(fromByteOffset: baseByte + 4, as: UInt16.self))
                }

                guard i0 < vertexCount, i1 < vertexCount, i2 < vertexCount else { continue }

                if let maxRange = maxRangeMeters {
                    let p0 = worldPosition(for: i0)
                    let p1 = worldPosition(for: i1)
                    let p2 = worldPosition(for: i2)
                    let centroid = (p0 + p1 + p2) / 3.0
                    if simd_distance(centroid, cameraOrigin) > maxRange {
                        continue
                    }
                }

                let g0 = globalIndex(for: i0)
                let g1 = globalIndex(for: i1)
                let g2 = globalIndex(for: i2)
                allFaces.append(SIMD3<UInt32>(g0, g1, g2))
            }
        }

        return MeshData(
            vertices: allVertices,
            normals: allNormals,
            colors: allColors.isEmpty ? nil : allColors,
            faces: allFaces
        )
    }
#endif

    // MARK: - ModelIO Loading

    static func from(url: URL) throws -> MeshData {
        let asset = MDLAsset(url: url)
        var vertices: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var faces: [SIMD3<UInt32>] = []

        func traverse(object: MDLObject, parentTransform: matrix_float4x4) {
            let localTransform = object.transform?.matrix ?? matrix_identity_float4x4
            let worldTransform = simd_mul(parentTransform, localTransform)

            if let mesh = object as? MDLMesh {
                appendMDLMesh(mesh, transform: worldTransform, to: &vertices, normals: &normals, faces: &faces)
            }

            for child in object.children.objects {
                traverse(object: child, parentTransform: worldTransform)
            }
        }

        for i in 0..<asset.count {
            let obj = asset.object(at: i)
            traverse(object: obj, parentTransform: matrix_identity_float4x4)
        }

        if normals.count != vertices.count {
            normals = computeSmoothNormals(vertices: vertices, faces: faces)
        }

        return MeshData(vertices: vertices, normals: normals, colors: nil, faces: faces)
    }

    static func from(mdlMesh: MDLMesh) -> MeshData {
        var vertices: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var faces: [SIMD3<UInt32>] = []
        appendMDLMesh(mdlMesh, transform: matrix_identity_float4x4, to: &vertices, normals: &normals, faces: &faces)
        if normals.count != vertices.count || normals.allSatisfy({ simd_length($0) < 0.01 }) {
            normals = computeSmoothNormals(vertices: vertices, faces: faces)
        }
        return MeshData(vertices: vertices, normals: normals, colors: nil, faces: faces)
    }

    private static func appendMDLMesh(
        _ mesh: MDLMesh,
        transform: matrix_float4x4,
        to vertices: inout [SIMD3<Float>],
        normals: inout [SIMD3<Float>],
        faces: inout [SIMD3<UInt32>]
    ) {
        guard let posAttr = mesh.vertexDescriptor.attributeNamed(MDLVertexAttributePosition),
              posAttr.bufferIndex < mesh.vertexBuffers.count,
              let layout = mesh.vertexDescriptor.layouts[posAttr.bufferIndex] as? MDLVertexBufferLayout,
              layout.stride > 0 else {
            return
        }

        let posMap = mesh.vertexBuffers[posAttr.bufferIndex].map()
        let posBase = posMap.bytes
        let posStride = layout.stride
        let posOffset = posAttr.offset

        let normAttr = mesh.vertexDescriptor.attributeNamed(MDLVertexAttributeNormal)
        let normMap: MDLMeshBufferMap? = {
            guard let na = normAttr, na.bufferIndex < mesh.vertexBuffers.count else { return nil }
            if na.bufferIndex == posAttr.bufferIndex { return posMap }
            return mesh.vertexBuffers[na.bufferIndex].map()
        }()
        let normStride: Int = {
            guard let na = normAttr,
                  let nl = mesh.vertexDescriptor.layouts[na.bufferIndex] as? MDLVertexBufferLayout else { return 0 }
            return nl.stride
        }()

        let normalMatrix = float3x3(
            SIMD3<Float>(transform.columns.0.x, transform.columns.0.y, transform.columns.0.z),
            SIMD3<Float>(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z),
            SIMD3<Float>(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z)
        )

        let baseVertexIndex = UInt32(vertices.count)
        let count = mesh.vertexCount

        for i in 0..<count {
            let vPtr = posBase.advanced(by: i * posStride + posOffset)
            let px = vPtr.load(fromByteOffset: 0, as: Float.self)
            let py = vPtr.load(fromByteOffset: 4, as: Float.self)
            let pz = vPtr.load(fromByteOffset: 8, as: Float.self)
            let world4 = transform * SIMD4<Float>(px, py, pz, 1.0)
            vertices.append(SIMD3<Float>(world4.x, world4.y, world4.z))

            if let na = normAttr, let nMap = normMap, normStride > 0 {
                let nPtr = nMap.bytes.advanced(by: i * normStride + na.offset)
                let nx = nPtr.load(fromByteOffset: 0, as: Float.self)
                let ny = nPtr.load(fromByteOffset: 4, as: Float.self)
                let nz = nPtr.load(fromByteOffset: 8, as: Float.self)
                let wn = simd_normalize(normalMatrix * SIMD3<Float>(nx, ny, nz))
                normals.append(wn.x.isNaN ? SIMD3<Float>(0, 1, 0) : wn)
            } else {
                normals.append(SIMD3<Float>(0, 1, 0))
            }
        }

        for case let submesh as MDLSubmesh in (mesh.submeshes ?? []) {
            let idxMap = submesh.indexBuffer.map()
            let idxPtr = idxMap.bytes
            let idxCount = submesh.indexCount

            func readIndex(_ position: Int) -> UInt32 {
                switch submesh.indexType {
                case .uInt8:
                    return UInt32(idxPtr.load(fromByteOffset: position, as: UInt8.self))
                case .uInt16:
                    return UInt32(idxPtr.load(fromByteOffset: position * 2, as: UInt16.self))
                case .uInt32:
                    return idxPtr.loadUnaligned(fromByteOffset: position * 4, as: UInt32.self)
                case .invalid:
                    return 0
                @unknown default:
                    return UInt32(idxPtr.loadUnaligned(fromByteOffset: position * 2, as: UInt16.self))
                }
            }

            switch submesh.geometryType {
            case .triangles:
                var i = 0
                while i + 2 < idxCount {
                    let a = readIndex(i)
                    let b = readIndex(i + 1)
                    let c = readIndex(i + 2)
                    if Int(a) < count, Int(b) < count, Int(c) < count {
                        faces.append(SIMD3<UInt32>(baseVertexIndex + a, baseVertexIndex + b, baseVertexIndex + c))
                    }
                    i += 3
                }
            case .quads:
                var i = 0
                while i + 3 < idxCount {
                    let a = readIndex(i)
                    let b = readIndex(i + 1)
                    let c = readIndex(i + 2)
                    let d = readIndex(i + 3)
                    if Int(a) < count, Int(b) < count, Int(c) < count, Int(d) < count {
                        faces.append(SIMD3<UInt32>(baseVertexIndex + a, baseVertexIndex + b, baseVertexIndex + c))
                        faces.append(SIMD3<UInt32>(baseVertexIndex + a, baseVertexIndex + c, baseVertexIndex + d))
                    }
                    i += 4
                }
            case .triangleStrips:
                var i = 0
                while i + 2 < idxCount {
                    let a = readIndex(i)
                    let b = readIndex(i + 1)
                    let c = readIndex(i + 2)
                    if Int(a) < count, Int(b) < count, Int(c) < count {
                        if i % 2 == 0 {
                            faces.append(SIMD3<UInt32>(baseVertexIndex + a, baseVertexIndex + b, baseVertexIndex + c))
                        } else {
                            faces.append(SIMD3<UInt32>(baseVertexIndex + b, baseVertexIndex + a, baseVertexIndex + c))
                        }
                    }
                    i += 1
                }
            default:
                break
            }
        }
    }

    static func computeSmoothNormals(vertices: [SIMD3<Float>], faces: [SIMD3<UInt32>]) -> [SIMD3<Float>] {
        var accum = [SIMD3<Float>](repeating: .zero, count: vertices.count)
        for face in faces {
            let i0 = Int(face.x), i1 = Int(face.y), i2 = Int(face.z)
            guard i0 < vertices.count, i1 < vertices.count, i2 < vertices.count else { continue }
            let e1 = vertices[i1] - vertices[i0]
            let e2 = vertices[i2] - vertices[i0]
            let fn = simd_cross(e1, e2)
            accum[i0] += fn
            accum[i1] += fn
            accum[i2] += fn
        }
        return accum.map { n in
            let len = simd_length(n)
            return len > 1e-6 ? (n / len) : SIMD3<Float>(0, 1, 0)
        }
    }
}

#if canImport(ARKit) && os(iOS)
// MARK: - Frame Color Sampler

private final class FrameColorSampler {
    private let camera: ARCamera
    private let pixelBuffer: CVPixelBuffer
    private let width: Int
    private let height: Int
    private let cameraToWorldInverse: matrix_float4x4

    private let yPtr: UnsafePointer<UInt8>
    private let yBytesPerRow: Int
    private let uvPtr: UnsafePointer<UInt8>
    private let uvBytesPerRow: Int

    init?(frame: ARFrame) {
        let pb = frame.capturedImage
        guard CVPixelBufferGetPlaneCount(pb) >= 2 else { return nil }
        CVPixelBufferLockBaseAddress(pb, .readOnly)

        guard let yBase = CVPixelBufferGetBaseAddressOfPlane(pb, 0),
              let uvBase = CVPixelBufferGetBaseAddressOfPlane(pb, 1) else {
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            return nil
        }

        self.camera = frame.camera
        self.pixelBuffer = pb
        self.width = CVPixelBufferGetWidth(pb)
        self.height = CVPixelBufferGetHeight(pb)
        self.cameraToWorldInverse = simd_inverse(frame.camera.transform)
        self.yPtr = UnsafePointer(yBase.assumingMemoryBound(to: UInt8.self))
        self.yBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        self.uvPtr = UnsafePointer(uvBase.assumingMemoryBound(to: UInt8.self))
        self.uvBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
    }

    func unlock() {
        CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly)
    }

    func sampleColor(atWorldPosition worldPos: SIMD3<Float>) -> SIMD3<Float>? {
        let camPos = cameraToWorldInverse * SIMD4<Float>(worldPos, 1.0)
        guard camPos.z < -0.05 else { return nil }

        let projected = camera.projectPoint(
            worldPos,
            orientation: .landscapeRight,
            viewportSize: CGSize(width: width, height: height)
        )

        let px = Int(projected.x)
        let py = Int(projected.y)
        guard px >= 0, px < width, py >= 0, py < height else { return nil }

        let yVal = Float(yPtr[py * yBytesPerRow + px]) / 255.0
        let uvIndex = (py / 2) * uvBytesPerRow + (px / 2) * 2
        let cb = Float(uvPtr[uvIndex]) / 255.0 - 0.5
        let cr = Float(uvPtr[uvIndex + 1]) / 255.0 - 0.5

        let r = min(max(yVal + 1.402 * cr, 0), 1)
        let g = min(max(yVal - 0.344136 * cb - 0.714136 * cr, 0), 1)
        let b = min(max(yVal + 1.772 * cb, 0), 1)
        return SIMD3<Float>(r, g, b)
    }
}
#endif
