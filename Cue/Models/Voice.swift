import Foundation
import SwiftData

/// A text's voice (`Speech`), kept in the user's iCloud with their words, as their pictures are, so another phone plays
/// it without asking OpenAI for it again (user, 2026-11-01, on a new phone that had every word and none of their
/// voices: "让读音也像图片一样随 iCloud 同步，换手机时不用再生成一遍"). Named as its file on the phone is, by everything
/// that shapes its sound (`Speech.name(for:)`).
@Model
final class Voice {
    var name: String = ""
    /// The voice as an MP3, kept beside the store and synced as a file of its own.
    @Attribute(.externalStorage) var audio: Data?
    var createdAt: Date = Date.now

    init(name: String, audio: Data) {
        self.name = name
        self.audio = audio
    }
}
