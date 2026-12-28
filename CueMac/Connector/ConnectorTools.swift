import CloudKit
import Foundation
import ImageIO
import Observation
import SwiftData
import UniformTypeIdentifiers

/// What Claude can do with Cue through its connector (`Connector`): each tool as Claude is told of it, and the tool,
/// run on the main actor against the app's store through the app's own ways of adding, writing, drawing and deleting
/// cards, so what Claude does reaches the user's other devices as their own typing does.
final class ConnectorTools {
    let container: ModelContainer
    private var context: ModelContext { container.mainContext }
    /// The wall's field for the words Claude adds, as the lookup panel has its own.
    private let adding = WallAdding()

    init(container: ModelContainer) {
        self.container = container
    }

    struct Outcome {
        var content: [[String: Any]]
        var isError = false
        var result: [String: Any] { ["content": content, "isError": isError] }
    }

    struct Problem: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    // MARK: The tools as Claude is told of them

    static let names = Set(definitions.compactMap { $0["name"] as? String })

    static let definitions: [[String: Any]] = [
        tool("cue_overview", "Cue overview", """
            The wall at a glance: how many cards, how many added today and in the last 7 days, cards still being \
            written or drawn, today's review against the daily goal, cards due now, how Cue reaches AI (points and \
            their balance, or the user's own OpenAI key), and this Mac's last iCloud sync events.
            """, [:], kind: .reads),
        tool("cue_list_words", "List cards", """
            List the cards on the wall, newest first unless asked otherwise, each with its id, English, what the user \
            typed for it (when it differs), its one-line Chinese meaning, when it was added, whether its entry and \
            picture are done, and its review state (due, chance of recall). Filter by text or by when added.
            """, [
                "query": string("Text to find in the card's English, in what the user typed for it, or in its Chinese "
                                + "meanings (case-insensitive)."),
                "added_since": string("Only cards added since then: YYYY-MM-DD (from that midnight), an ISO 8601 "
                                      + "date-time, or a span back from now such as 12h, 7d, 2w."),
                "order": ["type": "string", "enum": ["newest", "oldest", "alphabetical"], "description": "Default newest."],
                "limit": ["type": "integer", "minimum": 1, "maximum": 500, "description": "At most this many (default 50)."],
                "offset": ["type": "integer", "minimum": 0, "description": "Skip this many (paging)."],
                "include_hidden": ["type": "boolean",
                                   "description": "Include cards the user left out of review (default true)."],
            ], kind: .reads),
        tool("cue_get_word", "Read a card", """
            One card in full, by its id or its word: the dictionary entry (US/UK IPA, Chinese summary, senses with \
            English and Chinese definitions and examples, collocations, a sentence's two-line exchange, usage note, \
            etymology, the picture's idea), what the user typed and the sentence they met it in, the questions they \
            kept from asking AI about it ("You Asked"), and its review state. include_picture adds the card's picture.
            """, [
                "id": string("The card's id, from cue_list_words."),
                "word": string("Its English (or what was typed for it, or one of its Chinese meanings), instead of id."),
                "include_picture": ["type": "boolean", "description": "Also return the picture (a JPEG up to 512 px)."],
            ], kind: .reads),
        tool("cue_add_words", "Add cards", """
            Add cards to the wall, each exactly as if typed into Cue's field: an English word, phrase or sentence, \
            Chinese, a question such as "how do I say …", or a misspelling. A card the wall already has (its English, \
            what was typed for it, or one of its Chinese meanings) is not added again; AI also checks whether it is a \
            card the wall has in other words, and a line holding several things becomes a card each. Every new card \
            has AI write its entry and draw its picture, paid for with the user's points (about 1.5 a card) or their \
            own OpenAI key, so add only what the user asked for. With wait_seconds (up to 60) the result has the \
            entries written by then; otherwise read them later with cue_get_word.
            """, [
                "words": ["type": "array", "items": ["type": "string"], "minItems": 1, "maxItems": 20,
                          "description": "What to add, one card's worth each."],
                "wait_seconds": ["type": "integer", "minimum": 0, "maximum": 60,
                                 "description": "Wait up to this long for the entries to be written (default 0)."],
            ], required: ["words"], kind: .adds),
        tool("cue_update_word", "Change a card", """
            Change one card, by id or word: leave it out of review or put it back (hidden_from_review), have AI write \
            its entry again (rewrite_entry) or draw its picture again (redraw_picture). Rewriting and redrawing replace \
            what is there and cost about 1.5 points each (or the user's own OpenAI key); they are refused while \
            another of the user's devices is writing or drawing that card.
            """, [
                "id": string("The card's id, from cue_list_words."),
                "word": string("Its English, instead of id."),
                "hidden_from_review": ["type": "boolean",
                                       "description": "true leaves it out of review; false puts it back."],
                "rewrite_entry": ["type": "boolean", "description": "true has AI write its entry again."],
                "redraw_picture": ["type": "boolean", "description": "true has AI draw its picture again."],
            ], kind: .changes),
        tool("cue_delete_words", "Delete cards", """
            Delete cards from the wall, with everything kept for them (their picture, review state and Ask AI \
            conversation), on all the user's devices. It can't be undone: confirm with the user first unless they \
            named the cards to delete.
            """, [
                "ids": ["type": "array", "items": ["type": "string"], "minItems": 1, "maxItems": 100,
                        "description": "The cards' ids, from cue_list_words."],
            ], required: ["ids"], kind: .deletes),
        tool("cue_review_stats", "Review statistics", """
            How review is going: today's remembered cards against the daily goal, the streak of days whose goal was \
            met, how many words were remembered on each of the last days, cards due now, tomorrow and \
            within 7 days, cards never reviewed, and the cards forgotten, hardest and least likely remembered now.
            """, [
                "days": ["type": "integer", "minimum": 1, "maximum": 60,
                         "description": "Days to count back (default 7)."],
                "limit": ["type": "integer", "minimum": 1, "maximum": 50,
                          "description": "Cards in each list (default 10)."],
            ], kind: .reads),
        tool("cue_sync_status", "iCloud sync status", """
            How Cue on this Mac syncs through iCloud: the iCloud account's state, its recent sync events (setup, \
            import, export) with any errors, changes still to upload, and for the cards changed or added most \
            recently, which of the user's devices last saved each to iCloud and when — to tell which device has \
            stopped syncing.
            """, [
                "recent": ["type": "integer", "minimum": 1, "maximum": 60,
                           "description": "How many recent cards to trace (default 15)."],
            ], kind: .reads),
        tool("cue_list_chats", "List Ask AI conversations", """
            The user's Ask AI conversations: the wall's own, and one per card they asked about, each with its number \
            of messages, when it was last used and its last question.
            """, [:], kind: .reads),
        tool("cue_get_chat", "Read an Ask AI conversation", """
            One Ask AI conversation, its latest messages: the wall's (key "wall") or a card's (its id as key, or its \
            word), with the words AI offered to add, the decks it dealt and the notes the user kept from it.
            """, [
                "key": string("\"wall\", or a card's id."),
                "word": string("The card's English, instead of key."),
                "last": ["type": "integer", "minimum": 1, "maximum": 200,
                         "description": "How many of the latest messages (default 40)."],
            ], kind: .reads),
    ]

