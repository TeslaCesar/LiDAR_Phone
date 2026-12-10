import XCTest
@testable import LidarForge

final class WiFiServerSecurityTests: XCTestCase {

    func testPathTraversalRejection() {
        XCTAssertFalse(WiFiTransferServer.isSafePathComponent(""))
        XCTAssertFalse(WiFiTransferServer.isSafePathComponent("."))
        XCTAssertFalse(WiFiTransferServer.isSafePathComponent(".."))
        XCTAssertFalse(WiFiTransferServer.isSafePathComponent("../secret"))
        XCTAssertFalse(WiFiTransferServer.isSafePathComponent("a/b"))
        XCTAssertFalse(WiFiTransferServer.isSafePathComponent("a\\b"))

        XCTAssertTrue(WiFiTransferServer.isSafePathComponent("20261210_Silla"))
        XCTAssertTrue(WiFiTransferServer.isSafePathComponent("model_watertight.stl"))
    }

    func testHTMLEscapingPreventsXSS() {
        let payload = "<script>alert(\"xss\")</script> & >"
        let escaped = WiFiTransferServer.escapeHTML(payload)
        XCTAssertFalse(escaped.contains("<script>"))
        XCTAssertTrue(escaped.contains("&lt;script&gt;"))
        XCTAssertTrue(escaped.contains("&quot;xss&quot;"))
        XCTAssertTrue(escaped.contains("&amp; &gt;"))
    }

    func testDashboardHTMLRendersEmptyAndPopulatedScans() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LidarForgeWebTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let emptyHTML = WiFiTransferServer.buildDashboardHTML(scansRoot: root)
        XCTAssertTrue(emptyHTML.contains("Aún no hay escaneos guardados"))

        let scanDir = root.appendingPathComponent("20261210_Mesa", isDirectory: true)
        try FileManager.default.createDirectory(at: scanDir, withIntermediateDirectories: true)

        let meta = ScanMetadata(
            folderName: "20261210_Mesa",
            name: "Mesa <Test>",
            mode: .objectCapture,
            vertexCount: 500,
            faceCount: 900,
            widthMeters: 1.0,
            heightMeters: 0.75,
            depthMeters: 0.60
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let metaData = try encoder.encode(meta)
        try metaData.write(to: scanDir.appendingPathComponent("metadata.json"))
        try Data("stub".utf8).write(to: scanDir.appendingPathComponent("model.usdz"))

        let populatedHTML = WiFiTransferServer.buildDashboardHTML(scansRoot: root)
        XCTAssertTrue(populatedHTML.contains("Mesa &lt;Test&gt;"))
        XCTAssertTrue(populatedHTML.contains("/download/20261210_Mesa/model.usdz"))
    }
}
