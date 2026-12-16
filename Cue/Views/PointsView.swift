import StoreKit
import SwiftUI

/// The account's points and the packs that buy more: a section of Settings, and a sheet of its own when a word or a
/// question needs more points than are left. A pack's name and price are the App Store's. TestFlight sells nothing: it
/// gives each tester their points (`PointStore.testFlight`), and says so.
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
            if !store.testFlight {
                ForEach(PointStore.products, id: \.self) { id in
                    ProductView(id: id)
                        .productViewStyle(.compact)
                }
            }
        } header: {
            if titled { Text("Points") }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("A new word takes about 1 point, a question 0.3 to 0.5, and a word someone has already added 0.2. Points don’t expire.")
                if store.testFlight, let test = points.testPoints {
                    Text("TestFlight gives each tester \(test.limit) points. When they run out, you can use your own OpenAI key instead.")
                }
            }
        }
        .task { await points.refresh() }
        .alert(store.shortfall.map(Self.title) ?? "", isPresented: told, presenting: store.shortfall) { _ in
        } message: { shortfall in
            Text(Self.message(shortfall))
        }
    }

    private var told: Binding<Bool> {
        Binding { store.shortfall != nil } set: { if !$0 { store.shortfall = nil } }
    }

    private static func title(_ shortfall: PointStore.Shortfall) -> String {
        shortfall.credited == 0 ? String(localized: "No Test Points Left")
            : String(localized: "\(shortfall.credited) Points Added")
    }

    private static func message(_ shortfall: PointStore.Shortfall) -> String {
        shortfall.credited == 0
            ? String(localized: "In TestFlight, buying points is free, up to \(shortfall.limit) for each tester, and you’ve had them all. To keep going, you can use your own OpenAI key instead.")
            : String(localized: "In TestFlight, buying points is free, up to \(shortfall.limit) for each tester: this pack gave the last \(shortfall.credited).")
    }
}

/// Purchases made from the points packs: tied to the account (`CueAccount`), and sent to Cue's server to be credited.
struct PointPurchases: ViewModifier {
    func body(content: Content) -> some View {
        content
            .inAppPurchaseOptions { _ in [.appAccountToken(CueAccount.id)] }
            .onInAppPurchaseCompletion { _, result in
                if case .success(.success(let verification)) = result {
                    await PointStore.shared.deliver(verification)
                }
            }
    }
}

/// The points and the packs, on their own, for a word or a question that needs more points than are left.
struct PointsSheet: View {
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
    }
}

/// Asked once, before anything the user adds or asks goes to AI: what is sent, and to whom (App Review 5.1.2(i)).
struct AIConsentView: View {
    var onAgree: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: "sparkle")
                        .font(.system(size: 40))
                        .foregroundStyle(.secondary)
                    Text("Cue Uses AI")
                        .font(.title.bold())
                    Text("Cue writes each word’s entry and draws its picture, reads words aloud, writes down what you say and answers your questions with OpenAI’s models.")
                    Text("To do that, what you add, ask or say is sent to OpenAI, with the words on your wall when you ask about them: through Cue’s server when you use points, or straight from this device with your own OpenAI key. OpenAI doesn’t use it to train its models.")
                    Text("Cue’s server keeps each word’s entry and picture, to give to the next person who adds the same word, but not who added it or what you asked.")
                        .foregroundStyle(.secondary)
                }
                .padding(24)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    AIConsent.give()
                    dismiss()
                    onAgree()
                } label: {
                    Text("Agree and Continue")
                        .frame(maxWidth: .infinity)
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
}

/// The sheet for what stands between the user and AI (`AIGate`): agreeing to it, points, or a key.
struct AIGateSheet: View {
    var gate: AIGate
    var onAgree: () -> Void = {}

    var body: some View {
        switch gate {
        case .consent: AIConsentView(onAgree: onAgree)
        case .points: PointsSheet()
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
