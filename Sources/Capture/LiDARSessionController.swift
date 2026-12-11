import Foundation
import ARKit
import RealityKit
import UIKit

final class LiDARSessionController: NSObject, ObservableObject, ARSessionDelegate {
    @Published var isLiDARSupported: Bool
    @Published var isScanning: Bool = false
    @Published var showMeshOverlay: Bool = true
    @Published var anchorCount: Int = 0
    @Published var vertexCount: Int = 0
    @Published var faceCount: Int = 0
    @Published var dimensionsText: String = "0.0 × 0.0 × 0.0 cm"
    @Published var trackingStatus: String = "Listo para escanear"
    @Published var thermalWarning: String? = nil
    @Published var centerDistanceMeters: Float? = nil
    @Published var depthConfidenceLabel: String = "—"
    @Published var rangeGuidance: String? = nil
    @Published var distanceTraveledMeters: Float = 0
    @Published var useClassification: Bool = true
    @Published var keyframeCount: Int = 0

    private weak var arView: ARView?
    private var meshAnchors: [UUID: ARMeshAnchor] = [:]
    private let colorBuffer = ColorKeyframeBuffer()
    private var lastStatsUpdate: TimeInterval = 0
    private var lastFrameUpdate: TimeInterval = 0
    private var lastCameraPosition: SIMD3<Float>?
    private var thermalObserver: NSObjectProtocol?

