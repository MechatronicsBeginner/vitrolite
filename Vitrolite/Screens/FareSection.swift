import SwiftUI

/// What a TTC trip costs for each way to pay, under the planned trips.
struct FareSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Section {
            Picker("Rider", selection: $model.rider) { ForEach(Rider.allCases) { Text($0.label).tag($0) } }
            if model.rider == .child {
                Text("Children 12 and under ride free.")
            } else {
                ForEach(Payment.allCases, id: \.self) { payment in
                    LabeledContent(payment.label) { Text(TTCFare.text(TTCFare.cents(model.rider, payment))).monospacedDigit() }
                }
            }
            Link("Fares on ttc.ca", destination: TTCFare.source)
        } header: {
            Text("TTC Fare")
        } footer: {
            Text((model.rider == .child ? "" : "A card covers every TTC tap within two hours of the first. With cash, take a paper transfer: it covers one continuous trip. By card, TTC trips are free after 47 paid ones in a calendar month; the prices here do not count that. ")
                + "Prices are from ttc.ca, checked \(TTCFare.checked).")
        }
    }
}
