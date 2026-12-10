import SwiftUI

struct ScanDetailView: View {
    @EnvironmentObject private var store: ScanStore
    @Environment(\.dismiss) private var dismiss

    let initialScan: ScanMetadata

    @State private var showWireframe = false
    @State private var showQuickLook = false
    @State private var availableFiles: [URL] = []
    @State private var convertingFormat: ExportFormat?
    @State private var errorMessage: String?

    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false

    private var scan: ScanMetadata {
        store.scans.first(where: { $0.id == initialScan.id }) ?? initialScan
    }

    private var primaryURL: URL {
        store.primaryFileURL(for: scan)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                viewerSection
                metadataCard
                exportSection
                filesSection
            }
            .padding(16)
        }
        .navigationTitle(scan.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        renameText = scan.name
                        showRenameAlert = true
                    } label: {
                        Label("Renombrar", systemImage: "pencil")
                    }

                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        Label("Eliminar escaneo", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .onAppear {
            refreshFiles()
        }
        .sheet(isPresented: $showQuickLook) {
            QuickLookPreview(url: primaryURL)
                .ignoresSafeArea()
        }
        .alert("Renombrar modelo", isPresented: $showRenameAlert) {
            TextField("Nombre", text: $renameText)
            Button("Guardar") {
                try? store.renameScan(scan, newName: renameText)
            }
            Button("Cancelar", role: .cancel) {}
        }
        .alert("¿Eliminar este escaneo?", isPresented: $showDeleteConfirm) {
            Button("Eliminar", role: .destructive) {
                try? store.deleteScan(scan)
                dismiss()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se borrarán el modelo y todos sus archivos exportados de la carpeta.")
        }
        .alert("Error de exportación", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var viewerSection: some View {
        VStack(spacing: 10) {
            ZStack(alignment: .topTrailing) {
                Model3DViewer(url: primaryURL, showWireframe: showWireframe)
                    .frame(height: 310)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Color.white.opacity(0.08), lineWidth: 1)
                    )

                HStack(spacing: 8) {
                    Button {
                        showWireframe.toggle()
                    } label: {
                        Label(
                            showWireframe ? "Sólido" : "Wireframe",
                            systemImage: showWireframe ? "cube.fill" : "square.grid.3x3"
                        )
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                    }

                    if primaryURL.pathExtension.lowercased() == "usdz" {
                        Button {
                            showQuickLook = true
                        } label: {
                            Label("AR / QuickLook", systemImage: "arkit")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                    }
                }
                .padding(10)
            }

            Text("Arrastra para rotar · Pellizca para zoom")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var metadataCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(scan.mode.displayName, systemImage: scan.mode.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.15), in: Capsule())

                Spacer()

                Text(scan.formattedDate)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            infoRow(label: "Dimensiones (cm)", value: scan.formattedDimensionsCM)
            infoRow(label: "Dimensiones (mm)", value: scan.formattedDimensionsMM)
            infoRow(label: "Geometría", value: "\(scan.vertexCount) vértices · \(scan.faceCount) triángulos")
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
        }
    }

    private var exportSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Generar y Exportar Formatos")
                .font(.headline)

            ForEach(ExportFormat.allCases) { format in
                let existingURL = store.folderURL(for: scan).appendingPathComponent(format.fileName)
                let exists = FileManager.default.fileExists(atPath: existingURL.path)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(format.title)
                            .font(.subheadline.weight(.semibold))
                        Text(format.subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if convertingFormat == format {
                        ProgressView()
                    } else if exists {
                        ShareLink(item: existingURL) {
                            Label("Compartir", systemImage: "square.and.arrow.up")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.accentColor.opacity(0.2), in: Capsule())
                        }
                    } else {
                        Button {
                            generateFormat(format)
                        } label: {
                            Text("Generar")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.accentColor, in: Capsule())
                        }
                        .disabled(convertingFormat != nil)
                    }
                }
                .padding(12)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private var filesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Archivos en carpeta (disponibles en Archivos y Wi-Fi)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(availableFiles, id: \.self) { file in
                HStack {
                    Image(systemName: "doc.fill")
                        .foregroundStyle(Color.accentColor)
                    Text(file.lastPathComponent)
                        .font(.footnote.monospaced())
                    Spacer()
                    Text(ScanStore.fileSizeFormatted(for: file))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ShareLink(item: file) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
                .padding(10)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private func generateFormat(_ format: ExportFormat) {
        convertingFormat = format
        let src = primaryURL
        let folder = store.folderURL(for: scan)

        Task.detached(priority: .userInitiated) {
            do {
                _ = try MeshExporter.convert(primaryURL: src, outputFolder: folder, format: format)
                await MainActor.run {
                    convertingFormat = nil
                    refreshFiles()
                }
            } catch {
                await MainActor.run {
                    convertingFormat = nil
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func refreshFiles() {
        availableFiles = store.availableFiles(for: scan)
    }
}
