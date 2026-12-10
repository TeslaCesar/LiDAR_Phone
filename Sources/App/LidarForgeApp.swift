import SwiftUI

@main
struct LidarForgeApp: App {
    @StateObject private var store = ScanStore()
    @StateObject private var wifiServer = WiFiTransferServer()

    private var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    var body: some Scene {
        WindowGroup {
            if isRunningUnitTests {
                Text("LidarForge Test Host")
            } else {
                MainTabView()
                    .environmentObject(store)
                    .environmentObject(wifiServer)
                    .preferredColorScheme(.dark)
            }
        }
    }
}
