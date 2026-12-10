import XCTest
import simd
@testable import LidarForge

final class MeshDataTests: XCTestCase {

    func testPackedVertexStrideIs24Bytes() {
        XCTAssertEqual(MemoryLayout<PackedVertex>.stride, 24)
        XCTAssertEqual(MemoryLayout<PackedVertex>.offset(of: \PackedVertex.px), 0)
        XCTAssertEqual(MemoryLayout<PackedVertex>.offset(of: \PackedVertex.nx), 12)
    }

    func testBoundingBoxAndCentering() {
        let vertices: [SIMD3<Float>] = [
            SIMD3<Float>(2, 1, 4),
            SIMD3<Float>(4, 1, 4),
            SIMD3<Float>(4, 3, 4),
            SIMD3<Float>(2, 3, 5)
        ]
        let faces: [SIMD3<UInt32>] = [
            SIMD3<UInt32>(0, 1, 2),
            SIMD3<UInt32>(0, 2, 3)
        ]
        let normals = MeshData.computeSmoothNormals(vertices: vertices, faces: faces)
        let mesh = MeshData(vertices: vertices, normals: normals, colors: nil, faces: faces)

        let box = mesh.boundingBox
        XCTAssertEqual(box.size.x, 2.0, accuracy: 1e-5)
        XCTAssertEqual(box.size.y, 2.0, accuracy: 1e-5)
        XCTAssertEqual(box.size.z, 1.0, accuracy: 1e-5)

        let centered = mesh.centered()
        let cBox = centered.boundingBox
        XCTAssertEqual((cBox.min.x + cBox.max.x) * 0.5, 0.0, accuracy: 1e-5)
        XCTAssertEqual((cBox.min.z + cBox.max.z) * 0.5, 0.0, accuracy: 1e-5)
        XCTAssertEqual(cBox.min.y, 0.0, accuracy: 1e-5)
    }

    func testComputeSmoothNormalsUnitLengthAndDegenerateSafety() {
        let vertices: [SIMD3<Float>] = [
            SIMD3<Float>(0, 0, 0),
            SIMD3<Float>(1, 0, 0),
            SIMD3<Float>(0, 1, 0),
            // Degenerate vertex at origin
            SIMD3<Float>(0, 0, 0)
        ]
        let faces: [SIMD3<UInt32>] = [
            SIMD3<UInt32>(0, 1, 2),
            SIMD3<UInt32>(3, 3, 3)
        ]

        let normals = MeshData.computeSmoothNormals(vertices: vertices, faces: faces)
        XCTAssertEqual(normals.count, vertices.count)
        for n in normals {
            XCTAssertFalse(n.x.isNaN || n.y.isNaN || n.z.isNaN)
            XCTAssertEqual(simd_length(n), 1.0, accuracy: 1e-4)
        }
    }
}
