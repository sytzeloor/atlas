import SwiftUI

@main
struct AtlasApp: App {
    @State private var model = AppModel(shared: SharedStore.defaults)

    /// Unit tests run inside the app; keep it from fetching and asking for location meanwhile.
    static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .tint(Theme.ink)
                .task { if !AtlasApp.isTesting { await model.start() } }
        }
        .commands { GlobeCommands(model: model) }
    }
}
