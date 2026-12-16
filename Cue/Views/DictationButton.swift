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
    /// For the wall's field, which takes words rather than sentences: OpenAI writes even a single word out as a
    /// sentence, "Serendipity.", and the full stop would be taken for part of the word.
    var asWords = false
    /// Told once what was said is in the field.
    var onDictated: () -> Void = {}
    @State private var dictation = Dictation.shared
    @State private var gate: AIGate?
    @State private var failure: Failure?

    enum Style {
        /// In the field's glass, as its text is: the glass draws it in its own vibrant colour.
        case inGlass
        /// Over the glass, beside the send button it gives way to: black while it listens, as the send button is.
        case pill
    }

    private struct Failure: Identifiable {
        let id = UUID()
        let message: String
        let microphone: Bool
    }

    /// How far beyond its 38 × 28 face a touch still presses it, as for the send button.
    private static let reach: CGFloat = 8

    var body: some View {
        let phase = dictation.owner == owner ? dictation.phase : .idle
        Button(action: tap) {
            DictationFace(phase: phase, style: style, level: { dictation.level() }, since: dictation.since,
                          lastLevel: dictation.lastLevel)
                .frame(width: 38, height: 28)
                .padding(Self.reach)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(.smooth(duration: 0.2), value: phase)
        .accessibilityLabel(phase == .recording ? "Stop Listening" : phase == .transcribing ? "Writing It Down" : "Dictate")
        .sensoryFeedback(.impact(weight: .light), trigger: phase) { _, now in now != .transcribing }
        .sheet(item: $gate) { gate in
            AIGateSheet(gate: gate) { Task { await Points.shared.refresh() } }
        }
        .alert(failure?.microphone == true ? "Microphone Off" : "Couldn’t Write That Down",
               isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }, presenting: failure) { failure in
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
            }
        } message: { failure in
            Text(failure.message)
        }
        .onDisappear { if dictation.owner == owner { dictation.cancel() } }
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
                    failure = Failure(message: error.localizedDescription,
                                      microphone: (error as? DictationError) == .microphoneOff)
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

    /// What was said, after what is already in the field.
    private func put(_ result: Result<String, Error>) {
        switch result {
        case .success(var said):
            if asWords, let last = said.last, ".。".contains(last) { said.removeLast() }
            guard !said.isEmpty else { return }
            text += (text.isEmpty || text.last?.isWhitespace == true ? "" : " ") + said
            onDictated()
        case .failure(let error):
            guard !(error is CancellationError) else { return }
            failure = Failure(message: error.localizedDescription, microphone: false)
        }
    }
}

/// The microphone, and the four bars it turns into: listening, they rise with the voice, and aren't the square that
/// stops an answer, which they looked like when they were one (user, 2026-11-01: "点击发送的时候，它又会变成转录的状态…
/// 这太奇怪了"); as what was said is written out, the same bars draw in to dots lit one after another, where a spinner
/// stood ("那个菊花圈做得不太优雅"), picked by the user from four that day, against a ripple, a swell, and stillness
/// with the placeholder lit.
struct DictationFace: View {
    var phase: Dictation.Phase
    var style: DictationButton.Style
    /// How loud the voice is now, 0–1, asked at each frame while listening.
    var level: () -> Double
    /// When listening, or writing out, began.
    var since: Date
    /// How loud the voice was as listening ended: the dots are drawn in from there.
    var lastLevel: Double

    var body: some View {
        switch phase {
        case .idle:
            Image(systemName: "mic")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.secondary)
        case .recording, .transcribing:
            // One view from listening into writing out, so the bars carry on from where the voice left them.
            let moving = TimelineView(.animation) { context in
                LevelBars(bars: bars(at: context.date))
            }
            switch style {
            case .inGlass:
                moving.foregroundStyle(.primary)
            case .pill:
                moving
                    .foregroundStyle(Color(.systemBackground))
                    .frame(width: 38, height: 28)
                    .background(Color.primary, in: .capsule)
            }
        }
    }

    private func bars(at now: Date) -> [LevelBars.Bar] {
        let heard = LevelBars.heard(phase == .recording ? level() : lastLevel)
        guard phase == .transcribing else { return heard }
        let time = now.timeIntervalSince(since)
        // Drawn in from the bars as the voice left them over a third of a second; lit in turn, left to right, once
        // every 1.2 s.
        let x = min(time / 0.35, 1)
        let blend = x * x * (3 - 2 * x)
        return heard.indices.map { index in
            let light = 0.5 - 0.5 * cos(2 * .pi * (time / 1.2 - Double(index) * 0.2))
            return LevelBars.Bar(height: heard[index].height + (3 - heard[index].height) * blend,
                                 opacity: 1 - 0.75 * (1 - light) * blend)
        }
    }
}

/// Four bars, quiet at rest and rising with the voice, each by its own share so they don't move as one.
private struct LevelBars: View {
    struct Bar {
        var height: CGFloat
        var opacity: Double
    }

    var bars: [Bar]
    static let shares = [0.55, 1, 0.75, 0.4]

    /// As high as the voice, `level` 0–1, puts them.
    static func heard(_ level: Double) -> [Bar] {
        shares.map { Bar(height: 4 + 12 * level * $0, opacity: 1) }
    }

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(bars.indices, id: \.self) { index in
                Capsule()
                    .frame(width: 3, height: bars[index].height)
                    .opacity(bars[index].opacity)
            }
        }
        .frame(height: 16)
    }
}
