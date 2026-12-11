import XCTest
import SceneKit
import simd

final class MeshExporterTests: XCTestCase {

    private func makeUnitCube(includeColors: Bool = true) -> MeshData {
        let v: [SIMD3<Float>] = [
            SIMD3<Float>(0, 0, 0), SIMD3<Float>(1, 0, 0), SIMD3<Float>(1, 1, 0), SIMD3<Float>(0, 1, 0),
            SIMD3<Float>(0, 0, 1), SIMD3<Float>(1, 0, 1), SIMD3<Float>(1, 1, 1), SIMD3<Float>(0, 1, 1)
        ]
        let f: [SIMD3<UInt32>] = [
            SIMD3<UInt32>(0, 2, 1), SIMD3<UInt32>(0, 3, 2), // back
            SIMD3<UInt32>(4, 5, 6), SIMD3<UInt32>(4, 6, 7), // front
            SIMD3<UInt32>(0, 1, 5), SIMD3<UInt32>(0, 5, 4), // bottom
            SIMD3<UInt32>(3, 7, 6), SIMD3<UInt32>(3, 6, 2), // top
            SIMD3<UInt32>(0, 4, 7), SIMD3<UInt32>(0, 7, 3), // left
            SIMD3<UInt32>(1, 2, 6), SIMD3<UInt32>(1, 6, 5)  // right
        ]
        let n = MeshData.computeSmoothNormals(vertices: v, faces: f)
        let c = includeColors ? Array(repeating: SIMD3<Float>(0.2, 0.8, 1.0), count: v.count) : nil
        return MeshData(vertices: v, normals: n, colors: c, faces: f)
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LidarForgeTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testBinarySTLByteExactFormat() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cube = makeUnitCube()
        let stlURL = dir.appendingPathComponent("cube.stl")
        try MeshExporter.exportBinarySTL(meshData: cube, to: stlURL)

        let data = try Data(contentsOf: stlURL)
        let expectedSize = 84 + cube.faces.count * 50
        XCTAssertEqual(data.count, expectedSize)

        let countLE = data.subdata(in: 80..<84).withUnsafeBytes {
            $0.load(as: UInt32.self).littleEndian
        }
        XCTAssertEqual(Int(countLE), cube.faces.count)
    }

    func testOBJExportWithColorsAndNormals() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cube = makeUnitCube(includeColors: true)
        let objURL = dir.appendingPathComponent("cube.obj")
        try MeshExporter.exportOBJ(meshData: cube, to: objURL)

        let content = try String(contentsOf: objURL, encoding: .utf8)
        let lines = content.components(separatedBy: "\n")
        XCTAssertEqual(lines.filter { $0.hasPrefix("v ") }.count, cube.vertices.count)
        XCTAssertEqual(lines.filter { $0.hasPrefix("vn ") }.count, cube.normals.count)
        XCTAssertEqual(lines.filter { $0.hasPrefix("f ") }.count, cube.faces.count)
    }

    func testPLYExportWithRGBAndFaces() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cube = makeUnitCube(includeColors: true)
        let plyURL = dir.appendingPathComponent("cube.ply")
        try MeshExporter.exportPLY(meshData: cube, to: plyURL)

        let content = try String(contentsOf: plyURL, encoding: .utf8)
        XCTAssertTrue(content.hasPrefix("ply\nformat ascii 1.0\n"))
        XCTAssertTrue(content.contains("element vertex \(cube.vertices.count)"))
        XCTAssertTrue(content.contains("element face \(cube.faces.count)"))
        XCTAssertTrue(content.contains("property uchar red"))
        XCTAssertTrue(content.contains("end_header"))
    }

    func testUSDZExportAndRoundTripReload() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cube = makeUnitCube()
        let usdzURL = dir.appendingPathComponent("cube.usdz")
        try MeshExporter.exportUSDZ(meshData: cube, to: usdzURL)

        XCTAssertTrue(FileManager.default.fileExists(atPath: usdzURL.path))
        let reloaded = try MeshData.from(url: usdzURL)
        XCTAssertFalse(reloaded.isEmpty)
        XCTAssertGreaterThanOrEqual(reloaded.faces.count, cube.faces.count)
        let s = reloaded.boundingBox.size
        let maxDim = max(s.x, max(s.y, s.z))
        XCTAssertGreaterThan(maxDim, 0)
        XCTAssertEqual(s.x / maxDim, 1.0, accuracy: 0.02)
        XCTAssertEqual(s.y / maxDim, 1.0, accuracy: 0.02)
        XCTAssertEqual(s.z / maxDim, 1.0, accuracy: 0.02)
    }

    func testWatertightVoxelRepairOnOpenBox() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        var openCube = makeUnitCube()
        // Remove top faces so the mesh is open
        openCube.faces.removeSubrange(6..<8)

        let repaired = try MeshExporter.makeWatertight(meshData: openCube, divisions: 24)
        XCTAssertFalse(repaired.isEmpty)
        XCTAssertGreaterThan(repaired.faces.count, 10)

        let stlURL = dir.appendingPathComponent("repaired.stl")
        try MeshExporter.exportBinarySTL(meshData: repaired, to: stlURL)
        let data = try Data(contentsOf: stlURL)
        XCTAssertEqual(data.count, 84 + repaired.faces.count * 50)
    }

    func testSCNGeometryIncludesVertexColorSource() throws {
        let cube = makeUnitCube(includeColors: true)
        let geometry = try MeshExporter.makeSCNGeometry(from: cube)
        XCTAssertFalse(geometry.sources(for: .vertex).isEmpty)
        XCTAssertFalse(geometry.sources(for: .normal).isEmpty)
        XCTAssertFalse(geometry.sources(for: .color).isEmpty)
        XCTAssertEqual(geometry.materials.first?.isDoubleSided, true)
    }

    func testEmptyMeshThrowsError() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let empty = MeshData(vertices: [], normals: [], colors: nil, faces: [])
        XCTAssertThrowsError(try MeshExporter.exportBinarySTL(meshData: empty, to: dir.appendingPathComponent("empty.stl")))
        XCTAssertThrowsError(try MeshExporter.exportOBJ(meshData: empty, to: dir.appendingPathComponent("empty.obj")))
        XCTAssertThrowsError(try MeshExporter.exportPLY(meshData: empty, to: dir.appendingPathComponent("empty.ply")))
    }
}