    private enum Kind { case reads, adds, changes, deletes }

    private static func tool(_ name: String, _ title: String, _ description: String, _ properties: [String: Any],
                             required: [String] = [], kind: Kind) -> [String: Any] {
        var schema: [String: Any] = ["type": "object", "properties": properties]
        if !required.isEmpty { schema["required"] = required }
        let annotations: [String: Any] = switch kind {
        case .reads: ["title": title, "readOnlyHint": true, "openWorldHint": false]
        case .adds: ["title": title, "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false,
                     "openWorldHint": true]
        case .changes: ["title": title, "readOnlyHint": false, "destructiveHint": true, "idempotentHint": false,
                        "openWorldHint": true]
        case .deletes: ["title": title, "readOnlyHint": false, "destructiveHint": true, "idempotentHint": true,
                        "openWorldHint": false]
        }
        return ["name": name, "title": title, "description": description, "inputSchema": schema,
                "annotations": annotations]
    }

    private static func string(_ description: String) -> [String: Any] {
        ["type": "string", "description": description]
    }

    // MARK: Running them

    func call(_ name: String, arguments: [String: Any]) async -> Outcome {
        do {
            switch name {
            case "cue_overview": return try await overview()
            case "cue_list_words": return try listWords(arguments)
            case "cue_get_word": return try getWord(arguments)
            case "cue_add_words": return try await oneAtATime { try await self.addWords(arguments) }
            case "cue_update_word": return try await updateWord(arguments)
            case "cue_delete_words": return try deleteWords(arguments)
            case "cue_review_stats": return try reviewStats(arguments)
            case "cue_sync_status": return try await syncStatus(arguments)
            case "cue_list_chats": return try listChats()
            case "cue_get_chat": return try getChat(arguments)
            default: throw Problem("Unknown tool: \(name)")
            }
        } catch {
            return Outcome(content: [Self.text("Error: \(error)")], isError: true)
        }
    }

    /// The last adding started: each waits for the one before, as they share the wall's field and its `shown`.
    private var lastAdding: Task<Outcome, Error>?

    private func oneAtATime(_ work: @escaping () async throws -> Outcome) async throws -> Outcome {
        let before = lastAdding
        let task = Task {
            _ = try? await before?.value
            return try await work()
        }
        lastAdding = task
        return try await task.value
    }

    // MARK: cue_overview

    struct Overview: Encodable {
        var now: String
        var thisMac: String
        var cards: Int
        var addedToday: Int
        var addedPastWeek: Int
        var beingWritten: Int
        var beingDrawn: Int
        var withoutPicture: Int
        var hiddenFromReview: Int
        var review: Today
        var ai: AI
        var sync: SyncInspector.Summary?
    }

