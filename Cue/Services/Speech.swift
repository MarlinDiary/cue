import AVFoundation
import Observation
import SwiftData

/// Reads words and sentences aloud in a natural American voice: OpenAI's (`ReadAloud`), each text asked for once and kept
/// on the phone and in the user's iCloud (`Voice`), so from then on it plays at once, offline too, and on their other
/// phones without being asked for again. The user found the system's British voice unnatural and chose American English,
/// voice and IPA alike (2026-10-06). No system voice stands in when a fetch
/// fails: nothing plays, so the failure shows (no fallbacks while the app is being built, user, 2026-10-06).
@MainActor
@Observable
final class Speech {
    static let shared = Speech()

    /// The tapped thing being read right now, so the page can light it up: from the tap, while its voice is fetched.
    /// The thing, not its text: the same text can be on a page twice (a sentence's headword and its line in the
    /// exchange), and both lit up together (user, 2026-10-07: "两边会跟着一块高亮，这个很不舒服").
    private(set) var reader: AnyHashable?

    @ObservationIgnored private var player: AVAudioPlayer?
    /// What the phone's audio, taken for `player`, is given back with (`SoundSession`).
    @ObservationIgnored private var sound: Int?
    @ObservationIgnored private let playerDelegate = PlayerDelegate()
    /// Fetches under way, so a text asked for twice, by a tap and by `prepare`, is fetched once.
    @ObservationIgnored private var fetches: [String: Task<URL?, Never>] = [:]
    /// The texts AI wouldn't read (`ReadAloud.Unread`), by their voices' names: only a tap asks for one again. A wall's
    /// words are asked for at every launch, and each time would be paid for.
    @ObservationIgnored private var unread = Set(UserDefaults.standard.stringArray(forKey: Speech.unreadKey) ?? [])
    private static let unreadKey = "voicesUnread"
    /// The store, where every voice is kept for the user's other phones too, through iCloud (`Voice`).
    @ObservationIgnored private var context: ModelContext?

