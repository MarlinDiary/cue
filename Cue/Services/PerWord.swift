import Foundation
import Observation

/// What the writer and the illustrator keep about each word, told only to what shows that word. Kept in dictionaries
/// that every card read, one word's entry streaming in redrew every card on the wall at each piece that came in, and
/// the page beside them (measured 2026-12-16: six cards rebuilt for each of the word's changes).
///
/// Each word has a pulse; reading a word's value ties the view to its pulse alone, and changing it beats that pulse.
@MainActor
final class WordPulses {
    static let shared = WordPulses()

    @Observable
    final class Pulse {
        var beats = 0
    }

    private var pulses: [UUID: Pulse] = [:]

    private func pulse(_ id: UUID) -> Pulse {
        if let pulse = pulses[id] { return pulse }
        let pulse = Pulse()
        pulses[id] = pulse
        return pulse
    }

    /// Ties whatever is being drawn now to this word's changes.
    func watch(_ id: UUID) { _ = pulse(id).beats }

    /// Tells what shows this word that something about it changed.
    func beat(_ id: UUID) { pulse(id).beats &+= 1 }
}

/// A value for some words, as a dictionary keeps them, each word's change told only to what shows that word.
@MainActor
struct PerWord<Value> {
    private var values: [UUID: Value] = [:]

    subscript(id: UUID) -> Value? {
        get {
            WordPulses.shared.watch(id)
            return values[id]
        }
        set {
            values[id] = newValue
            WordPulses.shared.beat(id)
        }
    }
}

/// Some words, as a set keeps them, each word's coming and going told only to what shows that word.
@MainActor
struct PerWordSet {
    private var ids: Set<UUID> = []

    func contains(_ id: UUID) -> Bool {
        WordPulses.shared.watch(id)
        return ids.contains(id)
    }

    mutating func insert(_ id: UUID) {
        ids.insert(id)
        WordPulses.shared.beat(id)
    }

    mutating func remove(_ id: UUID) {
        ids.remove(id)
        WordPulses.shared.beat(id)
    }
}
