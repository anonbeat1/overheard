import XCTest
import SwiftUI
@testable import Overheard

final class MeetingWrappedTests: XCTestCase {
    let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }()

    func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    func testCalendarYearAndOngoingBookings() throws {
        let now = date(2026, 12, 23, 12)
        let range = try XCTUnwrap(WrappedStats.interval(year: 2026, now: now, calendar: cal))
        XCTAssertEqual(range.start, date(2026, 1, 1))
        XCTAssertEqual(range.end, now)
        XCTAssertNil(WrappedStats.interval(year: 2027, now: now, calendar: cal))
        let previous = try XCTUnwrap(WrappedStats.interval(year: 2025, now: now, calendar: cal))
        XCTAssertEqual(previous.end, range.start)
        var s = WrappedStats()
        for start in [date(2025, 12, 31, 23), range.start, date(2026, 12, 23, 11), now, date(2026,12,24)] {
            s.add(.init(start: start, end: start.addingTimeInterval(7200)), in: range, calendar: cal)
        }
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(s.seconds, 10800)
        XCTAssertEqual(s.longest, 7200)
    }

    func testFiltersAndRepeatedBookings() throws {
        let range = try XCTUnwrap(WrappedStats.interval(year: 2026, now: date(2027,1,1), calendar: cal))
        var s = WrappedStats()
        let a = date(2026,1,5,10), b = date(2026,1,5,11)
        for event in [WrappedStats.Booking(start: a, end: b, free: true),
                      .init(start: a, end: b, allDay: true), .init(start: a, end: b, declined: true),
                      .init(start: a, end: b, cancelled: true), .init(start: b, end: a)] {
            s.add(event, in: range, calendar: cal)
        }
        XCTAssertNil(s.peak)
        for day in [5, 12, 13] {
            s.add(.init(start: date(2026,1,day,10), end: date(2026,1,day,11)), in: range, calendar: cal)
        }
        XCTAssertEqual(s.count, 3)
        XCTAssertEqual(s.peak, 1)
        XCTAssertEqual(s.seconds, 10800)
    }

    func testCalendarShareContract() throws {
        let demo = WrappedStats(count: 192, seconds: 406800, longest: 9540, weekdays: [0,20,90,42,30,10,0])
        let link = try XCTUnwrap(demo.shareURL(year: 2025, variant: 2))
        XCTAssertEqual(link.absoluteString, "https://getoverheard.dev/wrapped/#v1.c.song.2025.192.406800000.9540000.0.20.90.42.30.10.0")
        XCTAssertNil(WrappedStats().shareURL(year: 2026, variant: 0))
    }

    func testJokeThresholdsAndTimeBases() {
        let demo = WrappedStats(count: 192, seconds: 406800, longest: 9540)
        XCTAssertEqual(demo.jokes, [.movie, .nap, .song, .horror])
        XCTAssertEqual(WrappedJoke.movie.plays(demo), 67)
        XCTAssertEqual(WrappedJoke.nap.plays(demo), 339)
        XCTAssertEqual(WrappedJoke.song.plays(demo), 26)
        XCTAssertEqual(WrappedStats(count: 4, seconds: 1199, longest: 354).jokes, [.speed, .horror])
        XCTAssertEqual(WrappedStats(count: 4, seconds: 1200, longest: 355).jokes, [.nap, .song, .horror])
        XCTAssertEqual(WrappedJoke.movie.plays(WrappedStats(seconds: 6059)), 0)
        XCTAssertEqual(WrappedJoke.movie.plays(WrappedStats(seconds: 6060)), 1)
    }

    @MainActor func testPoster() throws {
        let s = WrappedStats(count: 192, seconds: 406800, longest: 9540, weekdays: [0,20,90,42,30,10,0])
        for variant in s.jokes.indices {
            let poster = ImageRenderer(content: WrappedPoster(stats: s, year: 2026, variant: variant))
            poster.scale = 2.5
            try check(poster.cgImage, width: 1080, height: 1080, name: "poster-\(variant)")
        }
        XCTAssertEqual(s.sceneIDs, [0,1,5,2,6,3,7,4])
        XCTAssertEqual(WrappedStats(count: 1, seconds: 200, longest: 200).sceneIDs, [0,1,2,3,4])
        for page in s.sceneIDs {
            let scene = WrappedScene(stats: s, year: 2026, index: page, active: true, motion: false)
            let renderer = ImageRenderer(content: scene.frame(width: 1280, height: 800))
            try check(renderer.cgImage, width: 1280, height: 800, name: "scene-\(page)")
        }
        let button = ImageRenderer(content: WrappedLaunchButton {}.frame(width: 336).background(.black))
        try check(button.cgImage, width: 336, height: 52, name: "button")
    }

    private func check(_ input: CGImage?, width: Int, height: Int, name: String) throws {
        let image = try XCTUnwrap(input)
        XCTAssertEqual(image.width, width)
        XCTAssertEqual(image.height, height)
        if let dir = ProcessInfo.processInfo.environment["WRAPPED_PREVIEW_DIR"] {
            let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}
