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

    private weak var arView: ARView?
    private var meshAnchors: [UUID: ARMeshAnchor] = [:]
    private var lastStatsUpdate: TimeInterval = 0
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
    }

    func pauseScanning() {
        arView?.session.pause()
        isScanning = false
        trackingStatus = "Escaneo en pausa"
    }

    func resetScan() {
        meshAnchors.removeAll()
        DispatchQueue.main.async {
            self.anchorCount = 0
            self.vertexCount = 0
            self.faceCount = 0
            self.dimensionsText = "0.0 × 0.0 × 0.0 cm"
        }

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

    func buildMeshData(excludeFloorAndWalls: Bool) -> MeshData {
        let anchors = Array(meshAnchors.values)
        let currentFrame = arView?.session.currentFrame
        return MeshData.from(
            anchors: anchors,
            excludeFloorAndWalls: excludeFloorAndWalls,
            cameraFrame: currentFrame
        )
    }

    private func makeConfiguration() -> ARWorldTrackingConfiguration {
        let config = ARWorldTrackingConfiguration()
        if supportsClassification {
            config.sceneReconstruction = .meshWithClassification
        } else if supportsBasicMesh {
            config.sceneReconstruction = .mesh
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
                let localPos = basePtr.advanced(by: offset + idx * stride)
                    .assumingMemoryBound(to: SIMD3<Float>.self).pointee
                let world4 = transform * SIMD4<Float>(localPos, 1.0)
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
