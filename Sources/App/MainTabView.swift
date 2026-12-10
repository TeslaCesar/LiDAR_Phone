import SwiftUI

struct MainTabView: View {
    var body: some View {
        TabView {
            LiDARScannerView()
                .tabItem {
                    Label("LiDAR", systemImage: "dot.radiowaves.left.and.right")
                }

            ObjectCaptureFlowView()
                .tabItem {
                    Label("Objeto 3D", systemImage: "cube.transparent")
                }

            ScanGalleryView()
                .tabItem {
                    Label("Galería", systemImage: "square.grid.2x2")
                }

            WiFiTransferView()
                .tabItem {
                    Label("Enviar a PC", systemImage: "wifi")
                }
        }
        .tint(Color.accentColor)
    }
}
