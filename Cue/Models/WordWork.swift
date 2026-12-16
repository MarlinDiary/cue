import Foundation
import SwiftData

/// This installation of Cue, to tell it from the user's other devices: a word one of them is writing or drawing is
/// left to it by the others.
nonisolated enum ThisDevice {
    static let id: String = {
        let key = "thisDevice"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }()
}

/// Writing a word's entry and drawing its picture is done once, on one of the user's devices: the one that starts
/// says so on the word, which iCloud carries to the others with it, and they wait for the entry and the picture to come
/// the same way rather than paying for them again (user, 2026-11-20: "如果生成图片的活在一个设备上干完了，另一边还没同步，
/// 不应该被生成两次吧"). The page or the wall that would have started them shows them on their way meanwhile.
extension Word {
    /// How long a device's word on a word holds the others off: writing takes seconds and drawing a minute or so, so a
    /// device that went quiet for longer (closed, offline, the drawing given up on) leaves it to the next one to open it.
    static let workHolds: TimeInterval = 10 * 60

    /// Another of the user's devices is writing or drawing this word, and started lately.
    var isWorkedOnElsewhere: Bool {
        guard let device = workingDevice, device != ThisDevice.id, let since = workingSince else { return false }
        return since > .now.addingTimeInterval(-Self.workHolds)
    }

    /// This device starts on the word, and says so before anything is asked of AI, for the others to know.
    func startWork() {
        workingDevice = ThisDevice.id
        workingSince = .now
        try? modelContext?.save()
    }
}

enum WordWork {
    /// This device is done with the word, its entry and picture saved (or given up on for now): once nothing more is
    /// being written or drawn for it here, the others may take it up.
    static func release(_ id: UUID, in context: ModelContext) {
        guard !Lexicographer.shared.writing.contains(id), !Illustrator.shared.drawing.contains(id),
              let word = try? context.fetch(FetchDescriptor<Word>(predicate: #Predicate { $0.id == id })).first,
              word.workingDevice == ThisDevice.id else { return }
        word.workingDevice = nil
        word.workingSince = nil
        try? context.save()
    }
}
