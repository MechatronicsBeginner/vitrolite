import SwiftUI
import WidgetKit

@main
struct VitroliteApp: App {
    init() {
        LineAlerts.shared.start()
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "tryRide") { Task { await RideCompanion.tryOut() } }
        if UserDefaults.standard.bool(forKey: "tryAlerts") { Task { await LineAlerts.shared.tryOut() } }
        #endif
    }

    var body: some Scene {
        WindowGroup { LaunchView() }
            .backgroundTask(.appRefresh(LineAlerts.task)) { await LineAlerts.shared.check() }
    }
}

/// Reads the bundled station and stop data, then hands over to the app.
struct LaunchView: View {
    @State private var model: AppModel?
    @State private var failure: String?
    /// The station of a tapped widget. The tap can start the app, and then it arrives before there is a map to show it on.
    @State private var tapped: String?

    var body: some View {
        ZStack { content }
            .onOpenURL { if $0 == RideAttributes.link { model?.openRide() }; tapped = BoardChoice.station(in: $0); showTapped() }
            .onChange(of: Handoff.shared.wanted) { if let model { Handoff.shared.open(in: model) } }
    }

    private func showTapped() {
        guard let model, let station = tapped else { return }
        tapped = nil
        if model.network.stations[station] != nil { model.showOnMap(.station(station)) }
    }

    @ViewBuilder private var content: some View {
        if let model {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "widgets") { WidgetGallery() } else if UserDefaults.standard.bool(forKey: "answers") { AnswerGallery() } else { RootView().environment(model) }
            #else
            RootView().environment(model)
            #endif
        } else {
            // Plain, like the system launch screen before it, so nothing flashes on the way in.
            ZStack {
                Color(uiColor: .systemBackground).ignoresSafeArea()
                if let failure {
                    ContentUnavailableView("Vitrolite Could Not Start", systemImage: "exclamationmark.triangle", description: Text(failure))
                }
            }
            .task {
                do { let loaded = try await AppModel.load(); model = loaded; showTapped(); Handoff.shared.open(in: loaded) } catch { failure = error.localizedDescription }
            }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            MapScreen()
                .tabItem { Label("Map", systemImage: "map") }
                .tag(AppTab.map)
            NavigationStack { ArrivalsScreen() }
                .hardEdgeAboveTabBar()
                .tabItem { Label("Arrivals", systemImage: "clock") }
                .tag(AppTab.arrivals)
            NavigationStack { PlanScreen() }
                .hardEdgeAboveTabBar()
                .tabItem { Label("Plan", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
                .tag(AppTab.plan)
            NavigationStack { ExploreScreen() }
                .hardEdgeAboveTabBar()
                .tabItem { Label("Explore", systemImage: "mappin.and.ellipse") }
                .tag(AppTab.explore)
            NavigationStack { SavedScreen() }
                .hardEdgeAboveTabBar()
                .tabItem { Label("Saved", systemImage: "star") }
                .badge(model.unseenLineAlerts.count)
                .tag(AppTab.saved)
        }
        // Live feeds run only while the app is on screen.
        .task(id: scenePhase) {
            // Free while the app is on screen: iOS only counts the refreshes a widget asks for by itself.
            if scenePhase == .active { WidgetCenter.shared.reloadAllTimelines(); await model.runFeeds() }
        }
        .onChange(of: scenePhase) {
            if scenePhase != .active { model.companion.leaveNewest() }
            if scenePhase == .background { model.lineAlerts.schedule() }
        }
    }
}
