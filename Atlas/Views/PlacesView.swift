import SwiftUI

/// Search for a place anywhere in the world, and manage the places you follow.
struct PlacesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [Place] = []
    @State private var searching = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section {
                        if searching && results.isEmpty {
                            HStack { ProgressView(); Text("Searching").foregroundStyle(Theme.inkSoft) }
                        } else if failed {
                            Text("Search isn't reachable right now. Check your connection.").foregroundStyle(Theme.inkSoft)
                        } else if results.isEmpty {
                            Text("No places called \u{201C}\(query)\u{201D}. Try another spelling or a nearby city.").foregroundStyle(Theme.inkSoft)
                        }
                        ForEach(results) { place in
                            Button {
                                model.add(place)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(place.name).font(.serifScaled(18)).foregroundStyle(Theme.ink)
                                    if let r = place.region { Text(r).font(.ui(13)).foregroundStyle(Theme.inkSoft) }
                                }
                            }
                        }
                    }
                }
                Section("Your places") {
                    if let current = model.current {
                        HStack {
                            Text(current.name).font(.serifScaled(18))
                            Spacer()
                            Label("My location", systemImage: "location.fill").labelStyle(SmallIconLabel())
                                .font(.ui(12)).foregroundStyle(Theme.inkSoft)
                        }
                    }
                    ForEach(model.saved) { place in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(place.name).font(.serifScaled(18))
                            if let r = place.region { Text(r).font(.ui(13)).foregroundStyle(Theme.inkSoft) }
                        }
                    }
                    .onDelete { model.remove(atOffsets: $0) }
                    .onMove { model.move(fromOffsets: $0, toOffset: $1) }
                    if model.saved.isEmpty {
                        Text("Search above to add cities you want to follow.").font(.ui(14)).foregroundStyle(Theme.inkSoft)
                    }
                }
                if query.isEmpty { SettingsSection() }
            }
            .navigationTitle("Places")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search for a city")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task(id: query) {
                let q = query.trimmingCharacters(in: .whitespaces)
                guard q.count >= 2 else { results = []; return }
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                searching = true; failed = false
                do { results = try await OpenMeteo.search(q) } catch { if !Task.isCancelled { failed = true; results = [] } }
                searching = false
            }
        }
    }
}

/// Units and globe options, at the foot of the places list.
private struct SettingsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Section {
            Picker("Temperature", selection: $model.units.temperature) {
                ForEach(Units.Temperature.allCases) { Text($0.title).tag($0) }
            }
            Picker("Wind", selection: $model.units.wind) {
                ForEach(Units.Wind.allCases) { Text($0.title).tag($0) }
            }
            Picker("Rain", selection: $model.units.rain) {
                ForEach(Units.Rain.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Show night on the globe", isOn: $model.showNight)
        } header: {
            Text("Settings")
        } footer: {
            Text("Forecasts by Open-Meteo. Clouds and rain from NASA GIBS and EUMETSAT. Maps from Natural Earth, relief from Mapzen terrain tiles, place names from GeoNames, street map by Apple Maps.")
                .font(.ui(12))
        }
        .font(.ui(16))
    }
}
