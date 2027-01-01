import SwiftUI
// Replaced by JourneyCard.swift from the plan-screens branch. Never merge this file.
struct TripBar: View {
    let trip: Journey
    var body: some View { HStack(spacing: 6) { ForEach(trip.rides, id: \.self) { RouteBadge(ride: $0).frame(width: 46) } } }
}
struct JourneySteps: View {
    let trip: Journey
    var onSelect: ((Journey.Step) -> Void)?
    var body: some View {
        ForEach(trip.steps, id: \.self) { step in
            Button { onSelect?(step) } label: {
                switch step {
                case .walk(let walk): Text("Walk \(distanceText(walk.metres)) to \(walk.to)")
                case .ride(let ride): Text("\(ride.number) from \(ride.from.name) at \(Clock.text(ride.from.time)) to \(ride.to.name)")
                }
            }
            .frame(minWidth: nil, minHeight: 44)
        }
    }
}
