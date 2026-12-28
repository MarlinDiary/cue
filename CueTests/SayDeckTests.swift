import XCTest
@testable import Cue

/// The words to say aloud: in which order they are gone through, on and back, where that goes on, and what a mark does.
final class SayDeckTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 820_000_000)

    /// Words "0" to "24": two pages and a half.
    private func deck(_ heard: [String: SayDeck.Heard] = [:], begun: Date = .distantPast) -> SayDeck {
        SayDeck(cards: (0 ..< 25).map { card("\($0)") }, heard: heard, begun: begun)
    }

    private func card(_ word: String, chinese: String = "") -> SayDeck.Card {
        SayDeck.Card(word: word, ipa: "", chinese: chinese, trap: "", example: "", exampleChinese: "", family: [])
    }

    private func next(of run: SayRun) -> String? { run.following.map { run.words[$0] } }

    /// Goes on word by word, a second each, and gives which they were.
    @discardableResult
    private func goOn(_ run: inout SayRun, _ count: Int = .max, from time: Date? = nil) -> [String] {
        var said: [String] = []
        while said.count < count, let word = run.goOn(at: (time ?? start).addingTimeInterval(Double(said.count))) {
            said.append(word)
        }
        return said
    }

    @discardableResult
    private func goBack(_ run: inout SayRun, _ count: Int) -> [String] { (0 ..< count).compactMap { _ in run.goBack(at: start) } }

    private func names(_ places: Range<Int>) -> [String] { places.map(String.init) }

    func testAllAreReadInTheirOrder() {
        var run = SayRun(deck())
        XCTAssertEqual(goOn(&run), names(0 ..< 25))
        XCTAssertNil(run.following)
        XCTAssertTrue(run.words.allSatisfy(run.isRead))
        XCTAssertTrue(run.deck.missed.isEmpty)
        // Opened once more, there is nothing left; but one left among them is gone on from.
        XCTAssertNil(SayRun(run.deck).following)
        XCTAssertEqual(next(of: SayRun(run.deck, from: "7")), "7")
    }

    /// The word touched is where one is, whether before the others read or after them, and on and back are the ones beside it
    /// ("我选择某一个中间的单词播放，那它前一个单词不应该是播放的刚刚那个单词的前一个吗").
    func testOnAndBackAreBesideTheWordTouched() {
        for touch in [{ $0.mark($1, at: $2) }, { $0.come(to: $1, at: $2) }] as [(inout SayRun, String, Date) -> Void] {
            var run = SayRun(deck())
            goOn(&run, 6)
            touch(&run, "12", start + 9)
            XCTAssertEqual(run.word, "12")
            XCTAssertTrue(run.isRead("12"))
            XCTAssertEqual(goBack(&run, 2), ["11", "10"])
            touch(&run, "12", start + 9)
            XCTAssertEqual(goOn(&run, 2), ["13", "14"])
            // Before it all have been read: they are gone through none the less.
            touch(&run, "2", start + 9)
            XCTAssertEqual(goOn(&run, 2), ["3", "4"])
            touch(&run, "2", start + 9)
            XCTAssertEqual(goBack(&run, 9), ["1", "0"])
            touch(&run, "24", start + 9)
            XCTAssertEqual(goBack(&run, 1), ["23"])
        }
    }

    /// Going on passes over nothing, be it read or marked already.
    func testGoingOnPassesOverNothing() {
        var before = deck()
        for word in ["3", "4", "8"] { before.wasRead(word, at: start) }
        before.mark("6", at: start)
        var run = SayRun(before)
        XCTAssertEqual(goOn(&run, 10), names(0 ..< 10))
    }

    func testTheyGoOnWhereTheyWereLeft() {
        var run = SayRun(deck())
        goOn(&run, 12)
        run = SayRun(run.deck, from: "12")
        XCTAssertEqual(next(of: run), "12")
        XCTAssertEqual(run.word, "11")
        XCTAssertEqual(goBack(&run, 1), ["10"])
        // Among those read already, or after some that were passed over, they go on there all the same.
        XCTAssertEqual(next(of: SayRun(run.deck, from: "4")), "4")
        XCTAssertEqual(next(of: SayRun(run.deck, from: "20")), "20")
        XCTAssertEqual(SayRun(run.deck, from: "20").word, "19")
        // The place wasn't kept, or is of a word there isn't any more.
        for left in ["", "gone"] {
            XCTAssertEqual(next(of: SayRun(run.deck, from: left)), "12")
            XCTAssertNil(SayRun(run.deck, from: left).word)
        }
        // Before the first there is none.
        XCTAssertNil(SayRun(deck(), from: "0").word)
        XCTAssertNil(SayRun(deck(), from: "0").previous)
    }

    /// After the last word come those passed over, from the first of them on.
    func testAfterTheLastComesTheFirstNotReadYet() {
        var run = SayRun(deck())
        goOn(&run, 4)
        run.goOn(from: 10 ..< 20)
        XCTAssertEqual(goOn(&run, 15), names(10 ..< 25))
        XCTAssertEqual(run.previous, 23)
        XCTAssertEqual(goOn(&run, 6), names(4 ..< 10))
        XCTAssertTrue(run.words.allSatisfy(run.isRead))
        run.mark("24", at: start)
        XCTAssertNil(run.following)
    }

    /// Scrolled by hand to where the word one is at isn't, they go on from what is there now.
    func testGoingOnFromWhatIsOnTheScreen() {
        var run = SayRun(deck())
        goOn(&run, 13)
        // The word one is at is there: nothing changes, be it the last there.
        for screen in [10 ..< 20, 3 ..< 13, 12 ..< 22] {
            run.goOn(from: screen)
            XCTAssertEqual(run.word, "12")
            XCTAssertEqual(next(of: run), "13")
        }
        // On a page none of which has been read, from its first word; the one before that is the one over it.
        run.goOn(from: 20 ..< 30)
        XCTAssertNil(run.word)
        XCTAssertEqual(next(of: run), "20")
        XCTAssertEqual(run.previous, 19)
        // On one read in part, from the first that hasn't been; on one read to its end, from its first.
        run.goOn(from: 10 ..< 20)
        XCTAssertEqual(next(of: run), "13")
        run.goOn(from: 0 ..< 10)
        XCTAssertEqual(goOn(&run, 11), names(0 ..< 11))
        // There is nothing on the screen yet, or nothing there is.
        run.goOn(from: 3 ..< 3)
        run.goOn(from: 30 ..< 40)
        XCTAssertEqual(run.word, "10")
        XCTAssertEqual(next(of: run), "11")
        // A page that has just come, with the next word on it, is where one is.
        goOn(&run, 9)
        run.leave()
        run.goOn(from: 20 ..< 30)
        XCTAssertEqual(next(of: run), "20")
        // At the end of all of them, once they have been scrolled back.
        goOn(&run)
        run.goOn(from: 10 ..< 20)
        XCTAssertEqual(goOn(&run, 2), ["10", "11"])
    }

    /// Scrolled back by hand, they go back from the last word there; scrolled on, from the word one is at.
    func testGoingBackFromWhatIsOnTheScreen() {
        var run = SayRun(deck())
        goOn(&run, 23)
        for screen in [20 ..< 30, 13 ..< 23, 22 ..< 25] {
            run.goBack(from: screen)
            XCTAssertEqual(run.previous, 21)
        }
        run.goBack(from: 0 ..< 10)
        XCTAssertEqual(goBack(&run, 2), ["9", "8"])
        run.goBack(from: 10 ..< 20)
        XCTAssertEqual(goBack(&run, 1), ["7"])
        run.goBack(from: 3 ..< 3)
        XCTAssertEqual(goBack(&run, 1), ["6"])
    }

    /// Moved by less than its height, a list was only looked at.
    func testAListMovedALittle() {
        var run = SayRun(deck())
        goOn(&run, 13)
        for screen in [13 ..< 18, 17 ..< 22, 7 ..< 12, 3 ..< 8] {
            run.goOn(from: screen, reach: 5)
            run.goBack(from: screen, reach: 5)
            XCTAssertEqual(run.word, "12")
        }
        run.goOn(from: 18 ..< 23, reach: 5)
        XCTAssertEqual(next(of: run), "18")
        goOn(&run, 1)
        run.goBack(from: 8 ..< 13, reach: 5)
        XCTAssertEqual(run.previous, 12)
        run.goOn(from: 2 ..< 7, reach: 5)
        XCTAssertEqual(next(of: run), "2")
    }

    func testThePages() {
        let run = SayRun(deck())
        XCTAssertEqual(run.pages, 3)
        XCTAssertEqual((0 ..< 3).map { Array(run.words(on: $0)) }, [names(0 ..< 10), names(10 ..< 20), names(20 ..< 25)])
        XCTAssertEqual(SayRun(missedIn: deck()).pages, 0)
    }

    /// A tap marks a word, the next takes the mark off. Either way it has been read.
    func testAMarkGoesOnAndOff() {
        var run = SayRun(deck())
        run.mark("3", at: start)
        XCTAssertEqual(run.deck.heard["3"], SayDeck.Heard(misses: 1, standing: .missed, last: start))
        goOn(&run, 2)
        run.mark("3", at: start + 9)
        XCTAssertEqual(run.deck.heard["3"], SayDeck.Heard(misses: 1, standing: .right, last: start + 9))
        XCTAssertFalse(run.deck.isMissed("3"))
        XCTAssertEqual(run.word, "3")
        run.mark("3", at: start + 10)
        XCTAssertEqual(run.deck.heard["3"], SayDeck.Heard(misses: 2, standing: .missed, last: start + 10))
    }

    /// Each touch goes one word further back, however long ago the last was read; and on again, one after another.
    func testGoingBackGoesFurtherBackEveryTime() {
        var run = SayRun(deck())
        goOn(&run, 14)
        XCTAssertEqual(run.word, "13")
        XCTAssertEqual(goBack(&run, 6), ["12", "11", "10", "9", "8", "7"])
        XCTAssertEqual(run.word, "7")
        XCTAssertTrue(run.isRead("8"))
        XCTAssertEqual(goOn(&run, 3), ["8", "9", "10"])
        XCTAssertEqual(goBack(&run, 2), ["9", "8"])
        XCTAssertEqual(goOn(&run, 7), names(9 ..< 16))
        // No further than the first.
        XCTAssertEqual(goBack(&run, 99), Array(names(0 ..< 15).reversed()))
        XCTAssertNil(run.previous)
        XCTAssertNil(run.goBack(at: start))
        XCTAssertEqual(goOn(&run), names(1 ..< 25))
        XCTAssertNil(run.following)
    }

    /// On a page that has just come one is at no word yet: the one before is that above the next.
    func testBackFromNoWordIsTheLineAbove() {
        var run = SayRun(deck())
        XCTAssertNil(run.previous)
        XCTAssertNil(SayRun(missedIn: deck()).previous)
        goOn(&run, 10)
        run.leave()
        XCTAssertNil(run.word)
        XCTAssertEqual(next(of: run), "10")
        XCTAssertEqual(run.goBack(at: start), "9")
        XCTAssertEqual(run.goOn(at: start), "10")
    }

    func testBackOnceAllHaveBeenRead() {
        var run = SayRun(deck())
        goOn(&run)
        XCTAssertNil(run.goOn(at: start))
        XCTAssertEqual(goBack(&run, 2), ["23", "22"])
        XCTAssertEqual(goOn(&run), ["23", "24"])
        XCTAssertNil(run.following)
        // Opened again, one is at none, and back is the last.
        run = SayRun(run.deck)
        XCTAssertEqual(run.goBack(at: start), "24")
        XCTAssertNil(run.following)
    }

    func testReadingTakesNoMarkOff() {
        var run = SayRun(deck())
        goOn(&run, 2)
        run.mark("1", at: start + 5)
        run.startOver(at: start + 60)
        goOn(&run, from: start + 61)
        XCTAssertEqual(run.deck.missed, ["1"])
    }

    func testTheMarkedOnesAreGoneThroughOnTheirOwn() {
        var deck = deck()
        for (at, word) in ["8", "2", "19"].enumerated() { deck.mark(word, at: start + Double(at)) }
        var run = SayRun(missedIn: deck)
        XCTAssertEqual(run.words, ["19", "2", "8"])
        XCTAssertEqual(goOn(&run, from: start + 60), ["19", "2", "8"])
        XCTAssertNil(run.following)
        XCTAssertEqual(goBack(&run, 9), ["2", "19"])
        // Neither their order nor what has been read of all the words changes by it.
        XCTAssertEqual(run.deck.heard, deck.heard)
        XCTAssertEqual(SayRun(missedIn: run.deck).words, ["19", "2", "8"])
    }

    /// Whose mark is taken off stays where it is, and is come to like the others, until the marked ones are asked for again.
    func testAMarkTakenOffAmongTheMarkedOnes() {
        var deck = deck()
        for (at, word) in ["8", "2", "19"].enumerated() { deck.mark(word, at: start + Double(at)) }
        var run = SayRun(missedIn: deck)
        run.mark("2", at: start + 5)
        XCTAssertEqual(run.word, "2")
        XCTAssertTrue(run.isRead("2"))
        XCTAssertFalse(run.isRead("8"))
        XCTAssertEqual(run.words, ["19", "2", "8"])
        XCTAssertEqual(goBack(&run, 9), ["19"])
        XCTAssertEqual(goOn(&run), ["2", "8"])
        // Scrolled by hand to others, they go on from the first of those still marked.
        goBack(&run, 9)
        run.goOn(from: 1 ..< 3)
        XCTAssertEqual(next(of: run), "8")
        XCTAssertEqual(SayRun(missedIn: run.deck).words, ["19", "8"])
        for word in ["19", "8"] { run.mark(word, at: start + 10) }
        XCTAssertTrue(SayRun(missedIn: run.deck).words.isEmpty)
        XCTAssertNil(SayRun(missedIn: run.deck).following)
    }

    func testBegunAgainAllAreReadAndTheMarksStay() {
        var run = SayRun(deck())
        goOn(&run)
        run.mark("6", at: start)
        run.startOver(at: start + 100)
        XCTAssertNil(run.word)
        XCTAssertEqual(next(of: run), "0")
        XCTAssertFalse(run.words.contains(where: run.isRead))
        XCTAssertEqual(run.deck.missed, ["6"])
        // Opened again halfway, with when they were begun, they go on in this round.
        goOn(&run, 5, from: start + 101)
        let later = SayDeck(cards: run.words.map { run.deck.cards[$0]! }, heard: run.deck.heard, begun: run.deck.begun)
        XCTAssertEqual(next(of: SayRun(later)), "5")
        XCTAssertEqual(goOn(&run, from: start + 110), names(5 ..< 25))
    }

    /// Reset, all is as before the first word was ever read, whatever had been marked and begun again before.
    func testResetNoneIsReadOrMarked() {
        var run = SayRun(deck())
        goOn(&run)
        for word in ["3", "8"] { run.mark(word, at: start + 30) }
        run.startOver(at: start + 60)
        goOn(&run, 12, from: start + 61)
        var deck = run.deck
        deck.reset()
        XCTAssertTrue(deck.heard.isEmpty)
        XCTAssertTrue(SayRun(missedIn: deck).words.isEmpty)
        run = SayRun(deck)
        XCTAssertNil(run.word)
        XCTAssertNil(run.previous)
        XCTAssertFalse(run.words.contains(where: run.isRead))
        // One read by a clock that has been put back since counts all the same.
        XCTAssertEqual(goOn(&run, 3, from: start), ["0", "1", "2"])
        XCTAssertTrue(run.isRead("2"))
        XCTAssertEqual(goOn(&run, from: start), names(3 ..< 25))
    }

    /// As the words were kept until 2026-12-27, one said right after it had been said wrong stood by itself.
    func testARecordOfOldCanBeRead() throws {
        let kept = #"{"1":{"misses":2,"standing":"once","last":1},"2":{"misses":1,"standing":"missed","last":2},"#
            + #""3":{"misses":0,"standing":"right","last":3}}"#
        let deck = deck(try JSONDecoder().decode([String: SayDeck.Heard].self, from: Data(kept.utf8)))
        XCTAssertEqual(deck.missed, ["2"])
        XCTAssertEqual(["0", "1", "2", "3", "4"].map(deck.isRead), [false, true, true, true, false])
        var run = SayRun(deck)
        run.mark("1", at: start)
        XCTAssertEqual(run.deck.heard["1"], SayDeck.Heard(misses: 3, standing: .missed, last: start))
    }

    func testWhatAWordMeansWithAndWithoutItsPartsOfSpeech() {
        let senses = card("exhibit", chinese: "v. 展示  n. 展品").senses
        XCTAssertEqual(senses.map(\.part), ["v.", "n."])
        XCTAssertEqual(senses.map(\.chinese), ["展示", "展品"])
        XCTAssertEqual(["n. 合唱团", "v. 展示  n. 展品", "n. 怀疑  v. 怀疑", "合唱团"].map { card("", chinese: $0).meaning },
                       ["合唱团", "展示；展品", "怀疑", "合唱团"])
    }
}
