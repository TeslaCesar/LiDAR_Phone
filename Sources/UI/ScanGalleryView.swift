import SwiftUI

struct ScanGalleryView: View {
    @EnvironmentObject private var store: ScanStore
    @State private var searchText = ""

    private var filteredScans: [ScanMetadata] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.scans }
        return store.scans.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.mode.displayName.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.scans.isEmpty {
                    emptyState
                } else {
                    List {
                        Section {
                            ForEach(filteredScans) { scan in
                                NavigationLink {
                                    ScanDetailView(initialScan: scan)
                                } label: {
                                    scanRow(scan)
                                }
                            }
                            .onDelete(perform: deleteItems)
                        } header: {
                            Text("\(filteredScans.count) modelo(s)")
                        } footer: {
                            Text("Respaldo automático: tus modelos también aparecen en la app Archivos → En mi iPhone → LidarForge → Scans.")
                                .padding(.top, 6)
                        }
                    }
                    .listStyle(.insetGrouped)
                    .refreshable {
                        store.reload()
                    }
                    .searchable(text: $searchText, prompt: "Buscar modelo 3D")
                }
            }
            .navigationTitle("Galería 3D")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        store.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
    }

    private func scanRow(_ scan: ScanMetadata) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 50, height: 50)
                Image(systemName: scan.mode.systemImage)
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(scan.name)
                    .font(.headline)
                    .lineLimit(1)

                Text(scan.formattedDimensionsCM)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Text(scan.mode.displayName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("·")
                        .foregroundStyle(.secondary)
                    Text("\(scan.faceCount) triángulos")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "cube.box")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text("Aún no tienes modelos guardados")
                .font(.title3.bold())
            Text("Usa la pestaña LiDAR para escanear espacios o muebles, o Objeto 3D para capturar objetos con textura.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
    }

    private func deleteItems(at offsets: IndexSet) {
        let targets = offsets.map { filteredScans[$0] }
        for scan in targets {
            try? store.deleteScan(scan)
        }
    }
}
