import XCTest
@testable import WRCalendarView

/// `WRWeekView` changes its dates at once but reloads on the next run loop turn. These tests force a layout pass in between.
final class WRCalendarViewTests: XCTestCase {
    private struct Event: WREventType {
        let id: String
        let startDate: Date
        let endDate: Date
        var image: UIImage?
        var attributedTitle: NSAttributedString? { NSAttributedString(string: id) }
        var backgroundColor: UIColor? { .blue }
        var borderColor: UIColor? { .red }
        var opacity: CGFloat? { 0.5 }
        var zPosition: VisibilityPriority { .high }
    }

    private final class Delegate: NSObject, WRWeekViewDelegate {
        var selectedEventId: String?
        func view(startDate _: Date, interval _: Int) {}
        func tap(date _: Date) {}
        func selectEvent(_ event: WREventType) { selectedEventId = event.id }
    }

    private var calendar = Calendar(identifier: .gregorian)
    private var window: UIWindow!
    private var weekView: WRWeekView!

    override func tearDown() {
        window?.isHidden = true
        window = nil
        weekView = nil
        super.tearDown()
    }

    func testLayoutAfterReloadShowsEvents() {
        makeWeekView(.day, events: events(day: 0, count: 4) + events(day: 1, count: 1))
        XCTAssertEqual(titlesSeenWhileScrolling(), ["0-0", "0-1", "0-2", "0-3"])
        weekView.setCalendarDate(date(day: 1, hour: 9))
        waitForReload()
        XCTAssertEqual(titlesSeenWhileScrolling(), ["1-0"])
    }

    func testDateChangeToDayWithoutEvents() {
        makeWeekView(.day, events: events(day: 0, count: 4))
        weekView.setCalendarDate(date(day: 1, hour: 9))
        _ = titlesSeenWhileScrolling()
        waitForReload()
        XCTAssertEqual(titlesSeenWhileScrolling(), [])
    }

    func testDateChangeToDayWithFewerEvents() {
        makeWeekView(.day, events: events(day: 0, count: 4) + events(day: 1, count: 1))
        weekView.setCalendarDate(date(day: 1, hour: 9))
        _ = titlesSeenWhileScrolling()
        waitForReload()
        XCTAssertEqual(titlesSeenWhileScrolling(), ["1-0"])
    }

    func testWeekToDayChange() {
        makeWeekView(.week, events: (-3 ... 3).flatMap { events(day: $0, count: 4) })
        weekView.setCalendarType(.day)
        _ = titlesSeenWhileScrolling()
        waitForReload()
        XCTAssertEqual(titlesSeenWhileScrolling(), ["0-0", "0-1", "0-2", "0-3"])
    }

    func testTimeZoneChange() {
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let events = events(day: 0, count: 4) // 1:00, 7:00, 13:00 and 19:00 UTC
        makeWeekView(.day, events: events, showing: date(day: 0, hour: 6))
        XCTAssertEqual(titlesSeenWhileScrolling(), ["0-0", "0-1", "0-2", "0-3"])
        // 6:00 UTC is still the day before at UTC-11, and so are the first two events.
        weekView.timeZone = TimeZone(secondsFromGMT: -11 * 3600)!
        _ = titlesSeenWhileScrolling()
        waitForReload()
        weekView.setEvents(events: events)
        waitForReload()
        XCTAssertEqual(titlesSeenWhileScrolling(), ["0-0", "0-1"])
    }

    func testSelectionBeforeReloadOpensTheEventOnScreen() throws {
        makeWeekView(.day, events: events(day: 0, count: 4) + events(day: 1, count: 4))
        let delegate = Delegate()
        weekView.delegate = delegate
        let view = weekView.collectionView!
        let indexPath = try XCTUnwrap(view.indexPathsForVisibleItems.first {
            (view.cellForItem(at: $0) as? WREventCell)?.event?.id.hasPrefix("0-") == true
        })
        weekView.setCalendarDate(date(day: 1, hour: 9))
        let shownEventId = try XCTUnwrap((view.cellForItem(at: indexPath) as? WREventCell)?.event?.id)
        weekView.collectionView(view, didSelectItemAt: indexPath)
        XCTAssertEqual(delegate.selectedEventId, shownEventId)
        waitForReload()
    }

