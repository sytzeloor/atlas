import SwiftUI

/// Keyboard shortcuts for iPad (and the menu bar): switch layers, zoom, play back, and step through places.
/// Hold ⌘ to see them listed.
struct GlobeCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandMenu("Globe") {
            ForEach(Array(GlobeLayer.allCases.enumerated()), id: \.element) { i, layer in
                Button(layer.title) { model.layer = layer }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
            }
            Divider()
            Button("Zoom In") { model.globe.zoom(by: 1 / 2.6) }
                .keyboardShortcut("=", modifiers: .command)
            Button("Zoom Out") { model.globe.zoom(by: 2.6) }
                .keyboardShortcut("-", modifiers: .command)
            Button("Whole Globe") { model.globe.zoomOut() }
                .keyboardShortcut("0", modifiers: .command)
            Divider()
            Button(model.lapsePlaying ? "Pause" : "Play Recent Hours") {
                model.lapsePlaying ? model.pauseLapse() : model.playLapse()
            }
            .keyboardShortcut("p", modifiers: .command)
            .disabled(!TimeLapse.supports(model.layer))
            Button("Back to Now") { model.stopLapse() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(model.lapse == nil && model.lapseLoading == nil)
        }
        CommandMenu("Places") {
            Button("Previous Place") { model.selectAdjacent(-1) }
                .keyboardShortcut("[", modifiers: .command)
            Button("Next Place") { model.selectAdjacent(1) }
                .keyboardShortcut("]", modifiers: .command)
            Divider()
            Button("Refresh") { model.refreshSelected() }
                .keyboardShortcut("r", modifiers: .command)
        }
        CommandGroup(replacing: .newItem) {
            Button("Add a Place…") { model.showPlaces = true }
                .keyboardShortcut("n", modifiers: .command)
        }
    }
}
