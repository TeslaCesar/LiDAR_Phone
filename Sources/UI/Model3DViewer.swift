import SwiftUI
import SceneKit
import SceneKit.ModelIO
import ModelIO

struct Model3DViewer: UIViewRepresentable {
    let url: URL
    var showWireframe: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> SCNView {
        let scnView = SCNView(frame: .zero)
        scnView.backgroundColor = UIColor(red: 0.04, green: 0.06, blue: 0.11, alpha: 1.0)
        scnView.allowsCameraControl = true
        scnView.autoenablesDefaultLighting = true
        scnView.antialiasingMode = .multisampling4X
        loadScene(into: scnView, coordinator: context.coordinator)
        return scnView
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        if context.coordinator.loadedURL != url {
            loadScene(into: uiView, coordinator: context.coordinator)
        }
        uiView.debugOptions = showWireframe ? [.renderAsWireframe] : []
    }

    private func loadScene(into scnView: SCNView, coordinator: Coordinator) {
        coordinator.loadedURL = url
        let scene: SCNScene
        if let loaded = try? SCNScene(url: url, options: nil) {
            scene = loaded
        } else {
            let asset = MDLAsset(url: url)
            scene = SCNScene(mdlAsset: asset)
        }

        scene.rootNode.enumerateHierarchy { node, _ in
            if let materials = node.geometry?.materials {
                for material in materials {
                    material.isDoubleSided = true
                }
            }
        }

        let (minVec, maxVec) = scene.rootNode.boundingBox
        let dx = maxVec.x - minVec.x
        let dy = maxVec.y - minVec.y
        let dz = maxVec.z - minVec.z
        let center = SCNVector3(
            (minVec.x + maxVec.x) * 0.5,
            (minVec.y + maxVec.y) * 0.5,
            (minVec.z + maxVec.z) * 0.5
        )
        let radius = max(Float(0.05), sqrt(dx * dx + dy * dy + dz * dz) * 0.5)

        let pivotNode = SCNNode()
        pivotNode.position = center
        scene.rootNode.addChildNode(pivotNode)

        let camera = SCNCamera()
        camera.automaticallyAdjustsZRange = true
        camera.zNear = 0.01
        camera.zFar = 500
        camera.fieldOfView = 50

        let cameraNode = SCNNode()
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(
            center.x,
            center.y + radius * 0.45,
            center.z + radius * 2.3
        )
        let lookAt = SCNLookAtConstraint(target: pivotNode)
        lookAt.isGimbalLockEnabled = true
        cameraNode.constraints = [lookAt]
        scene.rootNode.addChildNode(cameraNode)

        let ambientLight = SCNLight()
        ambientLight.type = .ambient
        ambientLight.intensity = 350
        let ambientNode = SCNNode()
        ambientNode.light = ambientLight
        scene.rootNode.addChildNode(ambientNode)

        scnView.scene = scene
        scnView.pointOfView = cameraNode
        scnView.debugOptions = showWireframe ? [.renderAsWireframe] : []
    }

    final class Coordinator {
        var loadedURL: URL?
    }
}