    /// Where the voices are kept on the phone, one file per text (`ReadAloud.names`). Kept for good (not in Caches, which
    /// the system may empty), but out of backups: they are in the store (`Voice`).
    private static let directory: URL = {
        var url = URL.applicationSupportDirectory.appending(path: "Speech", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()

    private init() {
        playerDelegate.onEnd = { [weak self] finished in
            guard let self, finished === self.player else { return }
            self.stop()
        }
    }

    /// Reads `text` aloud for the thing tapped, `reader`, which lights up meanwhile. `unasked` is for reading nobody
    /// tapped for, as review does when English comes into view: it plays along with whatever else is playing, where a
    /// tap turns that down while it reads. Both play in silent mode too, hearing the English being what it's for:
    /// review's reading used to be ambient audio, which silent mode silences, so it would never speak up somewhere quiet,
    /// and the user missed it (2026-12-18: "静音时候的声音呢？好像读英文的声音跟着静音走了"). `file`: a voice of the text kept
    /// somewhere of its own (`SayDeck`), played as it is.
    func speak(_ text: String, from reader: AnyHashable, unasked: Bool = false, file own: URL? = nil) {
        stop()
        self.reader = reader
        Task {
            var file = own
            if own == nil { file = await audio(for: text) }
            // One with nothing in it, kept before those were told from the rest (2026-12-27), would leave its word silent
            // for good: it goes, and the text is read anew.
            if own == nil, let kept = file, await !ReadAloud.isHeard(kept) {
                discard(text)
                file = await audio(for: text)
            }
            // Another tap since, or this one stopped: say nothing.
            guard self.reader == reader, player == nil else { return }
            // Nor over the user speaking (`Dictation`), which it would cut off: the phone's audio goes to one of the two.
            guard let file, let voice = try? AVAudioPlayer(contentsOf: file), Dictation.shared.phase != .recording else {
                self.reader = nil
                return
            }
            let sound = try? await SoundSession.shared.take(for: .reading(unasked: unasked))
            // The same, while the audio was taken.
            guard self.reader == reader, player == nil else { return giveBack(sound) }
            voice.delegate = playerDelegate
            player = voice
            self.sound = sound
            if !voice.play() { stop() }
        }
    }

    /// Whether what `reader` showed is being read.
    func isReading(_ reader: AnyHashable) -> Bool { self.reader == reader }

    /// Fetches a text's voice ahead of a tap, as a page does for its headword, so the first tap plays at once.
    func prepare(_ text: String) {
        Task { _ = await audio(for: text, ahead: true) }
    }

    /// Fetches the voices of many texts ahead of any tap, one after another, so a wall of words doesn't send them all
    /// at once: every card's headword, at launch (user, 2026-10-06: "单词的提前获取/存储好吧"). Texts already kept
    /// cost nothing.
    func prepare(all texts: [String]) {
        Task(priority: .utility) {
            // One at a time, letting anything else on the main thread go first between them: finding each voice in the
            // store and writing it out ran unbroken through a whole wall as the app started.
            for text in texts {
                _ = await audio(for: text, ahead: true)
                await Task.yield()
            }
        }
    }

    private func stop() {
        player?.stop()
        player = nil
        reader = nil
        giveBack(sound)
        sound = nil
    }

    /// Lets what other apps play come up again a moment after a voice has ended, unless another word is read by then: at
    /// once, music would come up and go down again between words tapped one after another.
    private func giveBack(_ sound: Int?) {
        guard let sound else { return }
        Task { await SoundSession.shared.giveBack(sound, after: .seconds(0.8)) }
    }

    /// Keeps every voice in the store from now on, and on each phone once, the voices it fetched before they were
    /// kept there, so another phone has them too.
    func attach(_ context: ModelContext) {
        self.context = context
        guard !UserDefaults.standard.bool(forKey: Self.keptBeforeKey) else { return }
        Task {
            var descriptor = FetchDescriptor<Voice>()
            descriptor.propertiesToFetch = [\.name]
            let kept = Set((try? context.fetch(descriptor))?.map(\.name) ?? [])
            let files = (try? FileManager.default.contentsOfDirectory(at: Self.directory,
                                                                       includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "mp3" {
                let name = file.deletingPathExtension().lastPathComponent
                guard !kept.contains(name), let audio = try? Data(contentsOf: file) else { continue }
                context.insert(Voice(name: name, audio: audio))
            }
            if (try? context.save()) != nil { UserDefaults.standard.set(true, forKey: Self.keptBeforeKey) }
        }
    }

    private static let keptBeforeKey = "voicesKeptInStore"

    /// The text's voice on the phone: kept there, or kept in the store from another phone, or fetched now and kept in
    /// both; nil without a key or a connection, or when AI wouldn't read it. `ahead` of any tap, one it wouldn't before
    /// isn't asked for.
    private func audio(for text: String, ahead: Bool = false) async -> URL? {
        let names = ReadAloud.names(for: text)
        for name in names {
            let file = Self.file(named: name)
            if FileManager.default.fileExists(atPath: file.path) { return file }
            // Fetched on another of the user's phones: from their iCloud, with nothing asked of AI.
            if let audio = keptVoice(named: name), (try? audio.write(to: file, options: .atomic)) != nil { return file }
        }
        if let fetch = fetches[text] { return await fetch.value }
        let name = names[names.count - 1]
        if ahead, unread.contains(name) { return nil }
        guard let access = try? AIAccess.require() else { return nil }
        let fetch = Task<URL?, Never> {
            do {
                let voice = switch access {
                case .ownKey(let key): try await ReadAloud.ask(text, key: key)
                // Through Cue's server, a text anyone has heard before plays at no cost.
                case .points: try await Self.fromServer(text)
                }
                let file = Self.file(named: name)
                try voice.write(to: file, options: .atomic)
                self.keep(voice, named: name)
                return file
            } catch {
                if error is ReadAloud.Unread, self.unread.insert(name).inserted {
                    UserDefaults.standard.set(Array(self.unread), forKey: Self.unreadKey)
                }
                return nil
            }
        }
        fetches[text] = fetch
        let fetched = await fetch.value
        fetches[text] = nil
        return fetched
    }

    private static func file(named name: String) -> URL { directory.appending(path: "\(name).mp3") }

    private static func fromServer(_ text: String) async throws -> Data {
        let request = try CueServer.request("v1/speech", json: ["text": text], timeout: 30)
        let (data, response) = try await URLSession.shared.data(for: request)
        try CueServer.check(response)
        if (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty { return data }
        // The server's word for it (server/src/routes.ts).
        throw String(decoding: data, as: UTF8.self).contains("not_read") ? ReadAloud.Unread() : URLError(.badServerResponse)
    }

    private func keptVoice(named name: String) -> Data? {
        var descriptor = FetchDescriptor<Voice>(predicate: #Predicate { $0.name == name })
        descriptor.fetchLimit = 1
        return (try? context?.fetch(descriptor))?.first?.audio
    }

    private func keep(_ audio: Data, named name: String) {
        guard let context else { return }
        context.insert(Voice(name: name, audio: audio))
        try? context.save()
    }

    /// Forgets a text's voice, here and on the user's other phones.
    private func discard(_ text: String) {
        let names = ReadAloud.names(for: text)
        for name in names { try? FileManager.default.removeItem(at: Self.file(named: name)) }
        guard let context, let kept = try? context.fetch(FetchDescriptor<Voice>(predicate: #Predicate { names.contains($0.name) }))
        else { return }
        for voice in kept { context.delete(voice) }
        try? context.save()
    }

    /// Tells `Speech` when a voice has finished playing. Separate, because an observable model can't also be an
    /// `NSObject` delegate and still be observed.
    private final class PlayerDelegate: NSObject, AVAudioPlayerDelegate {
        var onEnd: (@MainActor (AVAudioPlayer) -> Void)?

        func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
            Task { @MainActor [onEnd] in onEnd?(player) }
        }

        func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
            Task { @MainActor [onEnd] in onEnd?(player) }
        }
    }
}
