import SwiftUI
import WidgetKit

@main
struct VitroliteApp: App {
    init() {
        LineAlerts.shared.start()
        #if DEBUG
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

    var body: some View {
        if let model {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "widgets") { WidgetGallery() } else { RootView().environment(model) }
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
                do { model = try await AppModel.load() } catch { failure = error.localizedDescription }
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
                .tabItem { Label("Arrivals", systemImage: "clock") }
                .tag(AppTab.arrivals)
            NavigationStack { PlanScreen() }
                .tabItem { Label("Plan", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
                .tag(AppTab.plan)
            NavigationStack { ExploreScreen() }
                .tabItem { Label("Explore", systemImage: "mappin.and.ellipse") }
                .tag(AppTab.explore)
            NavigationStack { SavedScreen() }
                .tabItem { Label("Saved", systemImage: "star") }
                .badge(model.unseenLineAlerts.count)
                .tag(AppTab.saved)
        }
        // Live feeds run only while the app is on screen.
        .task(id: scenePhase) {
            // Free while the app is on screen: iOS only counts the refreshes a widget asks for by itself.
            if scenePhase == .active { WidgetCenter.shared.reloadAllTimelines(); await model.runFeeds() }
        }
        // A tap on the widget.
        .onOpenURL { url in
            if let station = BoardChoice.station(in: url), model.network.stations[station] != nil { model.showOnMap(.station(station)) }
        }
        .onChange(of: scenePhase) { if scenePhase == .background { model.lineAlerts.schedule() } }
    }
}
