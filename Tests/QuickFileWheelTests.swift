import XCTest
@testable import borkmarkr

/// The spinning wheel's model: a wrapping list, the top seat as the
/// selection, one `onSettle` per settle, `redeal` only while untouched.
@MainActor
final class QuickFileWheelTests: XCTestCase {

    private static func list(_ ids: [String], guess: Bool = true) -> [WheelEntry] {
        ids.enumerated().map { WheelEntry(.topic($0.element), mark: $0.offset == 0 && guess ? .guess : .none) }
    }

    private static let ten = list(["fitness", "ai", "sports", "health", "money", "art", "books", "cars", "comedy", "diy"])

    private final class Log { var settles: [WheelItem] = []; var confirms: [WheelItem] = []; var mores = 0 }

    private static func wheel(_ entries: [WheelEntry] = ten, mode: QuickFileWheel.Mode = .refine) -> (QuickFileWheel, Log) {
        let wheel = QuickFileWheel(entries: entries, mode: mode)
        let log = Log()
        wheel.onSettle = { log.settles.append($0) }
        wheel.onConfirm = { log.confirms.append($0) }
        wheel.onMore = { log.mores += 1 }
        return (wheel, log)
    }

    func testTheTopSeatIsTheSelectionAndSeatsRunOnFromIt() {
        let (wheel, _) = Self.wheel()
        XCTAssertEqual(wheel.position, 0)
        XCTAssertEqual(wheel.selection.item, .topic("fitness"))
        XCTAssertEqual(wheel.selection.mark, .guess)
        XCTAssertEqual((0..<QuickFileWheel.slabSeats).map(wheel.seatIndex), [0, 1, 2, 3, 4, 5, 6])
        XCTAssertFalse(wheel.touched)
    }

    func testTurningClockwiseBringsTheEntryBeforeToTheTopAndWraps() {
        let (wheel, log) = Self.wheel()
        wheel.turn(1)
        XCTAssertEqual(wheel.position, 9, "clockwise from the first entry wraps to the last")
        XCTAssertEqual(wheel.selection.item, .topic("diy"))
        XCTAssertEqual(wheel.seatIndex(1), 0)
        XCTAssertTrue(wheel.touched)
        wheel.turn(-3)
        XCTAssertEqual(wheel.position, 2)
        wheel.turn(-25)
        XCTAssertEqual(wheel.position, 7, "anticlockwise past the end comes round again")
        XCTAssertEqual(wheel.unwrapped, 27)
        XCTAssertEqual(wheel.entry(unwrapped: wheel.unwrapped).item, wheel.selection.item)
        XCTAssertTrue(log.settles.isEmpty, "turning alone never settles")
    }

    func testOneSettlePerSettleAndOnlyWhenItLandsSomewhereNew() {
        let (wheel, log) = Self.wheel()
        wheel.turn(-1); wheel.turn(-1); wheel.turn(1)
        XCTAssertTrue(wheel.settle())
        XCTAssertEqual(log.settles, [.topic("ai")])
        XCTAssertFalse(wheel.settle(), "a second settle without a turn is nothing")
        wheel.turn(-1); wheel.turn(1)
        XCTAssertFalse(wheel.settle(), "back where it last settled is nothing")
        XCTAssertEqual(log.settles.count, 1)
    }

    func testATapSpinsThatSeatToTheTopAndSettles() {
        let (wheel, log) = Self.wheel()
        wheel.spin(toSeat: 3)
        XCTAssertEqual(wheel.selection.item, .topic("health"))
        XCTAssertEqual(log.settles, [.topic("health")])
        wheel.spin(toSeat: 6)
        XCTAssertEqual(wheel.position, 9)
        wheel.spin(toSeat: 2)
        XCTAssertEqual(wheel.position, 1, "spinning wraps on round")
        XCTAssertEqual(log.settles.count, 3)
        XCTAssertTrue(log.confirms.isEmpty, "refine never files on its own")

        wheel.spin(toSeat: QuickFileWheel.allTopicsSeat)
        XCTAssertEqual(log.mores, 1)
        XCTAssertEqual(wheel.position, 1, "All topics is not in the list")
    }

