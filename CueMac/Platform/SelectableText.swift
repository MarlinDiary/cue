import SwiftUI

/// An answer in the conversation once it is written, set as it streamed in (`MixedText`, every line `lineHeight` tall),
/// its words selectable as the Mac selects text: the phone's makes a text view for its selection handles.
struct SelectableText: View {
    let text: String

    /// How tall each line of an answer stands, as on the phone.
    static let lineHeight: CGFloat = 22

    @ScaledMetric(relativeTo: .body) private var lineHeight = SelectableText.lineHeight

    var body: some View {
        MixedText(text)
            .lineHeight(.exact(points: lineHeight))
            .textSelection(.enabled)
    }
}
