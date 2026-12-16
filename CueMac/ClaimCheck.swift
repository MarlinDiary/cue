#if DEBUG
import Foundation
import SwiftData

/// `-claimCheck YES`: the rules of `WordWork` tried on a word in a store of its own, in memory, never the user's.
@MainActor
enum ClaimCheck {
    /// `-claimNewest YES`: the newest cards as this Mac has them through iCloud, written, drawn, and who works on them.
    static func newest(_ words: [Word]) {
        guard UserDefaults.standard.bool(forKey: "claimNewest") else { return }
        for word in words.prefix(3) {
            let who = word.workingDevice.map { $0 == ThisDevice.id ? "this Mac" : "another device" } ?? "nobody"
            let since = word.workingSince.map { String(format: "%.0f s ago", -$0.timeIntervalSinceNow) } ?? "-"
            say("\(word.text): entry \(word.entry?.isFinal == true ? "written" : "not yet"), picture "
                + "\(word.imageData != nil ? "in" : "not yet"), worked on by \(who) (\(since)), added "
                + String(format: "%.0f min ago", -word.createdAt.timeIntervalSinceNow / 60))
        }
    }

    static func runIfAsked() {
        guard UserDefaults.standard.bool(forKey: "claimCheck") else { return }
        let schema = Schema([Word.self, Conversation.self, Voice.self])
        guard let container = try? ModelContainer(for: schema, configurations: ModelConfiguration(
            schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)) else { return say("no store") }
        let context = ModelContext(container)
        let word = Word(text: "claim-check")
        context.insert(word)
        func check(_ label: String, _ ok: Bool) { say("\(ok ? "ok  " : "FAIL") \(label)") }
        check("unclaimed: nobody else is on it", !word.isWorkedOnElsewhere)
        word.workingDevice = "another device"
        word.workingSince = .now
        check("another device started now: left to it", word.isWorkedOnElsewhere)
        check("…and shown as being written here", Lexicographer.shared.isWriting(word))
        word.workingSince = .now.addingTimeInterval(-11 * 60)
        check("another device quiet for 11 min: taken up again", !word.isWorkedOnElsewhere)
        word.workingSince = .now.addingTimeInterval(-9 * 60)
        check("another device 9 min ago: still left to it", word.isWorkedOnElsewhere)
        WordWork.release(word.id, in: context)
        check("this device never lets go of another's claim", word.workingDevice == "another device")
        word.startWork()
        check("this device starts: says so", word.workingDevice == ThisDevice.id && word.workingSince != nil)
        check("its own claim doesn't hold it off", !word.isWorkedOnElsewhere)
        WordWork.release(word.id, in: context)
        check("done here: claim let go", word.workingDevice == nil && word.workingSince == nil)
        check("this device's id stays the same", ThisDevice.id == ThisDevice.id && !ThisDevice.id.isEmpty)
    }

    private static func say(_ line: String) {
        FileHandle.standardError.write(Data("claim: \(line)\n".utf8))
    }
}
#endif
