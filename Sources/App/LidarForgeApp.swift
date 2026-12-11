import SwiftUI

@main
struct LidarForgeApp: App {
    @StateObject private var store = ScanStore()
    @StateObject private var wifiServer = WiFiTransferServer()

    private var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    init() {
        if !isRunningUnitTests {
            let memText = AppLogger.freeMemoryMB().map { "\($0) MB libres" } ?? "N/A"
            AppLogger.log("App", "LidarForge iniciado (\(memText))")
        }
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
