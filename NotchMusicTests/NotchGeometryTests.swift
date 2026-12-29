import XCTest
@testable import NotchMusic

final class NotchGeometryTests: XCTestCase {
    private func metrics(
        origin: CGPoint = .zero,
        safeAreaTop: CGFloat = 32,
        aux: CGFloat = 764
    ) -> ScreenMetrics {
        ScreenMetrics(
            frame: CGRect(origin: origin, size: CGSize(width: 1728, height: 1117)),
            safeAreaTop: safeAreaTop,
            auxLeftWidth: aux,
            auxRightWidth: aux
        )
    }

    private func geometry() throws -> NotchGeometry {
        try XCTUnwrap(NotchGeometry(metrics: metrics()))
    }

    func testNotchRect() throws {
        XCTAssertEqual(try geometry().notchRect, CGRect(x: 764, y: 1085, width: 200, height: 32))
    }

    func testCollapsedRect() throws {
        XCTAssertEqual(try geometry().collapsedRect, CGRect(x: 728, y: 1085, width: 272, height: 32))
    }

    func testExpandedRect() throws {
        XCTAssertEqual(try geometry().expandedRect, CGRect(x: 674, y: 975, width: 380, height: 142))
    }

    func testOffsetScreen() throws {
        let shifted = try XCTUnwrap(NotchGeometry(metrics: metrics(origin: CGPoint(x: -1728, y: 200))))
        XCTAssertEqual(shifted.notchRect, CGRect(x: -964, y: 1285, width: 200, height: 32))
        XCTAssertEqual(shifted.collapsedRect, CGRect(x: -1000, y: 1285, width: 272, height: 32))
        XCTAssertEqual(shifted.expandedRect, CGRect(x: -1054, y: 1175, width: 380, height: 142))
    }

    func testNoNotchScreen() {
        XCTAssertNil(NotchGeometry(metrics: metrics(safeAreaTop: 0)))
        XCTAssertNil(NotchGeometry(metrics: metrics(aux: 864)))
    }

    func testExpandedHeightFollowsNotchHeight() throws {
        let tall = try XCTUnwrap(NotchGeometry(metrics: metrics(safeAreaTop: 38)))
        XCTAssertEqual(tall.expandedRect, CGRect(x: 674, y: 969, width: 380, height: 148))
    }

    func testWideNotchWidensExpandedRect() throws {
        let wide = try XCTUnwrap(NotchGeometry(metrics: metrics(aux: 600)))
        XCTAssertEqual(wide.expandedRect.width, 600)
        XCTAssertEqual(wide.expandedRect.midX, 864)
    }

    func testLyricsMakeExpandedRectTaller() throws {
        var geometry = try geometry()
        geometry.showsLyrics = true
        XCTAssertEqual(geometry.expandedRect, CGRect(x: 674, y: 917, width: 380, height: 200))
        XCTAssertTrue(geometry.shouldStayExpanded(cursor: CGPoint(x: 700, y: 920)))
        XCTAssertEqual(geometry.collapsedRect, CGRect(x: 728, y: 1085, width: 272, height: 32))
    }

    func testShouldExpand() throws {
        let geometry = try geometry()
        XCTAssertTrue(geometry.shouldExpand(cursor: CGPoint(x: 864, y: 1117), earsVisible: false))
        XCTAssertFalse(geometry.shouldExpand(cursor: CGPoint(x: 740, y: 1100), earsVisible: false))
        XCTAssertTrue(geometry.shouldExpand(cursor: CGPoint(x: 740, y: 1100), earsVisible: true))
        XCTAssertFalse(geometry.shouldExpand(cursor: CGPoint(x: 864, y: 1000), earsVisible: true))
    }

    func testShouldStayExpanded() throws {
        let geometry = try geometry()
        XCTAssertTrue(geometry.shouldStayExpanded(cursor: CGPoint(x: 700, y: 980)))
        XCTAssertTrue(geometry.shouldStayExpanded(cursor: CGPoint(x: 864, y: 1117)))
        XCTAssertFalse(geometry.shouldStayExpanded(cursor: CGPoint(x: 700, y: 970)))
        XCTAssertFalse(geometry.shouldStayExpanded(cursor: CGPoint(x: 1100, y: 1000)))
    }

    func testAnnouncementRectReachesBelowTheEars() throws {
        XCTAssertEqual(try geometry().announcementRect, CGRect(x: 728, y: 1063, width: 272, height: 54))
    }

    func testPointerOnTheAnnouncementExpands() throws {
        let onTheStrip = CGPoint(x: 800, y: 1070)
        XCTAssertTrue(try geometry().shouldExpand(cursor: onTheStrip, earsVisible: true, isAnnouncing: true))
        XCTAssertFalse(try geometry().shouldExpand(cursor: onTheStrip, earsVisible: true, isAnnouncing: false))
    }

    func testAnnouncementDoesNotWidenTheNotchWithoutEars() throws {
        let geometry = try geometry()
        XCTAssertEqual(geometry.activationRect(earsVisible: false, isAnnouncing: true), geometry.notchRect)
    }
}
