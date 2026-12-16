import Carbon.HIToolbox
import SwiftUI

/// Settings (⌘,): how the wall's cards are ordered, the daily goal, the shortcut that looks a word up from any app, and
/// how the app reaches AI: with points, the same account as the phone's (`CueAccount`, kept in the user's iCloud
/// Keychain), or with the user's own OpenAI API key.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var key = APIKeyStore.openAIKey ?? ""
    @State private var access = AIAccess.mode
    @AppStorage(WallOrder.storageKey) private var order: WallOrder = .newest
    @AppStorage(Recall.goalKey) private var goal = Recall.defaultGoal

    var body: some View {
        Form {
            Section {
                Picker("Sort Cards", selection: $order) {
                    ForEach(WallOrder.allCases) { Text($0.title).tag($0) }
                }
                Stepper(value: $goal, in: 5...200, step: 5) {
                    LabeledContent("Daily Goal") {
                        Text("\(goal) words").monospacedDigit()
                    }
                }
            }
            Section {
                LabeledContent("Look Up a Word") {
                    ShortcutRecorder()
                }
            } footer: {
                Text("Press it in any app, and type: a word’s meaning shows as you type it, and Return adds it to the wall.")
            }
            Section {
                Picker("AI", selection: $access) {
                    Text("Points").tag(AIAccess.Mode.points)
                    Text("My OpenAI Key").tag(AIAccess.Mode.ownKey)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(access == .points
                     ? "Cue’s server writes, draws and answers for you, paid for with points."
                     : "This Mac asks OpenAI directly, billed to your own OpenAI account.")
            }
            if access == .points {
                PointsSection()
            } else {
                Section {
                    SecureField("OpenAI API Key", text: $key, prompt: Text("sk-…"))
                        .autocorrectionDisabled()
                } footer: {
                    Text("It’s kept in your iCloud Keychain, so your other devices have it too, and only sent to OpenAI.")
                }
                if !key.isEmpty {
                    Section {
                        Button("Remove Key", role: .destructive) { key = "" }
                    }
                }
            }
            if Connector.shared.state != .off {
                Section {
                    LabeledContent("Claude Connector", value: Connector.shared.summary)
                } footer: {
                    Text("Claude can look through your words, add some, and check review and syncing, through Cue on this Mac while it’s on.")
                }
            }
        }
        .formStyle(.grouped)
        .modifier(PointPurchases())
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: key) { APIKeyStore.setOpenAIKey(key) }
        .onChange(of: access) { AIAccess.mode = access }
    }
}

/// The lookup's shortcut (`Lookup`): clicked, it waits for the new one to be pressed; Escape keeps the old one.
private struct ShortcutRecorder: View {
    private let lookup = Lookup.shared
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 4) {
            if lookup.shortcut != nil, !lookup.recording {
                Button("Remove Shortcut", systemImage: "xmark.circle.fill") { lookup.shortcut = nil }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Remove the shortcut")
            }
            Button {
                if lookup.recording { stop() } else { start() }
            } label: {
                Text(lookup.recording ? "Press a Shortcut…" : lookup.shortcut?.shown ?? "Record Shortcut")
                    .monospacedDigit()
                    .frame(minWidth: 120)
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        lookup.recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stop()
            } else if let shortcut = Shortcut(event) {
                lookup.shortcut = shortcut
                stop()
            } else {
                // A key alone, or with ⇧ only, would take that typing from every app.
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        lookup.recording = false
    }
}
