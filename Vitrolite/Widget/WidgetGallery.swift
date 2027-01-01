#if DEBUG
import SwiftUI

/// "-widgets YES" draws the widget at its real sizes with live times, for the automatic build's pictures: a simulator's Home
/// Screen cannot be given a widget from the command line. "-widgetCase" picks the situation.
struct WidgetGallery: View {
    @Environment(\.colorScheme) private var scheme
    @State private var boards: [String: StationBoard] = [:]
    private let situation = UserDefaults.standard.string(forKey: "widgetCase") ?? "live"

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if situation == "ride" { rides }
                HStack(spacing: 12) { home("Union", .small); home("St George", .small) }
                HStack(spacing: 12) { home("Union|1:0", .small); home("Kipling", .small, inColour: false) }
                home("St George", .medium)
                home("Finch West", .medium)
                HStack(spacing: 12) { lock("Union"); lock("St George") }
                HStack(spacing: 12) { lock("Union|1:0"); lock("Kipling") }
                if let board = boards["Union|1:0"] { BoardView(board: board, size: .inline).font(.footnote) }
            }
            .padding(8)
        }
        .background { Color.gray.opacity(0.4).ignoresSafeArea() }
        .task {
            guard let loader = try? BoardLoader(bundle: .main) else { return }
            for id in ["Union", "St George", "Union|1:0", "Kipling", "Finch West"] {
                guard let choice = BoardChoice(id: id, in: loader.network) else { continue }
                let timeline = await loader.timeline(choice).boards
                boards[id] = switch situation {
                case "scheduled", "closed":
                    // The timetable alone, at a busy and at a quiet moment.
                    StationBoard.timeline(choice, in: loader.network, answers: [:], stopped: [], onBackup: false, timetable: await loader.timetable(),
                                          now: ISO8601DateFormatter().date(from: situation == "closed" ? "2027-01-05T03:00:00-05:00" : "2027-01-05T08:30:00-05:00")!).boards.first
                case "expired": timeline.last
                case "loading": StationBoard.loading(choice, in: loader.network, at: Date())
                default: timeline.first
                }
            }
        }
    }

    /// The Lock Screen of the trip that "-startRide YES" left behind: before and on each ride, as the app leaves it and as iOS changes it.
    @ViewBuilder private var rides: some View {
        let ride: RideAlong? = Store.load("ride")
        if let ride {
            ForEach(Array(ride.legs.indices), id: \.self) { k in
                ForEach([ride.legs[k].times[0] - 30, ride.legs[k].times[0] + 30], id: \.self) { time in
                    if let glance = ride.glance(at: time) {
                        ForEach([false, true], id: \.self) { stale in
                            RideLockScreen(glance: glance, stale: stale)
                                .frame(width: 408).background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 24))
                        }
                    }
                }
            }
        }
    }

    /// Sizes of the iPhone 16 Pro Max.
    @ViewBuilder private func home(_ id: String, _ size: BoardSize, inColour: Bool = true) -> some View {
        if let board = boards[id] {
            BoardView(board: board, size: size, inColour: inColour).padding(16)
                .frame(width: size == .small ? 170 : 364, height: 170)
                .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 24))
        }
    }

    @ViewBuilder private func lock(_ id: String) -> some View {
        if let board = boards[id] { BoardView(board: board, size: .lockScreen, inColour: false).frame(width: 172, height: 76) }
    }
}
#endif
