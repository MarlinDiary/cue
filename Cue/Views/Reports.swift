import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Something AI wrote or drew that the user finds wrong or offensive, sent to Cue's server for somebody to look at (App
/// Review 1.2): from More on a word's page, or from the menu of the words selected in an answer. Kept by the page it is
/// asked about on (`AsksToReport`). What is sent doesn't tell who sent it: the privacy page and the App Store say so.
@Observable
final class Reports {
    enum Subject {
        case card(Word)
        /// The whole of an answer, whichever of its words are selected.
        case answer(String)
    }

    /// What the user is asked about before it is sent.
    var asking: Subject?

    /// Whether AI is reached through Cue's server: what the user's own key brings is between them and OpenAI.
    static var areTaken: Bool { AIAccess.mode == .points }

    /// Sends a word's entry, with the word.
    static func send(entryOf word: Word) async throws {
        guard let data = word.entryData else { return }
        try await send("entry", ["word": word.text, "entry": JSONSerialization.jsonObject(with: data)],
                       idea: word.entry?.pictureIdea)
    }

    /// Sends a word's picture, with the word and what it was to show.
    static func send(pictureOf word: Word) async throws {
        guard let picture = word.picture, let small = await small(picture) else { return }
        let idea = word.entry?.pictureIdea
        try await send("picture", ["word": word.text, "idea": idea ?? "", "picture": small.base64EncodedString()], idea: idea)
    }

    static func send(answer: String) async throws {
        _ = try await CueServer.reply("POST", "v1/report", json: ["kind": "answer", "content": answer])
    }

    /// `idea`, what the word's picture shows, is what the server knows its shared library's entries and pictures by: it
    /// gives this one to nobody else until it has been looked at.
    private static func send(_ kind: String, _ content: [String: Any], idea: String?) async throws {
        let content = String(decoding: try JSONSerialization.data(withJSONObject: content), as: UTF8.self)
        var report = ["kind": kind, "content": content]
        report["idea"] = idea
        _ = try await CueServer.reply("POST", "v1/report", json: report)
    }

    /// A picture 512 pixels wide on white, for a report to hold it.
    @concurrent
    nonisolated static func small(_ picture: Data) async -> Data? {
        guard let source = CGImageSourceCreateWithData(picture as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 512,
              ] as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.fill(whole)
        canvas.draw(image, in: whole)
        let jpeg = NSMutableData()
        guard let flat = canvas.makeImage(),
              let file = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, flat, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(file) ? jpeg as Data : nil
    }
}

/// Asks before anything is reported, sends it, and says so when it couldn't be sent.
struct AsksToReport: ViewModifier {
    var reports: Reports
    @State private var failure: String?
    @State private var sent = 0

    func body(content: Content) -> some View {
        content
            .alert(isAnswer ? "Report This Answer?" : "Report This Card?",
                   isPresented: Binding { reports.asking != nil } set: { if !$0 { reports.asking = nil } },
                   presenting: reports.asking) { subject in
                switch subject {
                case .card(let word):
                    Button("Report Entry") { send { try await Reports.send(entryOf: word) } }
                    if word.picture != nil {
                        Button("Report Picture") { send { try await Reports.send(pictureOf: word) } }
                    }
                case .answer(let text):
                    Button("Report") { send { try await Reports.send(answer: text) } }
                }
                Button("Cancel", role: .cancel) {}
            } message: { subject in
                switch subject {
                case .card: Text("What AI wrote or drew here is sent to Cue to be looked at. It doesn’t say who sent it.")
                case .answer: Text("It’s sent to Cue to be looked at. It doesn’t say who sent it.")
                }
            }
            .alert("Couldn’t Send the Report",
                   isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }, presenting: failure) { _ in
            } message: { failure in
                Text(failure)
            }
            .sensoryFeedback(.success, trigger: sent)
    }

    private var isAnswer: Bool { if case .answer = reports.asking { true } else { false } }

    private func send(_ report: @escaping () async throws -> Void) {
        let gone = ContinuousClock.now + .milliseconds(700)
        Task {
            do {
                try await report()
                sent += 1
            } catch {
                // Not before the question has gone: told while it is still going, it never comes.
                try? await Task.sleep(until: gone)
                failure = error.localizedDescription
            }
        }
    }
}
