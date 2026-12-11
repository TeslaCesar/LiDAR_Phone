import SwiftUI
import RealityKit
import ARKit
import UIKit

struct LiDARScannerView: View {
    @EnvironmentObject private var store: ScanStore
    @StateObject private var controller = LiDARSessionController()

    @State private var showSaveSheet = false
    @State private var scanName = ""
    @State private var excludeFloorAndWalls = false
    @State private var limitRangeTo4m = false
    @State private var isSaving = false
    @State private var saveAlertMessage: String?

    var body: some View {
        ZStack {
            if controller.isLiDARSupported {
                ARViewContainer(controller: controller)
                    .ignoresSafeArea()

                VStack(spacing: 12) {
                    topHUD
                    if let guidance = controller.rangeGuidance {
                        Label(guidance, systemImage: "ruler")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.orange, in: Capsule())
                    }
                    if let warning = controller.thermalWarning {
                        Label(warning, systemImage: "thermometer.high")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.yellow, in: Capsule())
                    }
                    Spacer()
                    bottomControls
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            } else {
                unsupportedView
            }
        }
        .sheet(isPresented: $showSaveSheet) {
            saveSheet
                .presentationDetents([.medium])
        }
        .alert("Escaneo LiDAR", isPresented: Binding(
            get: { saveAlertMessage != nil },
            set: { if !$0 { saveAlertMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveAlertMessage ?? "")
        }
        .onDisappear {
            if controller.isScanning {
                controller.pauseScanning()
            }
        }
    }

    private var topHUD: some View {
        VStack(spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(controller.isScanning ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(controller.trackingStatus)
                        .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())

                Spacer()

                Button {
                    controller.toggleMeshOverlay()
                } label: {
                    Label(
                        controller.showMeshOverlay ? "Malla ON" : "Malla OFF",
                        systemImage: controller.showMeshOverlay ? "cube.transparent.fill" : "cube.transparent"
                    )
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                }
            }

            HStack(spacing: 12) {
                statPill(title: "Vértices", value: formatCount(controller.vertexCount))
                statPill(title: "Triángulos", value: formatCount(controller.faceCount))
                statPill(title: "Distancia · Conf.", value: centerTelemetryText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Text("Volumen: \(controller.dimensionsText) · \(controller.keyframeCount) fotos color")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var centerTelemetryText: String {
        guard let d = controller.centerDistanceMeters else {
            return "— · \(controller.depthConfidenceLabel)"
        }
        return String(format: "%.2f m · %@", d, controller.depthConfidenceLabel)
    }

    private func statPill(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var bottomControls: some View {
        HStack(spacing: 20) {
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                controller.resetScan()
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.title3.weight(.semibold))
                    Text("Reiniciar")
                        .font(.caption2)
                }
                .frame(width: 72, height: 60)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .disabled(controller.faceCount == 0 && !controller.isScanning)

            Button {
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                if controller.isScanning {
                    controller.pauseScanning()
                } else {
                    controller.startScanning()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: controller.isScanning ? "pause.fill" : "dot.radiowaves.left.and.right")
                        .font(.title3.weight(.bold))
                    Text(controller.isScanning ? "Pausar" : "Escanear")
                        .font(.headline)
                }
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .frame(height: 60)
                .background(controller.isScanning ? Color.orange : Color.accentColor, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                controller.pauseScanning()
                scanName = defaultScanName()
                showSaveSheet = true
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.title3.weight(.semibold))
                    Text("Guardar")
                        .font(.caption2)
                }
                .frame(width: 72, height: 60)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .disabled(controller.faceCount == 0)
        }
        .padding(.bottom, 6)
    }

    private var saveSheet: some View {
        NavigationStack {
            Form {
                Section("Nombre del modelo") {
                    TextField("Ej. Silla oficina", text: $scanName)
                        .textInputAutocapitalization(.sentences)
                }

                Section {
                    Toggle("Quitar piso, paredes y techo", isOn: $excludeFloorAndWalls)
                    Toggle("Filtrar ruido lejano (> 4.0 m)", isOn: $limitRangeTo4m)
                } header: {
                    Text("Filtros inteligentes LiDAR")
                } footer: {
                    Text("Descarta triángulos lejanos (> 4.0 m) donde el sensor dToF pierde precisión. Para piezas < 10 cm usa la pestaña Objeto 3D.")
                }

                Section {
                    Button {
                        performSave()
                    } label: {
                        HStack {
                            Spacer()
                            if isSaving {
                                ProgressView()
                                    .padding(.trailing, 6)
                                Text("Exportando USDZ + OBJ...")
                            } else {
                                Text("Guardar en Galería y Archivos")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isSaving || scanName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Guardar escaneo LiDAR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { showSaveSheet = false }
                        .disabled(isSaving)
                }
            }
        }
    }

    private var unsupportedView: some View {
        VStack(spacing: 14) {
            Image(systemName: "sensor.tag.radiowaves.forward")
                .font(.system(size: 52))
                .foregroundStyle(.secondary)
            Text("Sensor LiDAR no detectado")
                .font(.title3.bold())
            Text("Este modo requiere un iPhone o iPad Pro con escáner LiDAR (iPhone 12 Pro / Pro Max o superior).")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
    }

    private func performSave() {
        isSaving = true
        let name = scanName.trimmingCharacters(in: .whitespacesAndNewlines)
        let exclude = excludeFloorAndWalls
        let maxRange: Float? = limitRangeTo4m ? 4.0 : nil

        let rawMesh = controller.buildMeshData(excludeFloorAndWalls: exclude, maxRangeMeters: maxRange)
        guard !rawMesh.isEmpty else {
            isSaving = false
            showSaveSheet = false
            saveAlertMessage = "No hay geometría capturada (o el filtro eliminó toda la malla). Intenta desactivar el filtro de piso/paredes."
            return
        }

        let centered = rawMesh.centered()
        let size = centered.boundingBox.size

        do {
            let folder = try store.createScanFolder(name: name)
            let usdzURL = folder.url.appendingPathComponent("model.usdz")
            let objURL = folder.url.appendingPathComponent("model.obj")

            Task.detached(priority: .userInitiated) {
                do {
                    try MeshExporter.exportOBJ(meshData: centered, to: objURL)

                    var primary = "model.usdz"
                    do {
                        try MeshExporter.exportUSDZ(meshData: centered, to: usdzURL)
                    } catch {
                        primary = "model.obj"
                    }

                    let meta = ScanMetadata(
                        folderName: folder.folderName,
                        name: name,
                        mode: .lidarMesh,
                        vertexCount: centered.vertices.count,
                        faceCount: centered.faces.count,
                        widthMeters: size.x,
                        heightMeters: size.y,
                        depthMeters: size.z,
                        primaryFileName: primary
                    )
                    let successMsg = (primary == "model.usdz")
                        ? "Modelo '\(name)' guardado en USDZ y OBJ. Ya puedes verlo en Galería o enviarlo a tu PC."
                        : "Modelo '\(name)' guardado en OBJ (USDZ no disponible en este dispositivo)."

                    await MainActor.run {
                        do {
                            try store.saveMetadata(meta)
                            AppLogger.log("LiDAR", "Escaneo '\(name)' guardado (\(primary), \(centered.faces.count) caras)")
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            isSaving = false
                            showSaveSheet = false
                            saveAlertMessage = successMsg
                        } catch {
                            AppLogger.log("LiDAR", "Error guardando metadata de '\(name)': \(error.localizedDescription)")
                            isSaving = false
                            saveAlertMessage = "Error guardando metadata: \(error.localizedDescription)"
                        }
                    }
                } catch {
                    AppLogger.log("LiDAR", "Error exportando '\(name)': \(error.localizedDescription)")
                    await MainActor.run {
                        try? FileManager.default.removeItem(at: folder.url)
                        isSaving = false
                        saveAlertMessage = "Error exportando malla: \(error.localizedDescription)"
                    }
                }
            }
        } catch {
            isSaving = false
            saveAlertMessage = "No se pudo crear la carpeta del escaneo: \(error.localizedDescription)"
        }
    }

    private func defaultScanName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH-mm"
        return "LiDAR \(formatter.string(from: Date()))"
    }

    private func formatCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000)
        } else if count >= 1_000 {
            return String(format: "%.1fk", Double(count) / 1_000)
        }
        return "\(count)"
    }
}

private struct ARViewContainer: UIViewRepresentable {
    let controller: LiDARSessionController

    func makeUIView(context: Context) -> ARView {
        let arView = ARView(frame: .zero)
        controller.configure(arView: arView)
        return arView
    }

    func updateUIView(_ uiView: ARView, context: Context) {}
}