    func testMissingEventIsReportedOncePerReload() {
        makeWeekView(.day, events: events(day: 0, count: 4))
        var reportCount = 0
        weekView.onMissingEvent = { _ in reportCount += 1 }
        _ = titlesSeenWhileScrolling()
        XCTAssertEqual(reportCount, 0)
        weekView.setCalendarDate(date(day: 1, hour: 9))
        _ = titlesSeenWhileScrolling()
        XCTAssertEqual(reportCount, 1)
        waitForReload()
        _ = titlesSeenWhileScrolling()
        XCTAssertEqual(reportCount, 1)
        weekView.setCalendarDate(date(day: 0, hour: 9))
        waitForReload()
        weekView.setCalendarDate(date(day: 1, hour: 9))
        _ = titlesSeenWhileScrolling()
        XCTAssertEqual(reportCount, 2)
        waitForReload()
    }

    func testRotationAfterDateChangeUsesPlaceholderFrames() {
        makeWeekView(.day, events: events(day: 0, count: 4))
        weekView.calendarDate = date(day: 1, hour: 9)
        weekView.handleOrientationChange()
        weekView.collectionView.layoutIfNeeded()
        XCTAssertFalse(weekView.flowLayout.itemAttributes.isEmpty)
        XCTAssertTrue(weekView.flowLayout.itemAttributes.values.allSatisfy { $0.frame.size.height > 0 })
        waitForReload()
        XCTAssertEqual(titlesSeenWhileScrolling(), [])
    }

    func testReusedCellKeepsNothing() throws {
        makeWeekView(.day, events: events(day: 0, count: 4))
        let cell = try XCTUnwrap(weekView.collectionView.visibleCells.first as? WREventCell)
        cell.event = Event(id: "a", startDate: Date(), endDate: Date(), image: UIImage())
        cell.prepareForReuse()
        XCTAssertNil(cell.event)
        XCTAssertNil(cell.titleLabel.text)
        XCTAssertNil(cell.subtitleLabel.text)
        XCTAssertNil(cell.imageView.image)
        XCTAssertTrue(cell.imageView.isHidden)
        XCTAssertEqual(cell.titleLabelLeadingConstraint.constant, 4)
        XCTAssertEqual(cell.contentView.backgroundColor, .clear)
        XCTAssertEqual(cell.contentView.layer.borderWidth, 0)
        XCTAssertEqual(cell.contentView.alpha, 1)
        XCTAssertEqual(cell.layer.zPosition, 0)
    }

    // MARK: - Helpers

    /// Fixed dates, away from clock changes, so that the result doesn't depend on when the tests run.
    private func date(day: Int, hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: 10 + day, hour: hour))!
    }

    private func events(day: Int, count: Int) -> [Event] {
        (0 ..< count).map {
            Event(id: "\(day)-\($0)", startDate: date(day: day, hour: 1 + $0 * 6), endDate: date(day: day, hour: 2 + $0 * 6))
        }
    }

    private func makeWeekView(_ type: CalendarType, events: [Event], showing date: Date? = nil) {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 500))
        weekView = WRWeekView(calendarType: type, showColumnHeader: true)
        weekView.frame = window.bounds
        window.addSubview(weekView)
        window.isHidden = false
        weekView.setCalendarDate(date ?? self.date(day: 0, hour: 9))
        weekView.timeZone = calendar.timeZone
        waitForReload()
        weekView.setEvents(events: events)
        waitForReload()
    }

    private func waitForReload() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }

    /// Scrolls through the day, so that the collection view has to ask for cells that aren't on screen yet.
    private func titlesSeenWhileScrolling() -> Set<String> {
        let view = weekView.collectionView!
        var titles = Set<String>()
        for y in stride(from: 0, through: max(0, view.contentSize.height - view.bounds.height), by: 150) {
            view.delegate = nil
            view.contentOffset.y = y
            view.delegate = weekView
            view.layoutIfNeeded()
            // The previous day continues underneath the row header, where the user can't see it.
            let visible = view.bounds.inset(by: .init(top: 0, left: weekView.flowLayout.rowHeaderWidth + 1, bottom: 0, right: 0))
            for case let cell as WREventCell in view.visibleCells where cell.frame.intersects(visible) {
                if let title = cell.titleLabel.text, !title.isEmpty { titles.insert(title) }
            }
        }
        return titles
    }
}