    struct Today: Encodable {
        var dailyGoal: Int
        /// How many words the day asks for: the goal's, or as many as there are to review when that is fewer.
        var wordsToday: Int
        var rememberedToday: Int
        /// Of today's, those not remembered yet though they have come up.
        var forgottenToday: Int
        /// How far through the day's words it is, 1 once all are remembered.
        var progress: Double
        var dueNow: Int
        var dayStarted: String
    }

    struct AI: Encodable {
        /// "points" or "own_key".
        var mode: String
        /// Whether the user agreed, on this Mac, to their words going to OpenAI.
        var agreed: Bool
        var points: Double?
        /// "saved" or "missing", never the key.
        var ownKey: String?
    }

    private func overview() async throws -> Outcome {
        let words = try allWords()
        let now = Date.now
        let midnight = Calendar.current.startOfDay(for: now)
        let today = ReviewPlan.today(of: ReviewQueue.pool(of: words, at: now), at: now)
        let pool = ReviewQueue.pool(of: words, at: now).filter { !$0.hiddenFromReview }
        let dayStart = Recall.dayStart(at: now)
        let mode = AIAccess.mode
        if mode == .points, AIConsent.given { await Points.shared.refresh() }
        let store = storeURL
        let sync = await Task.detached { store.flatMap { SyncInspector(storeURL: $0)?.summary() } }.value
        return try reply(Overview(
            now: Self.stamp(now), thisMac: Self.thisMac, cards: words.count,
            addedToday: words.count { $0.createdAt >= midnight },
            addedPastWeek: words.count { $0.createdAt >= now.addingTimeInterval(-7 * 86_400) },
            beingWritten: words.count { Lexicographer.shared.isWriting($0) },
            beingDrawn: words.count { Illustrator.shared.isDrawing($0) },
            withoutPicture: words.count { $0.imageData == nil },
            hiddenFromReview: words.count(where: \.hiddenFromReview),
            review: Today(dailyGoal: today.goal, wordsToday: today.target, rememberedToday: today.remembered,
                          forgottenToday: today.forgotten, progress: Self.progress(of: today),
                          dueNow: pool.count { Recall.isDue($0.recall, since: $0.createdAt, at: now) },
                          dayStarted: Self.stamp(dayStart)),
            ai: AI(mode: mode == .points ? "points" : "own_key", agreed: AIConsent.given,
                   points: mode == .points ? Points.shared.balance : nil,
                   ownKey: mode == .ownKey ? (APIKeyStore.hasOpenAIKey ? "saved" : "missing") : nil),
            sync: sync))
    }

    // MARK: cue_list_words

    struct Row: Encodable {
        var id: String
        var word: String
        var typed: String?
        var meaning: String?
        var added: String
        var entry: String
        var picture: String
        var hiddenFromReview: Bool
        var review: Review
    }

    struct Rows: Encodable {
        var total: Int
        var offset: Int
        var shown: Int
        var cards: [Row]
    }

