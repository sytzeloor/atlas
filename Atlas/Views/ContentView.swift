import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var detent: PresentationDetent = ContentView.collapsed

    static let collapsed = PresentationDetent.height(268)
    static let expanded = PresentationDetent.fraction(0.86)

    var body: some View {
        layout
            .onChange(of: colorScheme, initial: true) { model.setAppearance(dark: colorScheme == .dark) }
            .onChange(of: scenePhase) { old, new in if new == .active && old != .active { model.becameActive() } }
            // A light tick when the layer or the place changes, the feel of a dial clicking over.
            .sensoryFeedback(.selection, trigger: model.layer)
            .sensoryFeedback(.selection, trigger: model.selectedID)
    }

    @ViewBuilder private var layout: some View {
        if sizeClass == .regular {
            GeometryReader { geo in
                if geo.size.width > geo.size.height {
                    // iPad landscape: globe on the left, forecast always open on the right.
                    HStack(spacing: 0) {
                        GlobeScreen(bottomInset: 0)
                        ForecastPanel()
                            .frame(width: 400)
                            .background(Theme.paper)
                            .overlay(alignment: .leading) { Rectangle().fill(Theme.rule).frame(width: 1) }
                    }
                    .background(Theme.mist)
                } else {
                    // iPad portrait: full-width globe with a forecast drawer, like iPhone.
                    ForecastDrawerLayout(height: geo.size.height)
                }
            }
        } else {
            GlobeScreen(bottomInset: 250)
                .sheet(isPresented: .constant(true)) {
                    ForecastPanel()
                        .presentationDetents([Self.collapsed, Self.expanded], selection: $detent)
                        .presentationBackgroundInteraction(.enabled(upThrough: Self.collapsed))
                        .presentationBackground(Theme.paper)
                        .presentationCornerRadius(30)
                        .presentationDragIndicator(.visible)
                        .interactiveDismissDisabled()
                }
        }
    }
}

/// iPad sheets in regular width ignore detents, so the portrait drawer is drawn by hand.
private struct ForecastDrawerLayout: View {
    let height: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @State private var expanded = false
    @GestureState private var drag: CGFloat = 0

    private static let collapsedHeight: CGFloat = 330
    private var expandedHeight: CGFloat { (height * 0.8).rounded() }

    private var drawerHeight: CGFloat {
        let base = expanded ? expandedHeight : Self.collapsedHeight
        return min(max(base - drag, Self.collapsedHeight - 40), expandedHeight + 40)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            GlobeScreen(bottomInset: Self.collapsedHeight - 10)
            VStack(spacing: 0) {
                handle
                ForecastPanel()
            }
            .frame(height: drawerHeight, alignment: .top)
            .frame(maxWidth: .infinity)
            .background(
                UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30)
                    .fill(Theme.paper)
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.08), radius: 18, y: -2)
                    .ignoresSafeArea(edges: .bottom)
            )
        }
        .ignoresSafeArea(.keyboard)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: expanded)
    }

    private var handle: some View {
        Capsule()
            .fill(Theme.rule)
            .frame(width: 40, height: 5)
            .frame(maxWidth: .infinity, minHeight: 22)
            .contentShape(Rectangle())
            .onTapGesture { expanded.toggle() }
            .gesture(
                DragGesture(minimumDistance: 4)
                    .updating($drag) { v, state, _ in state = v.translation.height }
                    .onEnded { v in
                        let projected = v.predictedEndTranslation.height
                        if projected < -60 { expanded = true } else if projected > 60 { expanded = false }
                    }
            )
            .accessibilityLabel(expanded ? "Collapse forecast" : "Expand forecast")
            .accessibilityAddTraits(.isButton)
    }
}
