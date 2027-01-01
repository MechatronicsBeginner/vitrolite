import SwiftUI

struct ExploreScreen: View {
    @Environment(AppModel.self) private var model
    @State private var kind: Place.Kind?

    var body: some View {
        let time = Place.Time.now(), places = Place.all.filter { kind == nil || $0.kind == kind }
        List {
            Picker("Kind", selection: $kind) {
                Text("All").tag(Place.Kind?.none)
                ForEach(Place.Kind.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)
            section("Good for \(time.phrase)", places.filter { $0.times.contains(time) })
            section("Another Time", places.filter { !$0.times.contains(time) })
        }
        .listStyle(.plain)
        .navigationTitle("Explore by Train")
    }

    @ViewBuilder private func section(_ title: String, _ places: [Place]) -> some View {
        if !places.isEmpty {
            Section(title) {
                ForEach(places) { place in
                    SplitRow(alignment: .top) {
                        if let line = model.network.lines(at: place.station).first { LineBullet(line) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(place.name).font(.headline)
                            Text("\(place.station) station").font(.subheadline.weight(.semibold))
                            Text(place.blurb).font(.subheadline).foregroundStyle(.secondary)
                        }
                    } trailing: {
                        Button("Go") { model.plan(to: place.station) }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("Plan a trip to \(place.name)")
                    }
                }
            }
        }
    }
}
