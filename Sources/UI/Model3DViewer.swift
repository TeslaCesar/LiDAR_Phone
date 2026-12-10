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
        if let scene = try? SCNScene(url: url, options: nil) {
            scnView.scene = scene
        } else {
            let asset = MDLAsset(url: url)
            scnView.scene = SCNScene(mdlAsset: asset)
        }
        scnView.debugOptions = showWireframe ? [.renderAsWireframe] : []
    }

    final class Coordinator {
        var loadedURL: URL?
    }
}
