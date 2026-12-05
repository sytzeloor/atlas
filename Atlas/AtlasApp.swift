import SwiftUI

@main
struct AtlasApp: App {
    @State private var model = AppModel(shared: SharedStore.defaults)

    /// Unit tests run inside the app; keep it from fetching and asking for location meanwhile.
    static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    init() {
        // Terrain tiles, map snapshots' sources and satellite pictures are asked for again as the globe moves;
        // a roomier cache than the default few megabytes lets HTTP caching answer more of them.
        URLCache.shared = URLCache(memoryCapacity: 24 << 20, diskCapacity: 200 << 20)
    }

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
