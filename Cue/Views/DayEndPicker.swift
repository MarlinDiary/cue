import SwiftData
import SwiftUI

/// When a day of review ends (`DayEnd`): a row in Settings, on the phone and the Mac.
struct DayEndPicker: View {
    @Environment(\.modelContext) private var context

    var body: some View {
        Picker("Day Ends", selection: Binding { DayEnd.shared.hour } set: { hour in
            DayEnd.shared.pick(hour)
            ReviewHistory.forgetDaysAhead(in: context)
        }) {
            ForEach(Array(DayEnd.hours), id: \.self) { Text(Self.name(of: $0)).tag($0) }
        }
    }

    /// The hour as the device shows times.
    private static func name(of hour: Int) -> String {
        guard hour > 0 else { return String(localized: "Midnight") }
        return Date(timeIntervalSinceReferenceDate: Double(hour) * 3_600)
            .formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: .gmt))
    }
}
