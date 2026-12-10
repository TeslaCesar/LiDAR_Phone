import Foundation
import SwiftUI

@MainActor
final class ScanStore: ObservableObject {
    @Published var scans: [ScanMetadata] = []

    private let fileManager = FileManager.default
    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return enc
    }()

    private let decoder: JSONDecoder = {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }()

    var scansRootURL: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        let root = docs.appendingPathComponent("Scans", isDirectory: true)
        if !fileManager.fileExists(atPath: root.path) {
            try? fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        }
        return root
    }

    init() {
        reload()
    }

    func reload() {
        let root = scansRootURL
        guard let subdirs = try? fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            scans = []
            return
        }

        var loaded: [ScanMetadata] = []
        for dir in subdirs {
            let metaURL = dir.appendingPathComponent("metadata.json")
            guard fileManager.fileExists(atPath: metaURL.path),
                  let data = try? Data(contentsOf: metaURL),
                  let meta = try? decoder.decode(ScanMetadata.self, from: data) else {
                continue
            }
            loaded.append(meta)
        }

        scans = loaded.sorted { $0.createdAt > $1.createdAt }
    }

    func folderURL(for scan: ScanMetadata) -> URL {
        scansRootURL.appendingPathComponent(scan.folderName, isDirectory: true)
    }

    func primaryFileURL(for scan: ScanMetadata) -> URL {
        folderURL(for: scan).appendingPathComponent(scan.primaryFileName)
    }

    func availableFiles(for scan: ScanMetadata) -> [URL] {
        let dir = folderURL(for: scan)
        guard let files = try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        let priority = ["usdz", "obj", "stl", "ply"]
        return files
            .filter { priority.contains($0.pathExtension.lowercased()) }
            .sorted { lhs, rhs in
                let lIdx = priority.firstIndex(of: lhs.pathExtension.lowercased()) ?? 99
                let rIdx = priority.firstIndex(of: rhs.pathExtension.lowercased()) ?? 99
                if lIdx != rIdx { return lIdx < rIdx }
                return lhs.lastPathComponent < rhs.lastPathComponent
            }
    }

    func createScanFolder(name: String) throws -> (folderName: String, url: URL) {
        let sanitized = Self.sanitizeFolderComponent(name)
        let stamp = Self.timestampString()
        let folderName = "\(stamp)_\(sanitized)"
        let url = scansRootURL.appendingPathComponent(folderName, isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return (folderName, url)
    }

    func saveMetadata(_ metadata: ScanMetadata) throws {
        let metaURL = folderURL(for: metadata).appendingPathComponent("metadata.json")
        let data = try encoder.encode(metadata)
        try data.write(to: metaURL, options: .atomic)
        reload()
    }

    func renameScan(_ scan: ScanMetadata, newName: String) throws {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = scan
        updated.name = trimmed
        try saveMetadata(updated)
    }

    func deleteScan(_ scan: ScanMetadata) throws {
        let dir = folderURL(for: scan)
        if fileManager.fileExists(atPath: dir.path) {
            try fileManager.removeItem(at: dir)
        }
        reload()
    }

    nonisolated static func fileSizeFormatted(for url: URL) -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let bytes = attrs[.size] as? Int64 else {
            return "—"
        }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static func sanitizeFolderComponent(_ text: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let mapped = text.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let collapsed = String(mapped).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        let prefix = String(collapsed.prefix(32))
        return prefix.isEmpty ? "Escaneo" : prefix
    }

    private static func timestampString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return formatter.string(from: Date())
    }
}
