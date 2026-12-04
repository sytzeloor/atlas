import SwiftUI

@main
struct AtlasApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .tint(Theme.ink)
                .task { await model.start() }
        }
    }
}