    private let supportsClassification = ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification)
    private let supportsBasicMesh = ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)

    override init() {
        self.isLiDARSupported = ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification)
            || ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
        super.init()

        updateThermalState()
        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateThermalState()
        }
    }

    deinit {
        if let observer = thermalObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func configure(arView: ARView) {
        self.arView = arView
        arView.automaticallyConfigureSession = false
        arView.session.delegate = self
        applyOverlaySetting()
    }

    func startScanning() {
        guard isLiDARSupported, let arView else { return }
        let config = makeConfiguration()
        arView.session.run(config)
        isScanning = true
        trackingStatus = "Escaneando entorno..."
        AppLogger.log("LiDAR", "Escaneo iniciado (classification=\(useClassification))")
    }

    func pauseScanning() {
        arView?.session.pause()
        isScanning = false
        trackingStatus = "Escaneo en pausa"
        AppLogger.log("LiDAR", "Escaneo en pausa (anchors=\(meshAnchors.count), vertices=\(vertexCount), keyframes=\(colorBuffer.count))")
    }

    func resetScan() {
        meshAnchors.removeAll()
        colorBuffer.reset()
        lastCameraPosition = nil
        DispatchQueue.main.async {
            self.anchorCount = 0
            self.vertexCount = 0
            self.faceCount = 0
            self.keyframeCount = 0
            self.dimensionsText = "0.0 × 0.0 × 0.0 cm"
            self.distanceTraveledMeters = 0
            self.centerDistanceMeters = nil
            self.depthConfidenceLabel = "—"
            self.rangeGuidance = nil
        }
        AppLogger.log("LiDAR", "Escaneo reiniciado")

        guard isLiDARSupported, let arView else { return }
        let config = makeConfiguration()
        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        if !isScanning {
            arView.session.pause()
            trackingStatus = "Reiniciado · Listo"
        } else {
            trackingStatus = "Escaneando desde cero..."
        }
    }

    func toggleMeshOverlay() {
        showMeshOverlay.toggle()
        applyOverlaySetting()
    }

    func toggleClassificationMode() {
        useClassification.toggle()
        if isScanning, let arView, isLiDARSupported {
            arView.session.run(makeConfiguration())
        }
    }

    func buildMeshData(excludeFloorAndWalls: Bool, maxRangeMeters: Float? = nil) -> MeshData {
        let anchors = Array(meshAnchors.values)
        let currentFrame = arView?.session.currentFrame
        let keyframes = colorBuffer.snapshot()
        let mesh = MeshData.from(
            anchors: anchors,
            excludeFloorAndWalls: excludeFloorAndWalls,
            maxRangeMeters: maxRangeMeters,
            cameraFrame: currentFrame,
            colorKeyframes: keyframes
        )
        AppLogger.log("LiDAR", "Malla construida: \(mesh.vertices.count) vertices, \(mesh.faces.count) caras, keyframes=\(keyframes.count), excludeFloor=\(excludeFloorAndWalls), maxRange=\(String(describing: maxRangeMeters))")
        return mesh
    }

    private func makeConfiguration() -> ARWorldTrackingConfiguration {
        let config = ARWorldTrackingConfiguration()
        if useClassification && supportsClassification {
            config.sceneReconstruction = .meshWithClassification
        } else if supportsBasicMesh {
            config.sceneReconstruction = .mesh
        } else if supportsClassification {
            config.sceneReconstruction = .meshWithClassification
        }
        config.environmentTexturing = .automatic
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }
        return config
    }

    private func applyOverlaySetting() {
        guard let arView else { return }
        if showMeshOverlay {
            arView.debugOptions.insert(.showSceneUnderstanding)
        } else {
            arView.debugOptions.remove(.showSceneUnderstanding)
        }
    }

    private func updateThermalState() {
        let state = ProcessInfo.processInfo.thermalState
        DispatchQueue.main.async {
            switch state {
            case .serious:
                self.thermalWarning = "iPhone tibio: considera guardar pronto."
            case .critical:
                self.thermalWarning = "Temperatura alta: guarda el escaneo y deja enfriar."
            default:
                self.thermalWarning = nil
            }
        }
    }

    // MARK: - ARSessionDelegate

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        var changed = false
        for anchor in anchors {
            if let meshAnchor = anchor as? ARMeshAnchor {
                meshAnchors[meshAnchor.identifier] = meshAnchor
                changed = true
            }
        }
        if changed {
            throttledStatsRefresh()
        }
    }

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        var changed = false
        for anchor in anchors {
            if let meshAnchor = anchor as? ARMeshAnchor {
                meshAnchors[meshAnchor.identifier] = meshAnchor
                changed = true
            }
        }
        if changed {
            throttledStatsRefresh()
        }
    }

    func session(_ session: ARSession, didRemove anchors: [ARAnchor]) {
        var changed = false
        for anchor in anchors {
            if meshAnchors.removeValue(forKey: anchor.identifier) != nil {
                changed = true
            }
        }
        if changed {
            throttledStatsRefresh()
        }
    }

    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let status: String
        switch camera.trackingState {
        case .normal:
            status = isScanning ? "Tracking óptimo" : "Listo para escanear"
        case .notAvailable:
            status = "Tracking no disponible"
        case .limited(let reason):
            switch reason {
            case .initializing:
                status = "Inicializando sensores..."
            case .excessiveMotion:
                status = "Mueve el iPhone más despacio"
            case .insufficientFeatures:
                status = "Apunta a una zona con más luz o textura"
            case .relocalizing:
                status = "Relocalizando escena..."
            @unknown default:
                status = "Tracking limitado"
            }
        }

        DispatchQueue.main.async {
            self.trackingStatus = status
        }
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        if isScanning {
            _ = colorBuffer.capture(from: frame)
        }
        let now = Date().timeIntervalSinceReferenceDate
        guard now - lastFrameUpdate >= 0.25 else { return }
        lastFrameUpdate = now

        let kfCount = colorBuffer.count

        var newDistanceTraveled = distanceTraveledMeters
        if isScanning {
            let col = frame.camera.transform.columns.3
            let camPos = SIMD3<Float>(col.x, col.y, col.z)
            if let prev = lastCameraPosition {
                let delta = simd_distance(camPos, prev)
                if delta < 1.5 {
                    newDistanceTraveled += delta
                }
            }
            lastCameraPosition = camPos
        }

        var sampledDist: Float?
        var confidenceText = "—"
        if let sceneDepth = frame.sceneDepth {
            let depthMap = sceneDepth.depthMap
            CVPixelBufferLockBaseAddress(depthMap, .readOnly)
            if let base = CVPixelBufferGetBaseAddress(depthMap) {
                let w = CVPixelBufferGetWidth(depthMap)
                let h = CVPixelBufferGetHeight(depthMap)
                let bpr = CVPixelBufferGetBytesPerRow(depthMap)
                let ptr = base.advanced(by: (h / 2) * bpr + (w / 2) * MemoryLayout<Float32>.stride)
                let d = ptr.loadUnaligned(fromByteOffset: 0, as: Float32.self)
                if d.isFinite && d > 0.05 && d < 12.0 {
                    sampledDist = Float(d)
                }
            }
            CVPixelBufferUnlockBaseAddress(depthMap, .readOnly)

            if let confMap = sceneDepth.confidenceMap {
                CVPixelBufferLockBaseAddress(confMap, .readOnly)
                if let cBase = CVPixelBufferGetBaseAddress(confMap) {
                    let cw = CVPixelBufferGetWidth(confMap)
                    let ch = CVPixelBufferGetHeight(confMap)
                    let cbpr = CVPixelBufferGetBytesPerRow(confMap)
                    let raw = cBase.advanced(by: (ch / 2) * cbpr + (cw / 2)).loadUnaligned(fromByteOffset: 0, as: UInt8.self)
                    switch raw {
                    case 2: confidenceText = "Alta"
                    case 1: confidenceText = "Media"
                    default: confidenceText = "Baja"
                    }
                }
                CVPixelBufferUnlockBaseAddress(confMap, .readOnly)
            }
        }

        let guidance: String?
        if let d = sampledDist, d < 0.35 {
            guidance = "Muy cerca (<0.35 m) · aléjate a 0.5–3.5 m"
        } else if let d = sampledDist, d > 3.8 {
            guidance = "Muy lejos (>3.8 m) · precisión baja"
        } else if newDistanceTraveled > 12.0 {
            guidance = "Recorrido >12 m · posible drift de ARKit"
        } else {
            guidance = nil
        }

        DispatchQueue.main.async {
            self.distanceTraveledMeters = newDistanceTraveled
            self.centerDistanceMeters = sampledDist
            self.depthConfidenceLabel = confidenceText
            self.rangeGuidance = guidance
            self.keyframeCount = kfCount
        }
    }

    private func throttledStatsRefresh() {
        let now = Date().timeIntervalSinceReferenceDate
        guard now - lastStatsUpdate >= 0.35 else { return }
        lastStatsUpdate = now

        let snapshot = Array(meshAnchors.values)
        var vTotal = 0
        var fTotal = 0
        var minBounds = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var maxBounds = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        var hasPoints = false

        for anchor in snapshot {
            let g = anchor.geometry
            let vCount = g.vertices.count
            vTotal += vCount
            fTotal += g.faces.count

            guard vCount > 0 else { continue }
            let step = max(1, vCount / 24)
            let basePtr = g.vertices.buffer.contents()
            let offset = g.vertices.offset
            let stride = g.vertices.stride
            let transform = anchor.transform

            var idx = 0
            while idx < vCount {
                let vPtr = basePtr.advanced(by: offset + idx * stride)
                let lx = vPtr.loadUnaligned(fromByteOffset: 0, as: Float.self)
                let ly = vPtr.loadUnaligned(fromByteOffset: 4, as: Float.self)
                let lz = vPtr.loadUnaligned(fromByteOffset: 8, as: Float.self)
                let world4 = transform * SIMD4<Float>(lx, ly, lz, 1.0)
                let worldPos = SIMD3<Float>(world4.x, world4.y, world4.z)
                minBounds = simd_min(minBounds, worldPos)
                maxBounds = simd_max(maxBounds, worldPos)
                hasPoints = true
                idx += step
            }
        }

        let sizeText: String
        if !hasPoints {
            sizeText = "0.0 × 0.0 × 0.0 cm"
        } else {
            let size = (maxBounds - minBounds) * 100.0
            sizeText = String(format: "%.1f × %.1f × %.1f cm", max(size.x, 0), max(size.y, 0), max(size.z, 0))
        }

        DispatchQueue.main.async {
            self.anchorCount = snapshot.count
            self.vertexCount = vTotal
            self.faceCount = fTotal
            self.dimensionsText = sizeText
        }
    }
}
