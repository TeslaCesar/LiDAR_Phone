import Foundation

enum ScanMode: String, Codable, CaseIterable, Hashable {
    case lidarMesh
    case objectCapture

    var displayName: String {
        switch self {
        case .lidarMesh:
            return "LiDAR 3D"
        case .objectCapture:
            return "Object Capture"
        }
    }

    var systemImage: String {
        switch self {
        case .lidarMesh:
            return "dot.radiowaves.left.and.right"
        case .objectCapture:
            return "cube.transparent"
        }
    }
}

struct ScanMetadata: Identifiable, Codable, Hashable {
    let id: UUID
    let folderName: String
    var name: String
    let createdAt: Date
    let mode: ScanMode
    var vertexCount: Int
    var faceCount: Int
    var widthMeters: Float
    var heightMeters: Float
    var depthMeters: Float
    var primaryFileName: String

    init(
        id: UUID = UUID(),
        folderName: String,
        name: String,
        createdAt: Date = Date(),
        mode: ScanMode,
        vertexCount: Int,
        faceCount: Int,
        widthMeters: Float,
        heightMeters: Float,
        depthMeters: Float,
        primaryFileName: String = "model.usdz"
    ) {
        self.id = id
        self.folderName = folderName
        self.name = name
        self.createdAt = createdAt
        self.mode = mode
        self.vertexCount = vertexCount
        self.faceCount = faceCount
        self.widthMeters = widthMeters
        self.heightMeters = heightMeters
        self.depthMeters = depthMeters
        self.primaryFileName = primaryFileName
    }

    var formattedDimensionsCM: String {
        let w = widthMeters * 100
        let h = heightMeters * 100
        let d = depthMeters * 100
        return String(format: "%.1f × %.1f × %.1f cm", w, h, d)
    }

    var formattedDimensionsMM: String {
        let w = widthMeters * 1000
        let h = heightMeters * 1000
        let d = depthMeters * 1000
        return String(format: "%.0f × %.0f × %.0f mm", w, h, d)
    }

    var formattedDate: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_MX")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: createdAt)
    }
}