    private func listWords(_ arguments: [String: Any]) throws -> Outcome {
        var words = try allWords()
        let now = Date.now
        if let query = (arguments["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !query.isEmpty {
            words = words.filter { word in
                word.text.lowercased().contains(query) || (word.request?.lowercased().contains(query) ?? false)
                    || (word.entry?.summary.lowercased().contains(query) ?? false)
                    || word.chineseMeanings.contains { $0.lowercased().contains(query) }
            }
        }
        if let since = arguments["added_since"] as? String, !since.isEmpty {
            guard let date = Self.date(since, now: now) else {
                throw Problem("added_since “\(since)” isn't YYYY-MM-DD, an ISO 8601 date-time, or a span like 7d.")
            }
            words = words.filter { $0.createdAt >= date }
        }
        if (arguments["include_hidden"] as? Bool) == false { words = words.filter { !$0.hiddenFromReview } }
        switch arguments["order"] as? String ?? "newest" {
        case "oldest": words.reverse()
        case "alphabetical": words.sort { $0.text.localizedCaseInsensitiveCompare($1.text) == .orderedAscending }
        case "newest": break
        case let other: throw Problem("order “\(other)” isn't newest, oldest or alphabetical.")
        }
        let limit = min(max(Self.integer(arguments["limit"]) ?? 50, 1), 500)
        let offset = max(Self.integer(arguments["offset"]) ?? 0, 0)
        let page = words.dropFirst(offset).prefix(limit)
        return try reply(Rows(total: words.count, offset: offset, shown: page.count, cards: page.map { word in
            Row(id: word.id.uuidString, word: word.text, typed: typed(word), meaning: word.entry?.summary,
                added: Self.stamp(word.createdAt), entry: entryState(word), picture: pictureState(word),
                hiddenFromReview: word.hiddenFromReview, review: review(of: word, at: now))
        }))
    }

    // MARK: cue_get_word

    struct Detail: Encodable {
        var id: String
        var word: String
        var typed: String?
        var sentence: String?
        var source: String?
        var added: String
        var entry: String
        var entryProblem: String?
        var picture: String
        var hiddenFromReview: Bool
        var review: Review
        var dictionary: WordEntry?
        var youAsked: [Kept]
        var askAIMessages: Int
    }

    struct Kept: Encodable {
        var question: String
        var answer: String
    }

    private func getWord(_ arguments: [String: Any]) throws -> Outcome {
        let word = try word(from: arguments)
        let detail = Detail(
            id: word.id.uuidString, word: word.text, typed: typed(word),
            sentence: word.sentence.isEmpty ? nil : word.sentence, source: word.source.isEmpty ? nil : word.source,
            added: Self.stamp(word.createdAt), entry: entryState(word),
            entryProblem: Lexicographer.shared.failure(for: word)?.message, picture: pictureState(word),
            hiddenFromReview: word.hiddenFromReview, review: review(of: word, at: .now), dictionary: word.entry,
            youAsked: word.notes.map { Kept(question: $0.question, answer: $0.answer) },
            askAIMessages: (try? chat(word.id.uuidString))?.messages.count ?? 0)
        var outcome = try reply(detail)
        if (arguments["include_picture"] as? Bool) == true {
            if let data = word.imageData, let jpeg = Self.jpeg(data, longest: 512) {
                outcome.content.append(["type": "image", "data": jpeg.base64EncodedString(), "mimeType": "image/jpeg"])
            } else {
                outcome.content.append(Self.text("(No picture yet.)"))
            }
        }
        return outcome
    }

    // MARK: cue_add_words

    struct Added: Encodable {
        var input: String
        /// "added", "already on the wall", "turned into a card the wall had", or "not added".
        var result: String
        var id: String?
        var word: String?
        var meaning: String?
        var entry: String?
        var picture: String?
        var why: String?
        /// Other cards the same line became.
        var alsoAdded: [Other]?
    }

    struct Other: Encodable {
        var id: String
        var word: String
    }

    private func addWords(_ arguments: [String: Any]) async throws -> Outcome {
        guard let given = arguments["words"] as? [Any] else { throw Problem("Give words: a list of what to add.") }
        let inputs = given.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !inputs.isEmpty else { throw Problem("Nothing to add: words is empty.") }
        guard inputs.count <= 20 else { throw Problem("At most 20 at a time.") }
        let wait = Double(min(max(Self.integer(arguments["wait_seconds"]) ?? 0, 0), 60))
        // The points as the server has them now, so the gate below knows whether there are enough.
        if AIAccess.mode == .points, AIConsent.given { await Points.shared.refresh() }
        var results: [Added] = []
        var added: [(index: Int, id: UUID, at: Date)] = []
        for input in inputs {
            let words = try allWords()
            if let same = words.first(where: { $0.matches(input) }) {
                results.append(Added(input: input, result: "already on the wall", id: same.id.uuidString,
                                     word: same.text, meaning: same.entry?.summary))
                continue
            }
            if let stop = AIGate.check(needing: Points.newWord) {
                results.append(Added(input: input, result: "not added", why: Self.explain(stop)))
                continue
            }
            adding.shown = nil
            guard adding.submit(input, words: words, in: context) else {
                results.append(Added(input: input, result: "not added", why: adding.gate.map(Self.explain)))
                adding.gate = nil
                continue
            }
            // The card goes up as the adding gets going, a moment later.
            let deadline = Date.now.addingTimeInterval(3)
            while adding.shown == nil, Date.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
            guard let id = adding.shown else {
                results.append(Added(input: input, result: "added", why: "Its card hadn't shown yet."))
                continue
            }
            adding.shown = nil
            added.append((results.count, id, .now))
            results.append(Added(input: input, result: "added", id: id.uuidString))
        }
        if wait > 0, !added.isEmpty {
            let deadline = Date.now.addingTimeInterval(wait)
            while Date.now < deadline {
                let words = try allWords()
                let pending = added.contains { item in
                    guard let word = words.first(where: { $0.id == item.id }),
                          Lexicographer.shared.failure(for: word) == nil else { return false }
                    return word.entry == nil || Lexicographer.shared.isWriting(word)
                }
                if !pending { break }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        let words = try allWords()
        let known = Set(added.map(\.id))
        for item in added {
            let input = results[item.index].input
            guard let word = words.first(where: { $0.id == item.id }) else {
                // It turned into the card the wall had for it, which stays.
                let existing = words.first { $0.matches(input) }
                results[item.index] = Added(input: input, result: "turned into a card the wall had",
                                            id: existing?.id.uuidString, word: existing?.text,
                                            meaning: existing?.entry?.summary)
                continue
            }
            if adding.turned.contains(item.id) { results[item.index].result = "turned into a card the wall had" }
            results[item.index].why = Lexicographer.shared.failure(for: word)?.message
            results[item.index].word = word.awaitsHeadword ? nil : word.text
            results[item.index].meaning = word.entry?.summary
            results[item.index].entry = entryState(word)
            results[item.index].picture = pictureState(word)
            // Several things on one line: the rest go up just under the first, a thousandth of a second older each.
            let others = words.filter { other in
                !known.contains(other.id) && other.createdAt < word.createdAt
                    && other.createdAt > word.createdAt.addingTimeInterval(-1)
            }
            if !others.isEmpty {
                results[item.index].alsoAdded = others.map { Other(id: $0.id.uuidString, word: $0.text) }
            }
        }
        return try reply(results)
    }

    private static func explain(_ gate: AIGate) -> String {
        switch gate {
        case .consent:
            "Cue on this Mac hasn't been allowed to use AI yet: the user turns it on in Cue, which asks the first time "
                + "they add a word there."
        case .points:
            "Not enough points left: the user buys more in Cue's Settings, or switches to their own OpenAI key there."
        case .key:
            "Cue on this Mac is set to use the user's own OpenAI key, and none is saved: they add it in Cue's Settings."
        }
    }

    // MARK: cue_update_word

    struct Updated: Encodable {
        var id: String
        var word: String
        var done: [String]
        var refused: [String]
        var hiddenFromReview: Bool
        var entry: String
        var picture: String
    }

    private func updateWord(_ arguments: [String: Any]) async throws -> Outcome {
        let word = try word(from: arguments)
        let hide = arguments["hidden_from_review"] as? Bool
        let rewrite = (arguments["rewrite_entry"] as? Bool) == true
        let redraw = (arguments["redraw_picture"] as? Bool) == true
        guard hide != nil || rewrite || redraw else {
            throw Problem("Nothing to change: give hidden_from_review, rewrite_entry or redraw_picture.")
        }
        var done: [String] = [], refused: [String] = []
        if rewrite || redraw, AIAccess.mode == .points, AIConsent.given { await Points.shared.refresh() }
        if let hide {
            if word.hiddenFromReview != hide {
                word.hiddenFromReview = hide
                try context.save()
            }
            done.append(hide ? "left out of review" : "back in review")
        }
        if rewrite {
            if Lexicographer.shared.isWriting(word) {
                refused.append("rewrite: its entry is being written already")
            } else if word.isWorkedOnElsewhere {
                refused.append("rewrite: another of the user's devices is working on this card")
            } else if let stop = AIGate.check(needing: Points.newWord) {
                refused.append("rewrite: \(Self.explain(stop))")
            } else {
                if word.entryData == nil { WallAdding.takeUp(word) } else { Lexicographer.shared.write(word, rewrite: true) }
                done.append("its entry is being written again")
            }
        }
        if redraw {
            if Illustrator.shared.isDrawing(word) {
                refused.append("redraw: its picture is being drawn already")
            } else if word.isWorkedOnElsewhere {
                refused.append("redraw: another of the user's devices is working on this card")
            } else if word.entry?.pictureIdea == nil {
                refused.append("redraw: its entry has no picture idea yet")
            } else if let stop = AIGate.check(needing: Points.newWord) {
                refused.append("redraw: \(Self.explain(stop))")
            } else {
                Illustrator.shared.draw(word)
                done.append("its picture is being drawn again")
            }
        }
        let outcome = try reply(Updated(id: word.id.uuidString, word: word.text, done: done, refused: refused,
                                        hiddenFromReview: word.hiddenFromReview, entry: entryState(word),
                                        picture: pictureState(word)))
        return done.isEmpty ? Outcome(content: outcome.content, isError: true) : outcome
    }

    // MARK: cue_delete_words

    struct Deleted: Encodable {
        var id: String
        var result: String
        var word: String?
    }

    private func deleteWords(_ arguments: [String: Any]) throws -> Outcome {
        guard let ids = arguments["ids"] as? [Any], !ids.isEmpty else { throw Problem("Give ids: the cards to delete.") }
        guard ids.count <= 100 else { throw Problem("At most 100 at a time.") }
        var results: [Deleted] = []
        for case let id as String in ids {
            guard let uuid = UUID(uuidString: id),
                  let word = try context.fetch(FetchDescriptor<Word>(predicate: #Predicate { $0.id == uuid })).first
            else {
                results.append(Deleted(id: id, result: "not found"))
                continue
            }
            let text = word.text
            WallAdding.delete(word, in: context)
            results.append(Deleted(id: id, result: "deleted", word: text))
        }
        // Still to be saved, they couldn't be: said so, rather than that they are gone.
        if context.hasChanges { try context.save() }
        return try reply(results)
    }

    // MARK: cue_review_stats

    struct Stats: Encodable {
        var dailyGoal: Int
        var wordsToday: Int
        var rememberedToday: Int
        var forgottenToday: Int
        var progress: Double
        var dayStarted: String
        var streakDays: Int
        var longestStreakDays: Int
        var cards: Int
        var inReview: Int
        var hiddenFromReview: Int
        var neverReviewed: Int
        var due: Due
        var byDay: [Day]
        var forgottenNow: [Brief]
        var hardest: [Brief]
        var leastLikelyRemembered: [Brief]
        var note: String
    }

    struct Due: Encodable {
        var now: Int
        var tomorrow: Int
        /// In the seven days from tomorrow on.
        var withinAWeek: Int
    }

    struct Day: Encodable {
        var day: String
        var remembered: Int
        var goal: Int
        var goalMet: Bool
        var forgotten: Int
    }

    struct Brief: Encodable {
        var id: String
        var word: String
        var meaning: String?
        var lastReviewed: String?
        var recallChance: Double
        var difficulty: Double?
        var stabilityDays: Double?
    }

    private func reviewStats(_ arguments: [String: Any]) throws -> Outcome {
        let words = try allWords()
        let now = Date.now
        let days = min(max(Self.integer(arguments["days"]) ?? 7, 1), 60)
        let limit = min(max(Self.integer(arguments["limit"]) ?? 10, 1), 50)
        let today = ReviewPlan.today(of: ReviewQueue.pool(of: words, at: now), at: now)
        let pool = ReviewQueue.pool(of: words, at: now).filter { !$0.hiddenFromReview }
        let calendar = Calendar.current
        let dayStart = Recall.dayStart(at: now)
        var due = Due(now: 0, tomorrow: 0, withinAWeek: 0)
        for word in pool {
            let days = Self.daysUntilDue(word, at: now)
            if days == 0 { due.now += 1 }
            if days == 1 { due.tomorrow += 1 }
            if (1...7).contains(days) { due.withinAWeek += 1 }
        }
        let reviewed = pool.compactMap { word in word.recall.map { (word, $0) } }
        // The days as review's calendar has them (`ReviewHistory`): counted from each word's latest review alone, a day
        // had fewer the more of its words came up again.
        let history = ReviewHistory.days(words: words, records: (try? context.fetch(FetchDescriptor<ReviewDay>())) ?? [])
        let streak = ReviewHistory.streak(in: history, at: now)
        let midday = ReviewHistory.date(of: ReviewHistory.key(for: now)) ?? now
        let byDay = (0..<days).compactMap { back -> Day? in
            guard let date = calendar.date(byAdding: .day, value: -back, to: midday) else { return nil }
            let key = ReviewHistory.key(for: date)
            let day = history[key]
            return Day(day: key, remembered: day?.remembered ?? 0, goal: day?.goal ?? Recall.dailyGoal,
                       goalMet: day?.met ?? false,
                       forgotten: reviewed.count { $0.1.forgotten == true
                           && ReviewHistory.key(for: $0.1.reviewedAt) == key })
        }
        func brief(_ word: Word) -> Brief {
            let state = word.recall
            return Brief(id: word.id.uuidString, word: word.text, meaning: word.entry?.summary,
                         lastReviewed: state.map { Self.stamp($0.reviewedAt) },
                         recallChance: Self.rounded(Recall.chance(of: state, since: word.createdAt, at: now)),
                         difficulty: state.map { Self.rounded($0.difficulty) },
                         stabilityDays: state.map { Self.rounded($0.stability) })
        }
        let forgotten = reviewed.filter { $0.1.forgotten == true }.sorted { $0.1.reviewedAt > $1.1.reviewedAt }
        let hardest = reviewed.sorted { $0.1.difficulty != $1.1.difficulty ? $0.1.difficulty > $1.1.difficulty
            : $0.1.stability < $1.1.stability }
        let weakest = reviewed.sorted {
            Recall.chance(of: $0.1, since: $0.0.createdAt, at: now) < Recall.chance(of: $1.1, since: $1.0.createdAt, at: now)
        }
        return try reply(Stats(
            dailyGoal: today.goal, wordsToday: today.target, rememberedToday: today.remembered,
            forgottenToday: today.forgotten, progress: Self.progress(of: today),
            dayStarted: Self.stamp(dayStart), streakDays: streak.current, longestStreakDays: streak.best,
            cards: words.count, inReview: pool.count,
            hiddenFromReview: words.count(where: \.hiddenFromReview), neverReviewed: pool.count { $0.recall == nil },
            due: due, byDay: byDay,
            forgottenNow: forgotten.prefix(limit).map { brief($0.0) },
            hardest: hardest.prefix(limit).map { brief($0.0) },
            leastLikelyRemembered: weakest.prefix(limit).map { brief($0.0) },
            note: "Review's day ends at \(DayEnd.shared.hour):00, as set in Cue. A day's words are as many as the daily "
                + "goal, the same all day: in turn two of those missed the last time or hardly held, the latest first, and "
                + "one that is due and still in time, the longest overdue for its wait first; one in eight is one to start "
                + "on, in turn the newest never reviewed and the one that has waited longest. Those forgotten come back "
                + "until every one is remembered. "
                + "A day's remembered is how many words "
                + "were remembered that day, as Cue noted it, and its goal the one it had; its forgotten, the cards last "
                + "seen that day and forgotten. "
                + "The streak counts days in a row whose goal was met. The daily goal is this Mac's setting."))
    }

    // MARK: cue_sync_status

    private func syncStatus(_ arguments: [String: Any]) async throws -> Outcome {
        guard let store = storeURL else { throw Problem("Cue's store has no file to read.") }
        let recent = min(max(Self.integer(arguments["recent"]) ?? 15, 1), 60)
        let account: String
        do {
            account = switch try await CKContainer(identifier: CloudSync.container).accountStatus() {
            case .available: "available"
            case .noAccount: "no iCloud account signed in"
            case .restricted: "restricted"
            case .couldNotDetermine: "could not be determined"
            case .temporarilyUnavailable: "temporarily unavailable"
            @unknown default: "unknown"
            }
        } catch {
            account = "unknown: \(error.localizedDescription)"
        }
        let mac = Self.thisMac
        let report = await Task.detached { SyncInspector(storeURL: store)?.report(recent: recent) }.value
        guard var report else { throw Problem("Cue's store couldn't be read.") }
        report.icloudAccount = account
        report.thisMac = mac
        return try reply(report)
    }

    // MARK: cue_list_chats, cue_get_chat

    struct ChatRow: Encodable {
        var key: String
        var about: String
        var messages: Int
        var updated: String
        var lastQuestion: String?
    }

    struct ChatLine: Encodable {
        var role: String
        var text: String
        var offered: [String]?
        var deck: String?
        var kept: Kept?
    }

    struct ChatDetail: Encodable {
        var key: String
        var about: String
        var messages: Int
        var shown: [ChatLine]
    }

    private func listChats() throws -> Outcome {
        let records = try context.fetch(FetchDescriptor<Conversation>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))
        let words = try allWords()
        var seen = Set<String>()
        var rows: [ChatRow] = []
        for record in records where seen.insert(record.key).inserted {
            let chat = try self.chat(record.key) ?? Chat()
            guard !chat.messages.isEmpty else { continue }
            rows.append(ChatRow(key: record.key, about: about(record.key, words: words), messages: chat.messages.count,
                                updated: Self.stamp(record.updatedAt),
                                lastQuestion: chat.messages.last { $0.role == .user }.map { String($0.text.prefix(200)) }))
        }
        return try reply(rows)
    }

    private func getChat(_ arguments: [String: Any]) throws -> Outcome {
        let key: String
        if let given = (arguments["key"] as? String)?.trimmingCharacters(in: .whitespaces), !given.isEmpty {
            key = given.lowercased() == Chats.wall ? Chats.wall : given.uppercased()
        } else if arguments["word"] != nil {
            key = try word(from: arguments).id.uuidString
        } else {
            key = Chats.wall
        }
        guard let chat = try self.chat(key), !chat.messages.isEmpty else {
            throw Problem("No Ask AI conversation for \(key == Chats.wall ? "the wall" : "that card") yet.")
        }
        let last = min(max(Self.integer(arguments["last"]) ?? 40, 1), 200)
        let lines = chat.messages.suffix(last).map { message in
            ChatLine(role: message.role.rawValue, text: message.text,
                     offered: message.offers.map { $0.map { "\($0.word): \($0.meaning)" } },
                     deck: message.deck.map { "\($0.title): \($0.names.joined(separator: ", "))" },
                     kept: message.note.map { Kept(question: $0.question, answer: $0.answer) })
        }
        return try reply(ChatDetail(key: key, about: about(key, words: try allWords()), messages: chat.messages.count,
                                    shown: lines))
    }

    /// A conversation as kept in the store: the messages of each record kept for it, oldest record first (two devices
    /// that began one apart keep two until the app joins them).
    private func chat(_ key: String) throws -> Chat? {
        let records = try context.fetch(FetchDescriptor<Conversation>(predicate: #Predicate { $0.key == key },
                                                                      sortBy: [SortDescriptor(\.createdAt)]))
        guard !records.isEmpty else { return nil }
        var seen = Set<UUID>()
        var joined = Chat()
        for record in records {
            let chat = record.data.flatMap { try? JSONDecoder().decode(Chat.self, from: $0) } ?? Chat()
            joined.messages += chat.messages.filter { seen.insert($0.id).inserted }
        }
        return joined
    }

    private func about(_ key: String, words: [Word]) -> String {
        if key == Chats.wall { return "the whole wall" }
        guard let id = UUID(uuidString: key), let word = words.first(where: { $0.id == id }) else {
            return "a card no longer on the wall"
        }
        return "the card “\(word.text)”"
    }

    // MARK: Cards

    private func allWords() throws -> [Word] {
        try context.fetch(FetchDescriptor<Word>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))
    }

    /// The card named by `id`, or else by `word`: its English, or what was typed for it, or a Chinese meaning.
    private func word(from arguments: [String: Any]) throws -> Word {
        if let id = (arguments["id"] as? String)?.trimmingCharacters(in: .whitespaces), !id.isEmpty {
            guard let uuid = UUID(uuidString: id),
                  let word = try context.fetch(FetchDescriptor<Word>(predicate: #Predicate { $0.id == uuid })).first
            else { throw Problem("No card with id \(id).") }
            return word
        }
        if let text = (arguments["word"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            let words = try allWords()
            if let word = words.first(where: { $0.text.caseInsensitiveCompare(text) == .orderedSame })
                ?? words.first(where: { $0.matches(text) }) {
                return word
            }
            throw Problem("No card for “\(text)”. Look for it with cue_list_words.")
        }
        throw Problem("Give the card's id (from cue_list_words) or its word.")
    }

    /// What was typed for the card, when it isn't the card's English.
    private func typed(_ word: Word) -> String? {
        guard let request = word.request, EntryStyle.key(request) != EntryStyle.key(word.text) else { return nil }
        return request
    }

    private func entryState(_ word: Word) -> String {
        if Lexicographer.shared.writing.contains(word.id) { return "being written" }
        if Lexicographer.shared.isWriting(word) {
            return word.isWorkedOnElsewhere ? "being written on another device" : "being written"
        }
        if Lexicographer.shared.failure(for: word) != nil { return "failed" }
        guard let entry = word.entry else { return "missing" }
        return entry.isFinal ? "written" : "written (an older kind, rewritten when its page opens)"
    }

    private func pictureState(_ word: Word) -> String {
        if Illustrator.shared.isDrawing(word) { return "being drawn" }
        if word.imageData != nil { return "drawn" }
        if word.isWorkedOnElsewhere { return "being drawn on another device" }
        return word.entry?.pictureIdea == nil ? "not yet" : "missing"
    }

    struct Review: Encodable {
        var due: String
        var recallChance: Double
        var lastReviewed: String?
        var rememberedLastTime: Bool?
        var stabilityDays: Double?
        var difficulty: Double?
    }

    private func review(of word: Word, at now: Date) -> Review {
        let state = word.recall
        let days = Self.daysUntilDue(word, at: now)
        return Review(due: days == 0 ? "now" : Self.stamp(DayEnd.shared.start(days, daysAfter: now)),
                      recallChance: Self.rounded(Recall.chance(of: state, since: word.createdAt, at: now)),
                      lastReviewed: state.map { Self.stamp($0.reviewedAt) },
                      rememberedLastTime: state.map { $0.forgotten != true },
                      stabilityDays: state.map { Self.rounded($0.stability) },
                      difficulty: state.map { Self.rounded($0.difficulty) })
    }

    /// The days until a card is due (`Recall.isDue`): none if it is now, one if it was added today.
    private static func daysUntilDue(_ word: Word, at now: Date) -> Int {
        guard !Recall.isDue(word.recall, since: word.createdAt, at: now) else { return 0 }
        guard let state = word.recall else { return 1 }
        return Recall.interval(of: state) - DayEnd.shared.days(from: state.reviewedAt, to: now)
    }

    /// How far through the day's words review is; past them, its ring goes round again, and this stays done.
    private static func progress(of today: Recall.Today) -> Double { today.rounds > 0 ? 1 : rounded(today.progress) }

    private var storeURL: URL? { container.configurations.first?.url }

    // MARK: Plumbing

    static var thisMac: String { Host.current().localizedName ?? "this Mac" }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()

    private func reply<T: Encodable>(_ value: T) throws -> Outcome {
        Outcome(content: [Self.text(String(decoding: try Self.encoder.encode(value), as: UTF8.self))])
    }

    static func text(_ text: String) -> [String: Any] { ["type": "text", "text": text] }

    static func stamp(_ date: Date) -> String { ConnectorTime.stamp(date) }

    static func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    static func integer(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber: number.intValue
        case let text as String: Int(text)
        default: nil
        }
    }

    /// YYYY-MM-DD (that midnight here), an ISO 8601 date-time, "today", or a span back from now: 12h, 7d, 2w, 3m.
    static func date(_ text: String, now: Date) -> Date? {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        if text == "today" { return Calendar.current.startOfDay(for: now) }
        if let match = text.wholeMatch(of: #/(\d+)\s*([hdwm])/#), let count = Double(match.1) {
            let unit: Double = switch match.2 {
            case "h": 3_600
            case "d": 86_400
            case "w": 7 * 86_400
            default: 30 * 86_400
            }
            return now.addingTimeInterval(-count * unit)
        }
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        day.timeZone = .current
        if let date = day.date(from: text) { return date }
        let full = ISO8601DateFormatter()
        if let date = full.date(from: text.uppercased()) { return date }
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return full.date(from: text.uppercased())
    }

    /// A picture as a JPEG of at most `longest` pixels a side, on white: the stored pictures are transparent PNGs.
    nonisolated static func jpeg(_ data: Data, longest: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: longest,
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let flat = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                   bytesPerRow: 0, space: space,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        flat.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        flat.fill(rect)
        flat.draw(image, in: rect)
        guard let flattened = flat.makeImage() else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, flattened,
                                   [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }
}

/// Times as the connector gives them: ISO 8601 in the Mac's time zone.
nonisolated enum ConnectorTime {
    nonisolated(unsafe) private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = .current
        return formatter
    }()

    static func stamp(_ date: Date) -> String { formatter.string(from: date) }
}