    func testJumpTakesTheShortWayAndInsertsATopicTheListLacks() {
        let (wheel, log) = Self.wheel()
        wheel.jump(to: .topic("diy"))
        XCTAssertEqual(wheel.selection.item, .topic("diy"))
        XCTAssertEqual(wheel.unwrapped, -1, "one back, not nine on")
        wheel.jump(to: .topic("custom-1"))
        XCTAssertEqual(wheel.selection.item, .topic("custom-1"))
        XCTAssertEqual(wheel.entries.count, 11)
        XCTAssertEqual(wheel.entry(atSeat: -1).item, .topic("diy"))
        XCTAssertEqual(log.settles, [.topic("diy"), .topic("custom-1")])
        XCTAssertTrue(wheel.touched)
    }

    func testRedealOnlyWhileUntouched() {
        let (wheel, log) = Self.wheel()
        let late = Self.list(["health", "fitness", "ai"])
        XCTAssertTrue(wheel.redeal(late))
        XCTAssertEqual(wheel.selection.item, .topic("health"))
        XCTAssertEqual(wheel.position, 0)
        XCTAssertEqual(wheel.revision, 1)
        XCTAssertTrue(log.settles.isEmpty, "the host writes a redeal itself")
        XCTAssertFalse(wheel.redeal(late), "the same list again changes nothing")

        wheel.touch()
        XCTAssertFalse(wheel.redeal(Self.ten))
        XCTAssertEqual(wheel.selection.item, .topic("health"))
        XCTAssertEqual(wheel.revision, 1)
    }

    func testTheHubOpensAllTopicsOnlyWhenNotFiled() {
        let (filed, log) = Self.wheel()
        XCTAssertFalse(filed.confirm())
        XCTAssertEqual(log.mores, 0)

        let (unfiled, log2) = Self.wheel([WheelEntry(.unfiled)] + Self.list(["ai", "art"], guess: false))
        XCTAssertEqual(unfiled.selection.item, .unfiled)
        XCTAssertNil(unfiled.selection.item.topicID)
        XCTAssertTrue(unfiled.confirm())
        XCTAssertEqual(log2.mores, 1)
        unfiled.turn(-1)
        unfiled.settle()
        XCTAssertEqual(log2.settles, [.topic("ai")])
    }

    func testOnceFilesOnLandingAndFolds() {
        let (wheel, log) = Self.wheel(mode: .once)
        wheel.turn(-2)
        wheel.settle()
        XCTAssertTrue(log.confirms.isEmpty, "a drag in triage only moves")
        wheel.spin(toSeat: 1)
        XCTAssertEqual(log.confirms, [.topic("health")])
        XCTAssertTrue(wheel.isFolded)

        wheel.turn(1); wheel.spin(toSeat: 2); wheel.jump(to: .topic("ai")); wheel.confirm()
        XCTAssertEqual(wheel.selection.item, .topic("health"), "folded takes nothing")
        XCTAssertEqual(log.confirms.count, 1)

        wheel.unfold()
        XCTAssertTrue(wheel.confirm())
        XCTAssertEqual(log.confirms, [.topic("health"), .topic("health")])
    }

    func testMarksAndTheSpokenValue() {
        let (wheel, _) = Self.wheel()
        XCTAssertEqual(wheel.spokenValue, "Fitness, our guess, 1 of 10")
        wheel.step(1)
        XCTAssertEqual(wheel.spokenValue, "AI, 2 of 10")
        wheel.mark(.topic("ai"), as: .yours)
        XCTAssertEqual(wheel.spokenValue, "AI, filed by you, 2 of 10")
        XCTAssertEqual(QuickFileWheel(entries: []).selection.item, .unfiled, "never empty")
    }
}
