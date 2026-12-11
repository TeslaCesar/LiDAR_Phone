import SwiftUI
import RealityKit
import UIKit

enum ObjectCapturePhase: Equatable {
    case idle
    case capturing
    case reconstructing(progress: Double)
    case completed(ScanMetadata)
    case failed(String)
}

#if targetEnvironment(simulator)
struct ObjectCaptureFlowView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Image(systemName: "cube.transparent")
                    .font(.system(size: 52))
                    .foregroundStyle(.secondary)
                Text("Object Capture requiere un iPhone físico")
                    .font(.title3.bold())
                Text("El simulador de iOS no expone cámara ni sensor LiDAR para ObjectCaptureSession.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
            .navigationTitle("Object Capture")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
#else
struct ObjectCaptureFlowView: View {
    @EnvironmentObject private var store: ScanStore

    @State private var phase: ObjectCapturePhase = .idle
    @State private var session: ObjectCaptureSession?
    @State private var captureState: ObjectCaptureSession.CaptureState = .initializing
    @State private var feedbackMessages: [String] = []
    @State private var shotsTaken: Int = 0
    @State private var completedPass: Bool = false
    @State private var isObjectNotFlippable: Bool = false
    @State private var isTransitioning: Bool = false

    @State private var objectName: String = ""
    @State private var tempRootURL: URL?
    @State private var reconstructionTask: Task<Void, Never>?
    @State private var monitorTask: Task<Void, Never>?

    private var isSupported: Bool {
        ObjectCaptureSession.isSupported && PhotogrammetrySession.isSupported
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color(.systemBackground).ignoresSafeArea()

                if !isSupported {
                    unsupportedView
                } else {
                    switch phase {
                    case .idle:
                        idleView
                    case .capturing:
                        capturingView
                    case .reconstructing(let progress):
                        reconstructingView(progress: progress)
                    case .completed(let meta):
                        completedView(metadata: meta)
                    case .failed(let message):
                        failedView(message: message)
                    }
                }
            }
            .navigationTitle("Object Capture")
            .navigationBarTitleDisplayMode(.inline)
        }
        .onDisappear {
            if case .capturing = phase {
                cancelCapture()
            }
        }
    }

    // MARK: - Phase Views

    private var idleView: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "cube.transparent.fill")
                    .font(.system(size: 58))
                    .foregroundStyle(Color.accentColor)
                    .padding(.top, 18)

                Text("Escaneo de Objetos con Textura PBR")
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)

                Text("Combina LiDAR + fotos en el chip del iPhone para aislar el objeto del piso o la mesa y generar una malla detallada con textura real.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                VStack(alignment: .leading, spacing: 10) {
                    tipRow(icon: "lightbulb", text: "Usa buena iluminación pareja y sin sombras duras.")
                    tipRow(icon: "arrow.triangle.2.circlepath", text: "Rodea el objeto despacio (ideal 40–120 fotos para cuidar la RAM).")
                    tipRow(icon: "sparkles", text: "Para metal espejo o vidrio, aplica talco o spray mate temporal.")
                }
                .padding()
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                VStack(alignment: .leading, spacing: 6) {
                    Text("Nombre del objeto")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("Ej. Tenis, Figura, Cuchillo...", text: $objectName)
                        .textFieldStyle(.roundedBorder)
                }

                Button {
                    startNewSession()
                } label: {
                    Label("Iniciar captura guiada", systemImage: "camera.viewfinder")
                        .font(.headline)
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .padding(.top, 6)
            }
            .padding(20)
        }
    }

    private func tipRow(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(Color.accentColor)
                .frame(width: 22)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.primary)
        }
    }

    @ViewBuilder
    private var capturingView: some View {
        if let activeSession = session {
            ZStack {
                ObjectCaptureView(session: activeSession)
                    .ignoresSafeArea()

                VStack(spacing: 10) {
                    HStack {
                        Button {
                            cancelCapture()
                        } label: {
                            Label("Cancelar", systemImage: "xmark")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(.ultraThinMaterial, in: Capsule())
                        }

                        Spacer()

                        Label("\(shotsTaken) fotos", systemImage: "camera.fill")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                    }

                    if shotsTaken > 150 {
                        Text("Muchos cuadros (\(shotsTaken)): considera finalizar para cuidar los 6 GB de RAM.")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.orange, in: Capsule())
                    }

                    ForEach(feedbackMessages, id: \.self) { msg in
                        Text(msg)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.yellow, in: Capsule())
                    }

                    Spacer()

                    captureActionBar(activeSession: activeSession)
                }
                .padding(16)
            }
        }
    }

    @ViewBuilder
    private func captureActionBar(activeSession: ObjectCaptureSession) -> some View {
        VStack(spacing: 10) {
            switch captureState {
            case .ready:
                Text("Apunta al objeto y toca 'Detectar objeto'")
                    .font(.caption)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())

                Button {
                    guard !isTransitioning else { return }
                    guard case .ready = activeSession.state else {
                        AppLogger.log("ObjectCapture", "Ignored startDetecting: state=\(String(describing: activeSession.state))")
                        return
                    }
                    isTransitioning = true
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    let ok = activeSession.startDetecting()
                    AppLogger.log("ObjectCapture", "Tap Detectar objeto -> ok=\(ok)")
                    releaseTransitionLockSoon()
                } label: {
                    Text("Detectar objeto")
                        .font(.headline)
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .disabled(isTransitioning)

            case .detecting:
                Text("Ajusta la caja alrededor del objeto")
                    .font(.caption)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())

                Button {
                    guard !isTransitioning else { return }
                    guard case .detecting = activeSession.state else {
                        AppLogger.log("ObjectCapture", "Ignored startCapturing: state=\(String(describing: activeSession.state))")
                        return
                    }
                    isTransitioning = true
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    activeSession.startCapturing()
                    AppLogger.log("ObjectCapture", "Tap Iniciar escaneo")
                    releaseTransitionLockSoon()
                } label: {
                    Text("Iniciar escaneo")
                        .font(.headline)
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(Color.green, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .disabled(isTransitioning)

            case .capturing:
                if completedPass {
                    HStack(spacing: 12) {
                        if !isObjectNotFlippable {
                            Button {
                                guard !isTransitioning else { return }
                                guard case .capturing = activeSession.state,
                                      activeSession.userCompletedScanPass,
                                      !activeSession.feedback.contains(.objectNotFlippable) else {
                                    AppLogger.log("ObjectCapture", "Ignored beginNewScanPassAfterFlip: state=\(String(describing: activeSession.state)), completedPass=\(activeSession.userCompletedScanPass)")
                                    return
                                }
                                isTransitioning = true
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                activeSession.beginNewScanPassAfterFlip()
                                completedPass = false
                                AppLogger.log("ObjectCapture", "Tap Voltear y otra pasada (shots=\(shotsTaken))")
                                releaseTransitionLockSoon()
                            } label: {
                                Text("Voltear y otra pasada")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 52)
                                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .disabled(isTransitioning)
                        } else {
                            Button {
                                guard !isTransitioning else { return }
                                guard case .capturing = activeSession.state,
                                      activeSession.userCompletedScanPass else {
                                    AppLogger.log("ObjectCapture", "Ignored beginNewScanPass: state=\(String(describing: activeSession.state))")
                                    return
                                }
                                isTransitioning = true
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                activeSession.beginNewScanPass()
                                completedPass = false
                                AppLogger.log("ObjectCapture", "Tap Otra pasada sin voltear (shots=\(shotsTaken))")
                                releaseTransitionLockSoon()
                            } label: {
                                Text("Otra pasada (sin voltear)")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 52)
                                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .disabled(isTransitioning)
                        }

                        Button {
                            guard !isTransitioning else { return }
                            guard case .capturing = activeSession.state else {
                                AppLogger.log("ObjectCapture", "Ignored finish(completedPass): state=\(String(describing: activeSession.state))")
                                return
                            }
                            isTransitioning = true
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            activeSession.finish()
                            AppLogger.log("ObjectCapture", "Tap Procesar 3D (shots=\(shotsTaken))")
                            releaseTransitionLockSoon()
                        } label: {
                            Text("Procesar 3D")
                                .font(.headline)
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .frame(height: 52)
                                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(isTransitioning)
                    }
                } else {
                    HStack(spacing: 12) {
                        Text("Rodea el objeto despacio...")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())

                        if shotsTaken >= 18 {
                            Button {
                                guard !isTransitioning else { return }
                                guard case .capturing = activeSession.state else {
                                    AppLogger.log("ObjectCapture", "Ignored finish(early): state=\(String(describing: activeSession.state))")
                                    return
                                }
                                isTransitioning = true
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                activeSession.finish()
                                AppLogger.log("ObjectCapture", "Tap Finalizar anticipado (shots=\(shotsTaken))")
                                releaseTransitionLockSoon()
                            } label: {
                                Text("Finalizar")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 12)
                                    .background(Color.accentColor, in: Capsule())
                            }
                            .disabled(isTransitioning)
                        }
                    }
                }

            case .finishing:
                ProgressView("Cerrando captura...")
                    .padding()
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            default:
                EmptyView()
            }
        }
    }

    private func reconstructingView(progress: Double) -> some View {
        VStack(spacing: 18) {
            ProgressView(value: progress, total: 1.0)
                .progressViewStyle(.linear)
                .tint(Color.accentColor)
                .padding(.horizontal, 32)

            Text("Reconstruyendo modelo 3D en tu iPhone...")
                .font(.headline)

            Text(String(format: "%.0f%% completado", progress * 100))
                .font(.title2.monospacedDigit().bold())
                .foregroundStyle(Color.accentColor)

            Text("Todo el procesamiento ocurre localmente en el chip A14. No cierres la app.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            Button("Cancelar procesamiento", role: .destructive) {
                reconstructionTask?.cancel()
                cleanupTempWorkspace()
                phase = .idle
            }
            .padding(.top, 8)
        }
        .padding()
    }

    private func completedView(metadata: ScanMetadata) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 56))
                .foregroundStyle(.green)

            Text("¡Modelo 3D listo!")
                .font(.title2.bold())

            VStack(spacing: 6) {
                Text(metadata.name)
                    .font(.headline)
                Text(metadata.formattedDimensionsCM)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("\(metadata.vertexCount) vértices · \(metadata.faceCount) triángulos")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 24)

            Text("Ya está disponible en la pestaña Galería, en la app Archivos y en el servidor Wi-Fi.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            Button {
                objectName = ""
                phase = .idle
            } label: {
                Text("Escanear otro objeto")
                    .font(.headline)
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(.horizontal, 24)
        }
    }

    private func failedView(message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 50))
                .foregroundStyle(.orange)
            Text("No se pudo completar el escaneo")
                .font(.headline)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Button("Intentar de nuevo") {
                phase = .idle
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var unsupportedView: some View {
        VStack(spacing: 14) {
            Image(systemName: "cube.transparent")
                .font(.system(size: 52))
                .foregroundStyle(.secondary)
            Text("Object Capture no disponible")
                .font(.title3.bold())
            Text("Requiere un dispositivo con sensor LiDAR y iOS 17 o superior.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
    }

    // MARK: - Session Lifecycle

    private func startNewSession() {
        cleanupTempWorkspace()

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LidarForge_OC_\(UUID().uuidString)", isDirectory: true)
        let imagesDir = tempDir.appendingPathComponent("Images", isDirectory: true)
        let checkpointsDir = tempDir.appendingPathComponent("Checkpoints", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: checkpointsDir, withIntermediateDirectories: true)
        } catch {
            phase = .failed("No se pudo preparar carpeta temporal: \(error.localizedDescription)")
            return
        }

        tempRootURL = tempDir

        let newSession = ObjectCaptureSession()
        var config = ObjectCaptureSession.Configuration()
        config.checkpointDirectory = checkpointsDir

        newSession.start(imagesDirectory: imagesDir, configuration: config)
        self.session = newSession
        self.captureState = newSession.state
        self.shotsTaken = 0
        self.completedPass = false
        self.isObjectNotFlippable = false
        self.isTransitioning = false
        self.feedbackMessages = []
        self.phase = .capturing
        let mem = AppLogger.freeMemoryMB().map { "\($0) MB" } ?? "N/A"
        AppLogger.log("ObjectCapture", "Sesión iniciada (RAM libre=\(mem))")

        startMonitoring(activeSession: newSession, imagesDir: imagesDir, checkpointsDir: checkpointsDir)
    }

    private func releaseTransitionLockSoon() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            isTransitioning = false
        }
    }

    private func startMonitoring(
        activeSession: ObjectCaptureSession,
        imagesDir: URL,
        checkpointsDir: URL
    ) {
        monitorTask?.cancel()
        var lastLoggedState = ""
        monitorTask = Task { @MainActor in
            while !Task.isCancelled && self.session === activeSession {
                self.captureState = activeSession.state
                self.shotsTaken = activeSession.numberOfShotsTaken
                self.completedPass = activeSession.userCompletedScanPass
                self.isObjectNotFlippable = activeSession.feedback.contains(.objectNotFlippable)
                self.feedbackMessages = Self.translateFeedback(activeSession.feedback)

                let stateStr = String(describing: activeSession.state)
                if stateStr != lastLoggedState {
                    lastLoggedState = stateStr
                    let mem = AppLogger.freeMemoryMB().map { "\($0) MB" } ?? "N/A"
                    AppLogger.log("ObjectCapture", "Estado -> \(stateStr) (shots=\(self.shotsTaken), RAM=\(mem))")
                }

                switch activeSession.state {
                case .completed:
                    // Critical for 6 GB RAM (iPhone 12 Pro Max): release ARKit/camera session before photogrammetry.
                    self.session = nil
                    self.phase = .reconstructing(progress: 0.0)
                    AppLogger.log("ObjectCapture", "Captura completada, liberando cámara 1.0s antes de reconstruir")
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    await runPhotogrammetry(imagesDir: imagesDir, checkpointsDir: checkpointsDir)
                    return

                case .failed(let error):
                    self.session = nil
                    cleanupTempWorkspace()
                    AppLogger.log("ObjectCapture", "Sesión falló: \(error.localizedDescription)")
                    self.phase = .failed(error.localizedDescription)
                    return

                default:
                    break
                }

                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
    }

    private func runPhotogrammetry(imagesDir: URL, checkpointsDir: URL) async {
        let finalName = objectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Objeto \(Self.shortTimeString())"
            : objectName.trimmingCharacters(in: .whitespacesAndNewlines)

        let folder: (folderName: String, url: URL)
        do {
            folder = try store.createScanFolder(name: finalName)
        } catch {
            cleanupTempWorkspace()
            AppLogger.log("ObjectCapture", "Error creando carpeta destino: \(error.localizedDescription)")
            phase = .failed("Error creando carpeta destino: \(error.localizedDescription)")
            return
        }

        let outputUSDZ = folder.url.appendingPathComponent("model.usdz")
        let memBefore = AppLogger.freeMemoryMB().map { "\($0) MB" } ?? "N/A"
        AppLogger.log("ObjectCapture", "Iniciando PhotogrammetrySession (RAM libre=\(memBefore))")

        reconstructionTask = Task.detached(priority: .userInitiated) {
            do {
                // Run PhotogrammetrySession inside a scoped helper so it deallocates before MeshData.from parses the USDZ
                try await Self.executePhotogrammetry(
                    imagesDir: imagesDir,
                    checkpointsDir: checkpointsDir,
                    outputUSDZ: outputUSDZ
                ) { fraction in
                    await MainActor.run {
                        self.phase = .reconstructing(progress: fraction)
                    }
                }

                let mesh = (try? MeshData.from(url: outputUSDZ)) ?? MeshData(vertices: [], normals: [], colors: nil, faces: [])
                let size = mesh.boundingBox.size
                let meta = ScanMetadata(
                    folderName: folder.folderName,
                    name: finalName,
                    mode: .objectCapture,
                    vertexCount: mesh.vertices.count,
                    faceCount: mesh.faces.count,
                    widthMeters: size.x,
                    heightMeters: size.y,
                    depthMeters: size.z,
                    primaryFileName: "model.usdz"
                )
                await MainActor.run {
                    do {
                        try store.saveMetadata(meta)
                        cleanupTempWorkspace()
                        AppLogger.log("ObjectCapture", "Modelo '\(finalName)' completado (\(meta.faceCount) caras)")
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        self.phase = .completed(meta)
                    } catch {
                        AppLogger.log("ObjectCapture", "Error guardando metadata: \(error.localizedDescription)")
                        self.phase = .failed("Modelo generado pero falló metadata: \(error.localizedDescription)")
                    }
                }
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: folder.url)
                AppLogger.log("ObjectCapture", "Reconstrucción cancelada por usuario")
            } catch {
                try? FileManager.default.removeItem(at: folder.url)
                AppLogger.log("ObjectCapture", "Error en Photogrammetry: \(error.localizedDescription)")
                await MainActor.run {
                    cleanupTempWorkspace()
                    self.phase = .failed("Error en reconstrucción 3D: \(error.localizedDescription)")
                }
            }
        }
    }

    private static func executePhotogrammetry(
        imagesDir: URL,
        checkpointsDir: URL,
        outputUSDZ: URL,
        onProgress: @escaping @Sendable (Double) async -> Void
    ) async throws {
        var pgConfig = PhotogrammetrySession.Configuration()
        pgConfig.checkpointDirectory = checkpointsDir

        let pgSession = try PhotogrammetrySession(input: imagesDir, configuration: pgConfig)
        try pgSession.process(requests: [.modelFile(url: outputUSDZ, detail: .reduced)])

        for try await output in pgSession.outputs {
            if Task.isCancelled {
                pgSession.cancel()
                throw CancellationError()
            }
            switch output {
            case .requestProgress(_, let fraction):
                await onProgress(fraction)
            case .requestError(_, let error):
                throw error
            case .processingComplete:
                return
            case .processingCancelled:
                throw CancellationError()
            default:
                break
            }
        }
    }

    private func cancelCapture() {
        monitorTask?.cancel()
        monitorTask = nil
        if let active = session {
            switch active.state {
            case .completed, .failed:
                break
            default:
                active.cancel()
            }
        }
        session = nil
        cleanupTempWorkspace()
        AppLogger.log("ObjectCapture", "Captura cancelada")
        phase = .idle
    }

    private func cleanupTempWorkspace() {
        if let root = tempRootURL {
            try? FileManager.default.removeItem(at: root)
            tempRootURL = nil
        }
    }

    private static func translateFeedback(_ feedback: Set<ObjectCaptureSession.Feedback>) -> [String] {
        var result: [String] = []
        for item in feedback {
            switch item {
            case .objectTooClose:
                result.append("Aléjate un poco del objeto")
            case .objectTooFar:
                result.append("Acércate un poco más")
            case .movingTooFast:
                result.append("Muévete más despacio")
            case .environmentLowLight, .environmentTooDark:
                result.append("Se necesita más iluminación")
            case .outOfFieldOfView:
                result.append("Centra el objeto en la pantalla")
            default:
                break
            }
        }
        return Array(result.prefix(2))
    }

    private static func shortTimeString() -> String {
        let f = DateFormatter()
        f.dateFormat = "HH-mm"
        return f.string(from: Date())
    }
}
#endif
