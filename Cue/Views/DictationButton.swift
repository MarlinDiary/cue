import SwiftUI

/// The microphone at the end of a field: tapped, it listens (`Dictation`); tapped again, what was said is put in the
/// field, and the field told: the wall's takes the keyboard for it to be looked over, Ask AI's asks it at once. At the
/// field's end, where the system's search fields and Messages keep theirs (user, 2026-11-01, unsure whether it belonged
/// on the left: "是不是再放在左侧呀？…我也不太确定"); in Ask AI, where the send button stands once there is something to
/// send.
struct DictationButton: View {
    /// Which field it is, as `Dictation` knows the one listening.
    var owner: String
    @Binding var text: String
    var style: Style = .inGlass
    /// For the wall's field, which takes words rather than sentences (`Dictation.words`).
    var asWords = false
    /// Told once what was said is in the field.
    var onDictated: () -> Void = {}
    /// Told once a message or a sheet about it has gone.
    var onTold: () -> Void = {}
    @State private var dictation = Dictation.shared
    @State private var gate: AIGate?
    @State private var failure: DictationFailure?

    enum Style {
        /// In the field's glass, as its text is: the glass draws it in its own vibrant colour.
        case inGlass
        /// Over the glass, beside the send button it gives way to: black while it listens, as the send button is.
        case pill
    }

    /// How far beyond its 38 × 28 face a touch still presses it, as for the send button.
    private static let reach: CGFloat = 8

    var body: some View {
        let phase = dictation.owner == owner ? dictation.phase : .idle
        Button(action: tap) {
            DictationFace(phase: phase, style: style)
                .frame(width: 38, height: 28)
                .padding(Self.reach)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(.smooth(duration: 0.2), value: phase)
        .accessibilityLabel(phase == .recording ? "Stop Listening" : phase == .transcribing ? "Writing It Down" : "Dictate")
        .sensoryFeedback(.impact(weight: .light), trigger: phase) { _, now in now != .transcribing }
        .sheet(item: $gate, onDismiss: told) { gate in
            AIGateSheet(gate: gate)
        }
        .modifier(TellsFailure(failure: $failure, tryAgain: tryAgain, giveUp: {}))
        // Typing instead, before a word was said, is an end to listening.
        .onChange(of: text) {
            if !text.isEmpty, dictation.isListening(for: owner), !dictation.heard { dictation.cancel() }
        }
        .onChange(of: failure != nil || gate != nil) { _, telling in if telling { dictation.telling = owner } }
        .onChange(of: failure == nil) { _, gone in if gone { told() } }
        .onDisappear {
            if dictation.owner == owner { dictation.cancel() }
            if dictation.telling == owner { dictation.telling = nil }
        }
    }

    private func tap() {
        switch dictation.phase {
        case .idle:
            if let stop = AIGate.check(needing: Points.dictation) {
                // Given back to the field when the sheet goes, the keyboard would come up over it (`ChatView.hold`).
                #if os(iOS)
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                #endif
                gate = stop
                return
            }
            Task {
                do {
                    _ = try await dictation.start(for: owner) { put($0) }
                } catch {
                    failure = DictationFailure(error)
                }
            }
        case .recording where dictation.owner == owner:
            Task { put(await dictation.stop()) }
        case .recording:
            // Another field listening, out of sight behind this one: this one takes over.
            dictation.cancel()
            tap()
        case .transcribing:
            break
        }
    }

    /// The message or the sheet has gone: a sheet once it is off the screen, for the keyboard not to come up over it.
    private func told() {
        dictation.telling = nil
        onTold()
    }

    /// What was said last, tried again. Told no sooner than the message has gone: with no connection it can't be written
    /// out at once, and another message, told while the first was still going, never came.
    private func tryAgain() {
        let gone = ContinuousClock.now + .milliseconds(700)
        Task {
            let said = await dictation.retry(for: owner)
            try? await Task.sleep(until: gone)
            put(said)
        }
    }

    /// What was said, after what is already in the field.
    private func put(_ result: Result<String, Error>) {
        switch result {
        case .success(let written):
            let said = asWords ? Dictation.words(in: written) : written
            guard !said.isEmpty else { return }
            text += (text.isEmpty || text.last?.isWhitespace == true ? "" : " ") + said
            onDictated()
        case .failure(let error):
            guard !(error is CancellationError) else { return }
            failure = DictationFailure(error, kept: dictation.canRetry)
        }
    }
}

/// Why something couldn't be listened to, or written out.
struct DictationFailure: Identifiable {
    let id = UUID()
    let message: String
    let microphone: Bool
    /// Whether what was said is still there, to be written out again rather than said again.
    let kept: Bool

    init(_ error: Error, kept: Bool = false) {
        message = error.localizedDescription
        microphone = (error as? DictationError) == .microphoneOff
        self.kept = kept
    }
}

/// Says so, with the way to the microphone's setting, or to trying what was said once more.
struct TellsFailure: ViewModifier {
    @Binding var failure: DictationFailure?
    var tryAgain: () -> Void
    /// Told when what was kept isn't to be tried again.
    var giveUp: () -> Void = {}

    func body(content: Content) -> some View {
        content.alert(failure?.microphone == true ? "Microphone Off" : "Couldn’t Write That Down",
                      isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } },
                      presenting: failure) { failure in
            if failure.microphone {
                Button("Open Settings") {
                    #if os(iOS)
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    #else
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                        NSWorkspace.shared.open(url)
                    }
                    #endif
                }
                Button("Cancel", role: .cancel) {}
            } else if failure.kept {
                Button("Try Again", action: tryAgain)
                Button("Cancel", role: .cancel, action: giveUp)
            }
        } message: { failure in
            Text(failure.message)
        }
    }
}

/// The microphone, and the three bars it turns into (`VoiceBars`): listening, they rise with the voice, and aren't the
/// square that stops an answer, which they looked like when they were one (user, 2026-11-01: "点击发送的时候，它又会变成转录
/// 的状态…这太奇怪了"); as what was said is written out, the same bars draw in to dots lit one after another, where a
/// spinner stood ("那个菊花圈做得不太优雅"), picked by the user from four that day, against a ripple, a swell, and
/// stillness with the placeholder lit.
struct DictationFace: View {
    var phase: Dictation.Phase
    var style: DictationButton.Style

    var body: some View {
        switch phase {
        case .idle:
            Image(systemName: "mic")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.secondary)
        case .recording, .transcribing:
            let bars = VoiceBars(writing: phase == .transcribing)
            switch style {
            case .inGlass:
                // Not `.primary`: in glass only text and pictures are as dark as that, and shapes as pale as a fill.
                bars.foregroundStyle(Color(.label))
            case .pill:
                bars
                    .foregroundStyle(Color(.systemBackground))
                    .frame(width: 38, height: 28)
                    .background(Color.primary, in: .capsule)
            }
        }
    }
}
