import XCTest

final class ScanStoreTests: XCTestCase {

    @MainActor
    func testCreateSaveReloadRenameDeleteLifecycle() throws {
        let store = ScanStore()
        let folder = try store.createScanFolder(name: "Silla Test / #1")
        defer { try? FileManager.default.removeItem(at: folder.url) }

        XCTAssertFalse(folder.folderName.contains("/"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.url.path))

        let meta = ScanMetadata(
            folderName: folder.folderName,
            name: "Silla Test",
            mode: .lidarMesh,
            vertexCount: 1200,
            faceCount: 2000,
            widthMeters: 0.45,
            heightMeters: 0.85,
            depthMeters: 0.40
        )

        XCTAssertEqual(meta.formattedDimensionsCM, "45.0 × 85.0 × 40.0 cm")
        XCTAssertEqual(meta.formattedDimensionsMM, "450 × 850 × 400 mm")

        try store.saveMetadata(meta)
        XCTAssertTrue(store.scans.contains(where: { $0.id == meta.id }))

        try store.renameScan(meta, newName: "Silla Oficina")
        let renamed = store.scans.first(where: { $0.id == meta.id })
        XCTAssertEqual(renamed?.name, "Silla Oficina")

        if let renamed {
            try store.deleteScan(renamed)
        }
        XCTAssertFalse(store.scans.contains(where: { $0.id == meta.id }))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.url.path))
    }

    func testAppLoggerWriteReadClear() {
        AppLogger.clear()
        AppLogger.log("TestSuite", "Evento de prueba 123")
        let content = AppLogger.readLog()
        XCTAssertTrue(content.contains("[TestSuite] Evento de prueba 123"))
        AppLogger.clear()
        XCTAssertEqual(AppLogger.readLog(), "Sin logs todavía.")
    }
}
