import XCTest
@testable import Cue

/// When a day of review ends, and what picking another hour does to the days: in New Zealand, whose clocks change at 2
/// and at 3 in the morning, two of the hours a day can end at.
@MainActor
final class DayEndTests: XCTestCase {
    private var zone: TimeZone!

    override func setUp() async throws {
        zone = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "Pacific/Auckland")!
    }

    override func tearDown() async throws { NSTimeZone.default = zone }

    private func at(_ text: String) -> Date {
        let parts = text.split { !$0.isNumber }.compactMap { Int($0) }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2],
                                                          hour: parts[3], minute: parts[4]))!
    }

    private func day(_ date: Date, _ end: DayEnd) -> String {
        let start = Calendar.current.dateComponents([.month, .day], from: end.start(of: date))
        return "\(start.month!)-\(start.day!)"
    }

    func testFourUntilOneIsPicked() {
        let end = DayEnd()
        XCTAssertEqual(end.hour, 4)
        XCTAssertEqual(day(at("2026-12-22 03:59"), end), "12-21")
        XCTAssertEqual(day(at("2026-12-22 04:00"), end), "12-22")
        XCTAssertEqual(end.start(of: at("2026-12-22 17:00")), at("2026-12-22 04:00"))
        XCTAssertEqual(end.end(of: at("2026-12-22 17:00")), at("2026-12-23 04:00"))
        XCTAssertEqual(end.end(of: at("2026-12-23 03:59")), at("2026-12-23 04:00"))
        XCTAssertEqual(end.end(of: at("2026-12-31 23:00")), at("2027-01-01 04:00"))
    }

    /// Picked in the day: last night's reviews stay on the day they counted for, today goes on as it was, and ends anew.
    func testPickedInTheDay() {
        for hour in [0, 1, 2, 3, 5, 6] {
            let end = DayEnd()
            end.pick(hour, at: at("2026-12-22 17:00"))
            XCTAssertEqual(end.hour, hour)
            XCTAssertEqual(day(at("2026-12-22 02:30"), end), "12-21", "\(hour)")
            XCTAssertEqual(day(at("2026-12-22 04:30"), end), "12-22", "\(hour)")
            XCTAssertEqual(end.start(of: at("2026-12-22 18:00")), at("2026-12-22 04:00"), "\(hour)")
            let next = at("2026-12-23 0\(hour):00")
            XCTAssertEqual(end.end(of: at("2026-12-22 18:00")), next, "\(hour)")
            XCTAssertEqual(day(next.addingTimeInterval(-1), end), "12-22", "\(hour)")
            XCTAssertEqual(end.start(of: next), next, "\(hour)")
            XCTAssertEqual(end.start(of: at("2026-12-25 12:00")), at("2026-12-25 0\(hour):00"), "\(hour)")
        }
    }

    /// An earlier hour picked after it: the day is over there and then, with what was reviewed in it.
    func testEndsTheDayAtOnce() {
        let end = DayEnd()
        let now = at("2026-12-23 02:00")
        end.pick(1, at: now)
        XCTAssertEqual(day(at("2026-12-23 01:30"), end), "12-22")
        XCTAssertEqual(end.start(of: now), now)
        XCTAssertEqual(day(now, end), "12-23")
        XCTAssertEqual(end.end(of: now), at("2026-12-24 01:00"))
        // Taken back a minute later, as if nothing had been picked.
        end.pick(4, at: at("2026-12-23 02:01"))
        XCTAssertEqual(end.start(of: at("2026-12-23 02:02")), at("2026-12-22 04:00"))
        XCTAssertEqual(end.end(of: at("2026-12-23 02:02")), at("2026-12-23 04:00"))
        XCTAssertEqual(day(at("2026-12-21 02:00"), end), "12-20")
    }

    /// A later hour picked once the day has ended: it goes on after all, with what was reviewed since.
    func testTheDayGoesOn() {
        let end = DayEnd()
        end.pick(0, at: at("2026-12-20 17:00"))
        XCTAssertEqual(day(at("2026-12-23 00:10"), end), "12-23")
        end.pick(2, at: at("2026-12-23 00:30"))
        XCTAssertEqual(day(at("2026-12-23 00:10"), end), "12-22")
        XCTAssertEqual(end.start(of: at("2026-12-23 00:31")), at("2026-12-22 00:00"))
        XCTAssertEqual(end.end(of: at("2026-12-23 00:31")), at("2026-12-23 02:00"))
        XCTAssertEqual(end.start(of: at("2026-12-23 02:00")), at("2026-12-23 02:00"))
        // The night before counted for the day midnight had begun.
        XCTAssertEqual(day(at("2026-12-22 01:00"), end), "12-22")
        XCTAssertEqual(day(at("2026-12-21 23:59"), end), "12-21")
    }

    /// The clocks go forward at 2 on 27 September 2026, to 3; and back at 3 on 5 April 2026, to 2.
    func testDaysTheClocksChange() {
        for hour in DayEnd.hours {
            let end = DayEnd()
            end.pick(hour, at: at("2026-01-10 12:00"))
            for date in ["2026-09-27", "2026-04-05"] {
                let before = end.start(of: at("\(date) 12:00").addingTimeInterval(-86_400))
                let start = end.start(of: at("\(date) 12:00"))
                XCTAssertEqual(end.end(of: before), start, "\(date) at \(hour)")
                XCTAssertEqual(Calendar.current.component(.hour, from: start),
                               date == "2026-09-27" && hour == 2 ? 3 : hour, date)
                XCTAssertEqual(end.start(of: start.addingTimeInterval(-1)), before, "\(date) at \(hour)")
            }
        }
    }

    /// Picked on the very hour the day would have begun by it, having begun already: it doesn't begin again.
    func testPickedOnTheHour() {
        let end = DayEnd()
        end.pick(3, at: at("2026-12-22 17:00"))
        end.pick(4, at: at("2026-12-23 04:00"))
        XCTAssertEqual(end.start(of: at("2026-12-23 04:00")), at("2026-12-23 03:00"))
        XCTAssertEqual(end.start(of: at("2026-12-23 12:00")), at("2026-12-23 03:00"))
        XCTAssertEqual(end.end(of: at("2026-12-23 12:00")), at("2026-12-24 04:00"))
    }

    /// Whatever is picked and whenever, days follow one another without a gap or an overlap, each beginning on its date;
    /// and a pick changes no day but the one it is made in.
    func testAnyPicks() {
        var seed: UInt64 = 20_261_222
        func random(_ below: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(below))
        }
        for _ in 0..<150 {
            let end = DayEnd()
            let first = at("2026-09-24 00:00")
            var now = first
            for _ in 0..<6 {
                // Mostly at night, some minutes or days apart.
                now = now.addingTimeInterval(Double(random(2) == 0 ? random(90) * 60 : random(3 * 24 * 60) * 60))
                let moments = stride(from: 0, to: 12 * 96, by: 1).map { first.addingTimeInterval(Double($0) * 900) }
                    .filter { $0 < now }
                let before = moments.map { (day($0, end), $0) }
                let today = end.start(of: now), hour = random(7)
                let was = day(now, end)
                end.pick(hour, at: now)
                XCTAssertEqual(end.hour, hour)
                for (was, moment) in before where moment < today { XCTAssertEqual(day(moment, end), was) }
                // The day it was may go on, or be over; or, over by the hour before, the day before it goes on.
                if !(end.start(of: now) < today) { XCTAssertEqual(day(today, end), was) }
            }
            var last = end.start(of: first)
            for step in 1..<(14 * 96) {
                let moment = first.addingTimeInterval(Double(step) * 900)
                let start = end.start(of: moment)
                XCTAssertLessThanOrEqual(start, moment)
                XCTAssertGreaterThanOrEqual(start, last)
                if start != last {
                    let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: last),
                                                               to: Calendar.current.startOfDay(for: start)).day
                    XCTAssertEqual(days, 1, "\(last) to \(start)")
                    last = start
                }
                if !(moment < now) {
                    let next = end.end(of: moment)
                    XCTAssertGreaterThan(next, moment)
                    XCTAssertEqual(end.start(of: next), next)
                    XCTAssertEqual(end.start(of: next.addingTimeInterval(-1)), start)
                }
            }
        }
    }

    /// Worked out for every word each time the days are counted: a thousand in well under a frame's time or two.
    func testFast() {
        let end = DayEnd()
        end.pick(1, at: at("2026-12-22 17:00"))
        let now = at("2026-12-23 12:00")
        let started = ContinuousClock.now
        for index in 0..<1_000 { _ = end.start(of: now.addingTimeInterval(Double(-index) * 4_000)) }
        let took = started.duration(to: .now)
        print("a thousand days worked out in", took)
        XCTAssertLessThan(took, .milliseconds(60))
    }
}
