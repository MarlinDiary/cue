import SwiftUI
import WidgetKit

/// A word of the wall as a widget shows it, written out for the widgets by the app (`WidgetSnapshot`).
nonisolated struct WidgetWord: Codable, Hashable, Identifiable {
    var id: UUID
    var word: String
    /// The Chinese on its card, "adj. 轻快的".
    var summary: String
    /// The name of its picture's file beside the snapshot (`WidgetSnapshot.picture(named:)`), if it has a picture.
    var picture: String?
    /// The example its page gives first, if it has one: what the medium widget has room for.
    var example: String?
}

/// A word from the wall on the Home Screen, set as the wall's card is: the word, its meaning, the picture under them,
/// or beside them on the medium one, with the word's first example (user, 2026-10-18: "小组件要不要做一下"; of three
/// ways shown, the wall's card; agreed: the meaning shown as it is, one word an hour, the one most likely forgotten
/// first; then, 2026-10-21: "排版要更好": the picture at the area the wall gives it, the word on even lines, the medium's
/// empty corner given to the example).
struct WordWidgetView: View {
    let word: WidgetWord
    let picture: UIImage?
    let family: WidgetFamily

    var body: some View {
        if family == .systemMedium {
            HStack(spacing: 16) {
                Group {
                    if let example = word.example {
                        // The example at the foot, while it fits there whole; never cut short.
                        ViewThatFits(in: .vertical) {
                            VStack(alignment: .leading, spacing: 0) {
                                Headword(text: word.word, size: 22)
                                Meaning(summary: word.summary, size: 14)
                                    .padding(.top, 3)
                                Spacer(minLength: 10)
                                Text(emphasizing(word.word, in: example))
                                    .font(.system(size: 13, design: .serif).italic())
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxHeight: .infinity, alignment: .top)
                            heading
                        }
                    } else {
                        heading
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                WidgetPicture(image: picture, area: 9_000)
                    .frame(width: 130)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Headword(text: word.word, size: 20)
                Meaning(summary: word.summary, size: 13)
                    .padding(.top, 2)
                WidgetPicture(image: picture, area: 5_600)
                    .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// The word and its meaning alone, in the middle of their side.
    private var heading: some View {
        VStack(alignment: .leading, spacing: 3) {
            Headword(text: word.word, size: 22)
            Meaning(summary: word.summary, size: 14)
        }
    }
}

/// A headword in bold on one line if it fits; a phrase or sentence that doesn't on two or three, broken where its lines
/// come out most even, so no short word is left on a line of its own ("look forward" over "to"); one that fits no way
/// at its size, made smaller a step at a time, its lines still even ("Could you give" over "me a hand" over "with
/// this?").
private struct Headword: View {
    let text: String
    let size: CGFloat

    var body: some View {
        let words = text.split(separator: " ").map(String.init)
        let ways = [text] + [balanced(words, into: 2), balanced(words, into: 3)].compactMap { $0 }
        let tries = [1, 0.9, 0.8, 0.7].flatMap { scale in ways.map { (lines: $0, size: size * scale) } }
        ViewThatFits(in: .horizontal) {
            ForEach(tries.indices, id: \.self) { index in
                Text(tries[index].lines)
                    .font(.system(size: tries[index].size, weight: .bold).leading(.tight))
                    .fixedSize()
            }
            Text(text)
                .font(.system(size: size, weight: .bold).leading(.tight))
                .lineLimit(words.count > 1 ? 3 : 1)
                .minimumScaleFactor(0.6)
        }
    }

    /// The words on `count` lines, broken between them where the longest line is shortest.
    private func balanced(_ words: [String], into count: Int) -> String? {
        guard words.count >= count else { return nil }
        let font = UIFont.systemFont(ofSize: size, weight: .bold)
        func width(_ line: String) -> CGFloat { (line as NSString).size(withAttributes: [.font: font]).width }
        var best: [String] = []
        var bestWidth = CGFloat.infinity
        func breakUp(from start: Int, lines left: Int, into lines: [String]) {
            if left == 1 {
                let all = lines + [words[start...].joined(separator: " ")]
                let widest = all.map(width).max() ?? 0
                if widest < bestWidth { bestWidth = widest; best = all }
                return
            }
            for end in (start + 1)...(words.count - left + 1) {
                breakUp(from: end, lines: left - 1, into: lines + [words[start..<end].joined(separator: " ")])
            }
        }
        breakUp(from: 0, lines: count, into: [])
        return best.joined(separator: "\n")
    }
}

/// The card's Chinese line, whole if it fits on one line, else as much of it as makes sense alone: its first part of
/// speech ("v. 通勤" of "v. 通勤  n. 通勤路程"), else that one's first meaning ("adj. 坦率的" of "adj. 坦率的；直言不讳的"),
/// rather than a line cut off.
private struct Meaning: View {
    let summary: String
    let size: CGFloat

    var body: some View {
        let group = summary.components(separatedBy: "  ").first ?? summary
        let meaning = group.components(separatedBy: CharacterSet(charactersIn: "；;")).first ?? group
        ViewThatFits(in: .horizontal) {
            Text(summary)
                .fixedSize()
            Text(group)
                .fixedSize()
            Text(meaning)
                .lineLimit(1)
        }
        .font(.system(size: size))
        .foregroundStyle(.secondary)
    }
}

/// A word's picture at the area the wall's cards give theirs (`Illustration`), so a wide one and a tall one weigh the
/// same, in the middle of its room: in full colour on the widget's own background, greyed with the rest of the Home
/// Screen when it is tinted.
private struct WidgetPicture: View {
    let image: UIImage?
    let area: CGFloat

    var body: some View {
        GeometryReader { proxy in
            if let image {
                let size = Illustration.displaySize(aspect: max(image.size.width, 1) / max(image.size.height, 1),
                                                    area: area, maxWidth: proxy.size.width,
                                                    maxHeight: proxy.size.height)
                Image(uiImage: image)
                    .resizable()
                    .widgetAccentedRenderingMode(.desaturated)
                    .scaledToFit()
                    .frame(width: size.width, height: size.height)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// Today's review on the Home Screen: review's own ring alone, green as it fills, and a check once nothing is left to
/// review today, as review's ring runs on into one; no number and no words, as review never counts. It fills the
/// widget to its margins, as the Fitness rings do theirs, its line as heavy for its size as review's.
struct ReviewWidgetView: View {
    let progress: Double
    var rounds = 0

    var body: some View {
        ReviewRing(progress: progress, rounds: rounds, lineWidth: 15)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Review's ring at any size: a green line round a faint green track from the top, as far as today has come; done, the
/// system's bold check in its place, the shape review's ring runs on into (`DuoLine`, at 19/22 of the ring); and going
/// round again, the ring anew with that check small in it, as review's has.
struct ReviewRing: View {
    var progress: Double
    /// How often it has closed today before (`Recall.Today.rounds`).
    var rounds = 0
    var lineWidth: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                if progress >= 1 {
                    Image(systemName: "checkmark")
                        .font(.system(size: side * 19 / 22, weight: .bold))
                        .foregroundStyle(.green)
                } else {
                    Circle()
                        .stroke(.green.opacity(0.2), lineWidth: lineWidth)
                    Circle()
                        .trim(from: 0, to: max(progress, 0.001))
                        .rotation(.degrees(-90))
                        .stroke(.green, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    if rounds > 0 {
                        Image(systemName: "checkmark")
                            .font(.system(size: side * 0.43, weight: .bold))
                            .foregroundStyle(.green)
                    }
                }
            }
            .padding(lineWidth / 2)
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Today's review on the Lock Screen: the system's own ring, filled as far as today has come, with review's symbol in
/// it, and a check once it is done, which stays as the ring goes round again.
struct ReviewGauge: View {
    let progress: Double
    var rounds = 0

    var body: some View {
        Gauge(value: min(max(progress, 0), 1)) {
            EmptyView()
        } currentValueLabel: {
            Image(systemName: progress >= 1 || rounds > 0 ? "checkmark" : "rectangle.stack")
                .font(.system(size: 18, weight: .semibold))
        }
        .gaugeStyle(.accessoryCircularCapacity)
    }
}
