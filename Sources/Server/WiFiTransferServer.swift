import Foundation
import Network
#if canImport(UIKit)
import UIKit
#endif
import Darwin

@MainActor
final class WiFiTransferServer: ObservableObject {
    @Published var isRunning: Bool = false
    @Published var serverURLString: String? = nil
    @Published var statusMessage: String = "Servidor apagado"
    @Published var activeDownloads: Int = 0

    private var listener: NWListener?
    private let serverQueue = DispatchQueue(label: "com.lidarforge.wifiserver", qos: .userInitiated)
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]

    private var scansRootURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("Scans", isDirectory: true)
    }

    func start() {
        guard !isRunning else { return }

        guard let ip = Self.wifiIPv4Address() else {
            statusMessage = "Conecta el iPhone a una red Wi-Fi primero."
            return
        }

        startListener(port: 8080, ip: ip)
    }

    private func startListener(port: UInt16?, ip: String) {
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true

            let newListener: NWListener
            if let port, let nwPort = NWEndpoint.Port(rawValue: port) {
                newListener = try NWListener(using: params, on: nwPort)
            } else {
                newListener = try NWListener(using: params)
            }

            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        let boundPort = newListener.port?.rawValue ?? 8080
                        self.isRunning = true
                        self.serverURLString = "http://\(ip):\(boundPort)"
                        self.statusMessage = "Activo en red Wi-Fi local"
                        #if canImport(UIKit)
                        UIApplication.shared.isIdleTimerDisabled = true
                        #endif
                    case .failed(let error):
                        if port == 8080 {
                            newListener.cancel()
                            self.startListener(port: nil, ip: ip)
                        } else {
                            self.stop()
                            self.statusMessage = "Error de red: \(error.localizedDescription)"
                        }
                    case .cancelled:
                        self.isRunning = false
                        self.serverURLString = nil
                    default:
                        break
                    }
                }
            }

            let rootURL = scansRootURL
            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleNewConnection(connection, scansRoot: rootURL)
            }

            self.listener = newListener
            newListener.start(queue: serverQueue)
        } catch {
            statusMessage = "No se pudo iniciar el servidor: \(error.localizedDescription)"
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        let conns = Array(activeConnections.values)
        activeConnections.removeAll()
        for conn in conns {
            conn.cancel()
        }
        isRunning = false
        serverURLString = nil
        activeDownloads = 0
        statusMessage = "Servidor apagado"
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = false
        #endif
    }

    private nonisolated func handleNewConnection(_ connection: NWConnection, scansRoot: URL) {
        let id = ObjectIdentifier(connection)
        Task { @MainActor [weak self] in
            self?.activeConnections[id] = connection
        }

        connection.stateUpdateHandler = { [weak self] state in
            if case .cancelled = state {
                Task { @MainActor [weak self] in
                    self?.activeConnections.removeValue(forKey: id)
                }
            } else if case .failed = state {
                Task { @MainActor [weak self] in
                    self?.activeConnections.removeValue(forKey: id)
                }
            }
        }

        connection.start(queue: serverQueue)
        receiveRequest(on: connection, accumulated: Data(), scansRoot: scansRoot)
    }

    private nonisolated func receiveRequest(on connection: NWConnection, accumulated: Data, scansRoot: URL) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            var buffer = accumulated
            if let data {
                buffer.append(data)
            }

            if let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = buffer.subdata(in: 0..<headerEnd.lowerBound)
                let requestText = String(data: headerData, encoding: .utf8) ?? ""
                self.route(requestText: requestText, on: connection, scansRoot: scansRoot)
                return
            }

            if isComplete || error != nil || buffer.count > 65_536 {
                self.sendTextResponse(status: "400 Bad Request", body: "Invalid HTTP request", on: connection)
                return
            }

            self.receiveRequest(on: connection, accumulated: buffer, scansRoot: scansRoot)
        }
    }

    private nonisolated func route(requestText: String, on connection: NWConnection, scansRoot: URL) {
        let firstLine = requestText.components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            sendTextResponse(status: "400 Bad Request", body: "Malformed request", on: connection)
            return
        }

        let method = String(parts[0])
        let rawTarget = String(parts[1])
        let pathOnly = rawTarget.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawTarget

        guard method == "GET" else {
            sendTextResponse(status: "405 Method Not Allowed", body: "Only GET is supported", on: connection)
            return
        }

        if pathOnly == "/" || pathOnly == "/index.html" {
            let html = Self.buildDashboardHTML(scansRoot: scansRoot)
            sendHTMLResponse(html, on: connection)
            return
        }

        if pathOnly == "/logs" {
            let logText = AppLogger.readLog()
            sendTextResponse(status: "200 OK", body: logText, on: connection)
            return
        }

        if pathOnly.hasPrefix("/download/") {
            let remainder = String(pathOnly.dropFirst("/download/".count))
            let segments = remainder.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard segments.count == 2,
                  let folderName = segments[0].removingPercentEncoding,
                  let fileName = segments[1].removingPercentEncoding,
                  Self.isSafePathComponent(folderName),
                  Self.isSafePathComponent(fileName) else {
                sendTextResponse(status: "400 Bad Request", body: "Invalid download path", on: connection)
                return
            }

            let fileURL = scansRoot
                .appendingPathComponent(folderName, isDirectory: true)
                .appendingPathComponent(fileName, isDirectory: false)
                .standardizedFileURL

            let rootPath = scansRoot.standardizedFileURL.path
            guard fileURL.path.hasPrefix(rootPath + "/"),
                  FileManager.default.fileExists(atPath: fileURL.path) else {
                sendTextResponse(status: "404 Not Found", body: "Archivo no encontrado", on: connection)
                return
            }

            streamFile(at: fileURL, fileName: fileName, on: connection)
            return
        }

        sendTextResponse(status: "404 Not Found", body: "Not Found", on: connection)
    }

    private nonisolated func sendHTMLResponse(_ html: String, on connection: NWConnection) {
        let body = Data(html.utf8)
        let header = [
            "HTTP/1.1 200 OK",
            "Content-Type: text/html; charset=utf-8",
            "Content-Length: \(body.count)",
            "Cache-Control: no-store",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")

        var packet = Data(header.utf8)
        packet.append(body)
        connection.send(content: packet, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private nonisolated func sendTextResponse(status: String, body: String, on connection: NWConnection) {
        let bodyData = Data(body.utf8)
        let header = [
            "HTTP/1.1 \(status)",
            "Content-Type: text/plain; charset=utf-8",
            "Content-Length: \(bodyData.count)",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")

        var packet = Data(header.utf8)
        packet.append(bodyData)
        connection.send(content: packet, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private nonisolated func streamFile(at url: URL, fileName: String, on connection: NWConnection) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let fileSize = attrs[.size] as? UInt64,
              let handle = try? FileHandle(forReadingFrom: url) else {
            sendTextResponse(status: "500 Internal Server Error", body: "Cannot open file", on: connection)
            return
        }

        Task { @MainActor [weak self] in
            self?.activeDownloads += 1
        }

        let safeFileName = fileName.replacingOccurrences(of: "\"", with: "_")
        let header = [
            "HTTP/1.1 200 OK",
            "Content-Type: application/octet-stream",
            "Content-Length: \(fileSize)",
            "Content-Disposition: attachment; filename=\"\(safeFileName)\"",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")

        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] error in
            if error != nil {
                try? handle.close()
                self?.finishDownload(on: connection)
                return
            }
            self?.sendNextChunk(handle: handle, on: connection)
        })
    }

    private nonisolated func sendNextChunk(handle: FileHandle, on connection: NWConnection) {
        let chunkSize = 65_536
        let data = handle.readData(ofLength: chunkSize)
        if data.isEmpty {
            try? handle.close()
            finishDownload(on: connection)
            return
        }

        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if error != nil {
                try? handle.close()
                self?.finishDownload(on: connection)
                return
            }
            self?.sendNextChunk(handle: handle, on: connection)
        })
    }

    private nonisolated func finishDownload(on connection: NWConnection) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.activeDownloads = max(0, self.activeDownloads - 1)
        }
        connection.cancel()
    }

    // MARK: - Helpers

    nonisolated static func isSafePathComponent(_ component: String) -> Bool {
        !component.isEmpty
            && component != "."
            && component != ".."
            && !component.contains("/")
            && !component.contains("\\")
    }

    nonisolated static func buildDashboardHTML(scansRoot: URL) -> String {
        let fm = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var items: [(meta: ScanMetadata, files: [URL])] = []
        if let subdirs = try? fm.contentsOfDirectory(at: scansRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for dir in subdirs {
                let metaURL = dir.appendingPathComponent("metadata.json")
                guard let data = try? Data(contentsOf: metaURL),
                      let meta = try? decoder.decode(ScanMetadata.self, from: data),
                      let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                    continue
                }
                let modelFiles = files
                    .filter { ["usdz", "obj", "stl", "ply"].contains($0.pathExtension.lowercased()) }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                items.append((meta, modelFiles))
            }
        }
        items.sort { $0.meta.createdAt > $1.meta.createdAt }

        var cardsHTML = ""
        if items.isEmpty {
            cardsHTML = """
            <div class="empty">
              <h2>Aún no hay escaneos guardados</h2>
              <p>Escanea un objeto o espacio en tu iPhone y recarga esta página.</p>
            </div>
            """
        } else {
            for item in items {
                let m = item.meta
                let escapedName = escapeHTML(m.name)
                let escapedDimsCM = escapeHTML(m.formattedDimensionsCM)
                let escapedDimsMM = escapeHTML(m.formattedDimensionsMM)
                let modeLabel = escapeHTML(m.mode.displayName)
                let encFolder = m.folderName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? m.folderName

                var linksHTML = ""
                for file in item.files {
                    let fName = file.lastPathComponent
                    let encFile = fName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fName
                    let sizeStr = ScanStore.fileSizeFormatted(for: file)
                    let ext = fName.uppercased().split(separator: ".").last.map(String.init) ?? "3D"
                    let label = fName.contains("watertight") ? "STL Sólido" : ext
                    linksHTML += """
                    <a class="btn" href="/download/\(encFolder)/\(encFile)">⬇ \(escapeHTML(label)) <span>(\(escapeHTML(sizeStr)))</span></a>
                    """
                }

                cardsHTML += """
                <div class="card">
                  <div class="card-head">
                    <h3>\(escapedName)</h3>
                    <span class="badge">\(modeLabel)</span>
                  </div>
                  <p class="meta">📏 \(escapedDimsCM) &nbsp;|&nbsp; \(escapedDimsMM)</p>
                  <p class="meta">🔺 \(m.vertexCount) vértices · \(m.faceCount) triángulos</p>
                  <div class="actions">\(linksHTML)</div>
                </div>
                """
            }
        }

        return """
        <!DOCTYPE html>
        <html lang="es">
        <head>
          <meta charset="utf-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1" />
          <title>LidarForge · Descarga Wi-Fi</title>
          <style>
            body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; background: #0a0f1c; color: #e6edf3; margin: 0; padding: 28px 18px; }
            .wrap { max-width: 880px; margin: 0 auto; }
            header { display: flex; justify-content: space-between; align-items: center; margin-bottom: 24px; border-bottom: 1px solid #1f2b42; padding-bottom: 16px; }
            h1 { margin: 0; font-size: 1.5rem; color: #00d4ff; }
            .sub { color: #8b9bb4; font-size: 0.9rem; margin-top: 4px; }
            .refresh { background: #162238; color: #00d4ff; border: 1px solid #00d4ff55; padding: 8px 14px; border-radius: 10px; text-decoration: none; font-weight: 600; font-size: 0.9rem; }
            .card { background: #11192b; border: 1px solid #1f2d47; border-radius: 14px; padding: 18px; margin-bottom: 16px; }
            .card-head { display: flex; justify-content: space-between; align-items: center; gap: 12px; }
            .card-head h3 { margin: 0; font-size: 1.15rem; }
            .badge { background: #00d4ff22; color: #00d4ff; border: 1px solid #00d4ff55; padding: 4px 10px; border-radius: 999px; font-size: 0.78rem; font-weight: 600; }
            .meta { color: #9fb0c7; font-size: 0.9rem; margin: 8px 0; }
            .actions { display: flex; flex-wrap: wrap; gap: 10px; margin-top: 14px; }
            .btn { background: #00d4ff; color: #07111e; text-decoration: none; padding: 9px 14px; border-radius: 10px; font-weight: 700; font-size: 0.88rem; }
            .btn span { font-weight: 500; opacity: 0.8; }
            .btn:hover { filter: brightness(1.1); }
            .empty { text-align: center; padding: 48px 20px; background: #11192b; border-radius: 14px; border: 1px dashed #2b3c5e; color: #8b9bb4; }
          </style>
        </head>
        <body>
          <div class="wrap">
            <header>
              <div>
                <h1>LidarForge · Transferencia Wi-Fi</h1>
                <div class="sub">Descarga tus modelos 3D directo a tu PC sin cables</div>
              </div>
              <div style="display:flex;gap:8px;">
                <a class="refresh" href="/logs">📋 Logs</a>
                <a class="refresh" href="/">↻ Actualizar</a>
              </div>
            </header>
            \(cardsHTML)
          </div>
        </body>
        </html>
        """
    }

    nonisolated static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func wifiIPv4Address() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let interface = current.pointee
            guard let ifaAddr = interface.ifa_addr else {
                ptr = interface.ifa_next
                continue
            }
            let addrFamily = ifaAddr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    let result = getnameinfo(
                        ifaAddr,
                        socklen_t(ifaAddr.pointee.sa_len),
                        &hostname,
                        socklen_t(hostname.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    )
                    if result == 0 {
                        address = String(cString: hostname)
                        break
                    }
                }
            }
            ptr = interface.ifa_next
        }
        return address
    }
}
