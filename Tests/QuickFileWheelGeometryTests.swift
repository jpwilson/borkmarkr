import XCTest
@testable import borkmarkr

/// The spinning wheel's continuous geometry: at every seat it is exactly the
/// dial's seat geometry, between seats it stays on the ring, and the slabs
/// fade under "All topics" at 10:30 and nowhere else.
final class QuickFileWheelGeometryTests: XCTestCase {

    private let diameters: [CGFloat] = [232, 262, 300, 340, 360]

    func testContinuousLabelPointMatchesSeats() {
        for d in diameters {
            let g = QuickFileDialGeometry(diameter: d)
            for seat in 0..<8 {
                let degrees = Double(seat) * 45
                XCTAssertEqual(g.labelRadius(degrees: degrees), g.labelRadius(seat: seat), accuracy: 0.0001)
                XCTAssertEqual(g.labelPoint(degrees: degrees).x, g.labelPoint(seat: seat).x, accuracy: 0.0001)
                XCTAssertEqual(g.labelPoint(degrees: degrees).y, g.labelPoint(seat: seat).y, accuracy: 0.0001)
                XCTAssertEqual(g.liftOffset(degrees: degrees).width, g.liftOffset(seat: seat).width, accuracy: 0.0001)
                XCTAssertEqual(g.liftOffset(degrees: degrees).height, g.liftOffset(seat: seat).height, accuracy: 0.0001)
                // A full turn round lands in the same place.
                XCTAssertEqual(g.labelPoint(degrees: degrees + 360).x, g.labelPoint(seat: seat).x, accuracy: 0.0001)
                XCTAssertEqual(g.labelPoint(degrees: degrees - 360).y, g.labelPoint(seat: seat).y, accuracy: 0.0001)
            }
        }
    }

    /// Between seats a label stays inside its slab's band and on the slab
    /// under it, so a label travelling with the finger never leaves the ring.
    func testBetweenSeatsTheLabelStaysOnTheRing() {
        let g = QuickFileDialGeometry(diameter: 300)
        for degrees in stride(from: 0.0, to: 360, by: 7.5) {
            let r = g.distance(g.labelPoint(degrees: degrees))
            XCTAssertGreaterThanOrEqual(r, 117.5 * g.scale - 0.001)
            XCTAssertLessThanOrEqual(r, 124.5 * g.scale + 0.001)
            XCTAssertGreaterThan(r, g.inner)
            XCTAssertLessThan(r, g.outer)
            let lift = g.liftOffset(degrees: degrees)
            XCTAssertEqual(hypot(lift.width, lift.height), g.lift, accuracy: 0.001)
        }
    }

    func testFadeSectorIsTheAllTopicsSeat() {
        XCTAssertEqual(QuickFileDialGeometry.visibility(degrees: 315), 0)
        XCTAssertEqual(QuickFileDialGeometry.visibility(degrees: -45), 0)
        XCTAssertEqual(QuickFileDialGeometry.fadeScale(degrees: 315), 0.9, accuracy: 0.0001)
        // Every resting slab seat is fully drawn.
        for seat in 0..<7 {
            XCTAssertEqual(QuickFileDialGeometry.visibility(degrees: Double(seat) * 45), 1, "seat \(seat)")
            XCTAssertEqual(QuickFileDialGeometry.fadeScale(degrees: Double(seat) * 45), 1)
        }
        // Halfway under, from either side, alike; and it only ever grows away from 10:30.
        XCTAssertEqual(QuickFileDialGeometry.visibility(degrees: 292.5),
                       QuickFileDialGeometry.visibility(degrees: 337.5), accuracy: 0.0001)
        XCTAssertGreaterThan(QuickFileDialGeometry.visibility(degrees: 292.5), 0)
        XCTAssertLessThan(QuickFileDialGeometry.visibility(degrees: 292.5), 1)
        var last = 0.0
        for offset in stride(from: 0.0, through: 45, by: 1) {
            let v = QuickFileDialGeometry.visibility(degrees: 315 + offset)
            XCTAssertGreaterThanOrEqual(v, last)
            XCTAssertEqual(v, QuickFileDialGeometry.visibility(degrees: 315 - offset), accuracy: 0.0001)
            last = v
        }
    }

    /// A tap on a ring caught mid-turn hits the slab under the finger; the
    /// fixed "All topics" slab is never turned away.
    func testATapOnATurnedRingHitsTheSlabUnderIt() {
        let g = QuickFileDialGeometry(diameter: 300)
        for seat in 0..<7 {
            for turned in [-20.0, 0, 20] {
                let at = g.point(degrees: Double(seat) * 45 + turned, radius: g.labelRadius(seat: seat))
                let region = g.region(at: at, turned: turned)
                if g.region(at: at) == .seat(7) {
                    XCTAssertEqual(region, .seat(7))
                } else {
                    XCTAssertEqual(region, .seat(seat), "seat \(seat) turned \(turned)")
                }
            }
        }
        XCTAssertEqual(g.region(at: g.labelPoint(seat: 7), turned: 20), .seat(7))
        XCTAssertEqual(g.region(at: g.centre, turned: 20), .hub)
    }

    func testTheSlabShapeAtASeatIsTheSeatsShape() {
        let g = QuickFileDialGeometry(diameter: 300)
        let rect = CGRect(x: 0, y: 0, width: 300, height: 300)
        for seat in 0..<8 {
            let a = QuickFileSlab(seat: seat, geometry: g).path(in: rect).boundingRect
            let b = QuickFileSlab(degrees: Double(seat) * 45, geometry: g).path(in: rect).boundingRect
            XCTAssertEqual(a, b)
        }
    }

    @MainActor
    func testAFlickCarriesAtMostSixDetents() {
        XCTAssertEqual(QuickFileWheelView.flickDetents(0), 0)
        XCTAssertEqual(QuickFileWheelView.flickDetents(100), 0)
        XCTAssertEqual(QuickFileWheelView.flickDetents(600), 2)
        XCTAssertEqual(QuickFileWheelView.flickDetents(-600), -2)
        XCTAssertEqual(QuickFileWheelView.flickDetents(10_000), 6)
        XCTAssertEqual(QuickFileWheelView.flickDetents(-10_000), -6)
    }

    @MainActor
    func testTheSpringArrives() {
        for damping in [0.82, 0.9, 1.0] {
            let (start, _) = QuickFileWheelDriver.spring(0, response: 0.28, damping: damping)
            XCTAssertEqual(start, 0, accuracy: 0.0001)
            let (end, envelope) = QuickFileWheelDriver.spring(1, response: 0.28, damping: damping)
            XCTAssertEqual(end, 1, accuracy: 0.001)
            XCTAssertLessThan(envelope, 0.001)
        }
    }
}
