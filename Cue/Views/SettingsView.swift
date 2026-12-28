import SwiftUI

/// Settings, opened from the More menu on the wall: how the wall's cards are ordered, when a day of review ends, the app
/// icon, the points AI is paid for with, or the user's own OpenAI API key instead where it is taken
/// (`AIAccess.takesOwnKey`), and the app's pages on the web.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var access = AIAccess.mode
    @AppStorage(HomeView.Order.storageKey) private var order: HomeView.Order = .newest

    var body: some View {
        NavigationStack {
            Form {
                Section("Sort Cards") {
                    Picker("Sort Cards", selection: $order) {
                        ForEach(HomeView.Order.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section {
                    DayEndPicker()
                } footer: {
                    Text("Reviews before then count for the day before.")
                }
                AppIconRow()
                if AIAccess.takesOwnKey {
                    Section {
                        Picker("AI", selection: $access) {
                            Text("Points").tag(AIAccess.Mode.points)
                            Text("My OpenAI Key").tag(AIAccess.Mode.ownKey)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    } header: {
                        Text("AI")
                    } footer: {
                        Text(access == .points
                             ? "Cue’s server writes, draws and answers for you, paid for with points."
                             : "This device asks OpenAI directly, billed to your own OpenAI account.")
                    }
                }
                if access == .points {
                    PointsSection()
                    DeleteAccountSection()
                } else {
                    KeySection()
                }
                Section {
                    Link("Privacy Policy", destination: URL(string: "https://chenyeni.com/cue/privacy/")!)
                    Link("Support", destination: URL(string: "https://chenyeni.com/cue/")!)
                }
            }
            .modifier(PointPurchases())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { dismiss() }
                }
            }
            .onChange(of: access) { AIAccess.mode = access }
        }
    }
}
