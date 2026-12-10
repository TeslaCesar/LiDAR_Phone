import SwiftUI

@main
struct LidarForgeApp: App {
    @StateObject private var store = ScanStore()
    @StateObject private var wifiServer = WiFiTransferServer()

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(store)
                .environmentObject(wifiServer)
                .preferredColorScheme(.dark)
        }
    }
}
