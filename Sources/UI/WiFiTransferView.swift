import SwiftUI
import CoreImage.CIFilterBuiltins
import UIKit

struct WiFiTransferView: View {
    @EnvironmentObject private var server: WiFiTransferServer
    @EnvironmentObject private var store: ScanStore
    @State private var copied = false
    @State private var showLogsSheet = false
    @State private var logText = ""

    private let ciContext = CIContext()
    private let qrFilter = CIFilter.qrCodeGenerator()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    headerCard

                    if server.isRunning, let urlString = server.serverURLString {
                        connectionCard(urlString: urlString)
                    }

                    instructionsCard
                    diagnosticsCard
                }
                .padding(18)
            }
            .navigationTitle("Enviar a PC por Wi-Fi")
            .sheet(isPresented: $showLogsSheet) {
                logsSheet
            }
        }
    }

    private var headerCard: some View {
        VStack(spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(server.isRunning ? "Servidor activo" : "Servidor detenido")
                        .font(.headline)
                    Text(server.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Circle()
                    .fill(server.isRunning ? Color.green : Color.gray)
                    .frame(width: 12, height: 12)
            }

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if server.isRunning {
                    server.stop()
                } else {
                    server.start()
                }
            } label: {
                Label(
                    server.isRunning ? "Apagar servidor Wi-Fi" : "Encender servidor Wi-Fi",
                    systemImage: server.isRunning ? "wifi.slash" : "wifi"
                )
                .font(.headline)
                .foregroundStyle(server.isRunning ? .white : .black)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(
                    server.isRunning ? Color.red.opacity(0.85) : Color.accentColor,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }

            if server.activeDownloads > 0 {
                Label("Transfiriendo \(server.activeDownloads) archivo(s)...", systemImage: "arrow.down.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func connectionCard(urlString: String) -> some View {
        VStack(spacing: 14) {
            Text("Abre esta dirección en tu PC Windows:")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Text(urlString)
                .font(.title3.monospaced().bold())
                .foregroundStyle(Color.accentColor)
                .textSelection(.enabled)

            Button {
                UIPasteboard.general.string = urlString
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    copied = false
                }
            } label: {
                Label(copied ? "¡Copiado!" : "Copiar dirección", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)

            if let qrImage = generateQRCode(from: urlString) {
                Image(uiImage: qrImage)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 170, height: 170)
                    .padding(10)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            Text("\(store.scans.count) escaneo(s) disponibles para descarga")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var instructionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Cómo descargar en Windows")
                .font(.headline)

            stepRow(num: "1", text: "Asegúrate de que tu iPhone y tu PC estén en la misma red Wi-Fi.")
            stepRow(num: "2", text: "Enciende el servidor arriba (la pantalla del iPhone no se apagará mientras esté activo).")
            stepRow(num: "3", text: "Escribe la dirección http://... en Edge o Chrome de tu PC y descarga en USDZ, OBJ, STL o PLY.")
            stepRow(num: "Tip", text: "Si generaste formatos extra en la pestaña Galería (como STL Sólido), aparecerán automáticamente en la web.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func stepRow(num: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(num)
                .font(.caption.bold())
                .foregroundStyle(.black)
                .frame(width: 28, height: 22)
                .background(Color.accentColor, in: Capsule())
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var diagnosticsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Diagnóstico y Logs")
                .font(.headline)

            Text("Guarda eventos y errores recientes en Archivos → LidarForge → Logs (también visible en http://.../logs cuando el servidor está activo).")
                .font(.footnote)
                .foregroundStyle(.secondary)

            Button {
                logText = AppLogger.readLog()
                showLogsSheet = true
            } label: {
                Label("Ver Logs de Diagnóstico", systemImage: "doc.text.magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var logsSheet: some View {
        NavigationStack {
            ScrollView {
                Text(logText)
                    .font(.caption.monospaced())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .textSelection(.enabled)
            }
            .navigationTitle("Logs de LidarForge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { showLogsSheet = false }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if FileManager.default.fileExists(atPath: AppLogger.logFileURL.path) {
                        ShareLink(item: AppLogger.logFileURL) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                    Button(role: .destructive) {
                        AppLogger.clear()
                        logText = AppLogger.readLog()
                    } label: {
                        Image(systemName: "trash")
                    }
                }
            }
        }
    }

    private func generateQRCode(from string: String) -> UIImage? {
        qrFilter.message = Data(string.utf8)
        guard let outputImage = qrFilter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = ciContext.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
