import AppIntents
import SwiftUI
import WidgetKit

@main
struct VitroliteWidgets: WidgetBundle {
    var body: some Widget {
        NextTrainsWidget()
        RideLiveActivity()
    }
}

struct NextTrainsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "NextTrains", intent: NextTrainsIntent.self, provider: NextTrainsProvider()) { entry in
            NextTrainsView(entry: entry)
        }
        .configurationDisplayName("Next Trains")
        .description("See when the next subway and LRT trains leave your station.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

/// The widget's own settings.
struct NextTrainsIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Choose Station"
    static var description = IntentDescription("Chooses the station, and the direction, whose trains are shown.")

    @Parameter(title: "Station") var place: PlaceEntity?
    @Parameter(title: "Colour-Blind Safe", default: false) var safeColours: Bool

    var choice: BoardChoice { place.flatMap { BoardChoice(id: $0.id, in: $0.network) } ?? PlaceEntity.usual }
}

struct PlaceEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Station"
    static var defaultQuery = PlaceQuery()
    static let usual = BoardChoice(station: "Union")

    // One per line: Apple's intents tool stops at "let a: A, b: B".
    let choice: BoardChoice
    let network: TransitNetwork
    var id: String { choice.id }
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(choice.station)", subtitle: "\(choice.detail(in: network))")
    }
}

struct PlaceQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [PlaceEntity] {
        let network = try Loading.shared.get().network
        return identifiers.compactMap { BoardChoice(id: $0, in: network) }.map { PlaceEntity(choice: $0, network: network) }
    }
    func entities(matching string: String) async throws -> [PlaceEntity] { try places(string) }
    func suggestedEntities() async throws -> [PlaceEntity] { try places("") }
    func defaultResult() async -> PlaceEntity? { (try? Loading.shared.get()).map { PlaceEntity(choice: PlaceEntity.usual, network: $0.network) } }

    private func places(_ text: String) throws -> [PlaceEntity] {
        let network = try Loading.shared.get().network
        return network.search(text).flatMap { BoardChoice.all(at: $0, in: network) }.map { PlaceEntity(choice: $0, network: network) }
    }
}

/// Reads the bundled files once for as long as iOS keeps the widget running.
enum Loading { static let shared = Result { try BoardLoader(bundle: .main) } }

struct NextTrainsEntry: TimelineEntry {
    let date: Date
    /// Nil only if the widget's own files are missing.
    let board: StationBoard?
    var palette = LinePalette.standard
}

struct NextTrainsProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> NextTrainsEntry {
        let now = Date()
        return NextTrainsEntry(date: now, board: (try? Loading.shared.get()).map { .loading(PlaceEntity.usual, in: $0.network, at: now) })
    }

    /// Also what the widget gallery shows: real times, never made-up ones.
    func snapshot(for intent: NextTrainsIntent, in context: Context) async -> NextTrainsEntry {
        await entries(intent).entries[0]
    }

    func timeline(for intent: NextTrainsIntent, in context: Context) async -> Timeline<NextTrainsEntry> {
        let (entries, next) = await entries(intent)
        return Timeline(entries: entries, policy: .after(next))
    }

    private func entries(_ intent: NextTrainsIntent) async -> (entries: [NextTrainsEntry], next: Date) {
        guard let loader = try? Loading.shared.get() else {
            return ([NextTrainsEntry(date: Date(), board: nil)], Date().addingTimeInterval(3600))
        }
        let (boards, next) = await loader.timeline(intent.choice)
        return (boards.map { NextTrainsEntry(date: $0.date, board: $0, palette: intent.safeColours ? .safe : .standard) }, next)
    }
}

struct NextTrainsView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode
    let entry: NextTrainsEntry

    private var size: BoardSize {
        switch family {
        case .systemSmall: .small
        case .accessoryRectangular: .lockScreen
        case .accessoryInline: .inline
        default: .medium
        }
    }

    var body: some View {
        Group {
            if let board = entry.board {
                BoardView(board: board, size: size, palette: entry.palette, inColour: mode == .fullColor)
            } else {
                Text("Open Vitrolite")
            }
        }
        .widgetURL(entry.board?.choice.link)
        .containerBackground(for: .widget) { Color(uiColor: .systemBackground) }
    }
}
