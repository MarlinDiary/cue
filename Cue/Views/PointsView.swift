import StoreKit
import SwiftUI

/// The account's points and the packs that buy more: a section of Settings, and a sheet of its own when a word or a
/// question needs more points than are left. A pack's name and price are the App Store's.
struct PointsSection: View {
    /// "Points" over the section: in Settings, not in the sheet that is titled so.
    var titled = true
    @State private var points = Points.shared
    @State private var store = PointStore.shared

    var body: some View {
        Section {
            LabeledContent("Balance") {
                Text(points.balance.map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) points" } ?? "—")
                    .monospacedDigit()
            }
            ForEach(PointStore.products, id: \.self) { id in
                ProductView(id: id)
                    .productViewStyle(.compact)
                    // The style’s own capsule has the row’s very colour in the dark, and the price didn’t look like a
                    // button.
                    .buttonStyle(.bordered)
            }
        } header: {
            if titled { Text("Points") }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("A new word takes about 1 point, or 0.2 if someone has added it before. A question takes about 0.3, and more with many words on your wall. Points don’t expire.")
                if let notice = store.notice { Text(notice) }
            }
        }
        .task { await points.refresh() }
        .alert("Points Not Added Yet", isPresented: Binding { store.delay != nil } set: { if !$0 { store.delay = nil } },
               presenting: store.delay) { _ in
        } message: { delay in
            Text(delay)
        }
    }
}

/// Deletes the account the points are kept in (`Points.deleteAccount`), once the server has told of it.
struct DeleteAccountSection: View {
    @State private var points = Points.shared
    @State private var confirming = false
    @State private var deleting = false
    @State private var failure: String?

    var body: some View {
        if points.balance != nil {
            Section {
                Button("Delete Points Account", role: .destructive) { confirming = true }
                    .disabled(deleting)
                    .confirmationDialog("Delete Points Account?", isPresented: $confirming) {
                        Button("Delete Points Account", role: .destructive, action: delete)
                    } message: {
                        Text("Any points left are lost. Your words stay.")
                    }
                    .alert("Couldn’t Delete the Account", isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } },
                           presenting: failure) { _ in
                    } message: { failure in
                        Text(failure)
                    }
            }
        }
    }

    private func delete() {
        deleting = true
        let gone = ContinuousClock.now + .milliseconds(700)
        Task {
            do {
                try await points.deleteAccount()
            } catch {
                // Not before the question has gone: told while it is still going, it never comes.
                try? await Task.sleep(until: gone)
                failure = error.localizedDescription
            }
            deleting = false
        }
    }
}

/// Purchases made from the points packs: tied to the account (`CueAccount`), and sent to Cue's server to be credited.
struct PointPurchases: ViewModifier {
    func body(content: Content) -> some View {
        content
            .inAppPurchaseOptions { _ in [.appAccountToken(CueAccount.id)] }
            .onInAppPurchaseCompletion { _, result in
                if case .success(.success(let verification)) = result {
                    await PointStore.shared.bought(verification)
                }
            }
    }
}

/// The points and the packs, on their own, for a word or a question that needs more points than are left.
struct PointsSheet: View {
    /// What waited for points goes on, as the sheet closes with more of them than it opened with. It stayed in the field,
    /// to be sent again by hand after paying for it (found 2026-12-26).
    var onMore: () -> Void = {}
    @State private var had = Points.shared.balance ?? 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form { PointsSection(titled: false) }
                .modifier(PointPurchases())
                .navigationTitle("Points")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .closing) {
                        Button(role: .close) { dismiss() }
                    }
                }
        }
        .onDisappear {
            if let balance = Points.shared.balance, balance > had { onMore() }
        }
    }
}

/// Asked once, before anything the user adds or asks goes to AI: what is sent, and to whom (App Review 5.1.2(i)).
struct AIConsentView: View {
    /// What waited for it goes on.
    var onAgree: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Image(.ask)
                        .font(.system(size: 40))
                        .foregroundStyle(.secondary)
                    Text("Cue Uses AI")
                        .font(.title.bold())
                    Text("Cue writes each word’s entry and draws its picture, reads words aloud, writes down what you say and answers your questions with OpenAI’s models.")
                    Text(AIAccess.takesOwnKey
                         ? "To do that, what you add, ask or say is sent to OpenAI, with the words on your wall when you ask about them: through Cue’s server when you use points, or straight from this device with your own OpenAI key. OpenAI doesn’t use it to train its models."
                         : "To do that, what you add, ask or say is sent to OpenAI through Cue’s server, with the words on your wall when you ask about them. OpenAI doesn’t use it to train its models.")
                    Text("Cue’s server keeps each word’s entry and picture, to give to the next person who adds the same word, but not who added it or what you asked.")
                        .foregroundStyle(.secondary)
                }
                .padding(24)
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: agree) {
                    Text("Agree and Continue")
                        .frame(maxWidth: .infinity)
                        // The system’s white would be lost on the accent colour, which is white in the dark.
                        .foregroundStyle(Color(.systemBackground))
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
            }
            .toolbar {
                ToolbarItem(placement: .closing) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
    }

    /// The points account is opened with it, and what waited goes on once the server has told what is in it, the free
    /// points too.
    private func agree() {
        AIConsent.give()
        if AIAccess.mode == .points { CueAccount.open() }
        dismiss()
        Task {
            await Points.shared.refresh()
            onAgree()
        }
    }
}

/// The sheet for what stands between the user and AI (`AIGate`): agreeing to it, points, or a key.
struct AIGateSheet: View {
    var gate: AIGate
    /// What waited goes on, once AI is agreed to or there are more points.
    var goOn: () -> Void = {}

    var body: some View {
        switch gate {
        case .consent: AIConsentView(onAgree: goOn)
        case .points: PointsSheet(onMore: goOn)
        case .key: SettingsView()
        }
    }
}

extension ToolbarItemPlacement {
    /// Where a sheet's ✕ goes: the top left on the phone, the Mac's cancel place there.
    static var closing: ToolbarItemPlacement {
        #if os(iOS)
        .topBarLeading
        #else
        .cancellationAction
        #endif
    }

    /// Where a sheet's ✓ goes: the top right on the phone, the Mac's confirm place there.
    static var confirming: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .confirmationAction
        #endif
    }
}
