//
//  WRWeekView.swift
//  Pods
//
//  Created by wayfinder on 2017. 4. 26..
//
//

import UIKit
import DateToolsSwift
import os

public protocol WRWeekViewDelegate: NSObjectProtocol  {
    func view(startDate: Date, interval: Int)
    func tap(date: Date)
    func selectEvent(_ event: WREventType)
}

public class OverlappingCollectionView: UICollectionView {
    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let sortedCells = visibleCells.sorted {
            $0.layer.zPosition > $1.layer.zPosition
        }
        for cell in sortedCells {
            let convertedPoint = cell.convert(point, from: self)
            if cell.bounds.contains(convertedPoint) {
                return cell.hitTest(convertedPoint, with: event)
            }
        }
        return super.hitTest(point, with: event)
    }
}

public class WRWeekView: UIView {
    let pageCount = 7
    let dateFormatter = DateFormatter()
    
    public var collectionView: OverlappingCollectionView!
    var flowLayout: WRWeekViewFlowLayout!
    var initDate: Date!
    var startDate: Date!
    var initialContentOffset = CGPoint.zero
    var currentPage: Int!
    var loading = false
    var shouldScrollToCurrentTime = true
    var daysToShow: Int = 0
    var events = [WREventType]()
    var eventBySection = [String: [WREventType]]()
    var isNextPreviousButtonClicked = false

    public var calendarDate: Date!
    public var daysToShowOnScreen: Int = 0
    public var shouldDetectTapGestureInEventCell = false
    public var timeZone: TimeZone {
        set {
            guard newValue != calendar.timeZone else { return }
            calendar.timeZone = newValue
            flowLayout.calendar.timeZone = newValue
            flowLayout.configureCurrentTimeIndicator()
            dateFormatter.timeZone = timeZone
            updateView()
        }
        get { calendar.timeZone }
    }

    private var calendar = Calendar(identifier: .gregorian)

    // These are the visible dates along with some nearby ones that could be seen when the user scrolls.
    public var visibleDates: [Date] {
        guard let currentPage = currentPage else { return [] }
        let startDate =  flowLayout.dateForColumnHeader(at: IndexPath(row: 0, section: (currentPage - 1) * daysToShowOnScreen))
        return (-daysToShowOnScreen ..< 2*daysToShowOnScreen).compactMap { calendar.date(byAdding: .day, value: $0, to: startDate) }
    }
    
    public weak var delegate: WRWeekViewDelegate?

    /// Called when the collection view asks for an event that no longer exists, at most once per reload.
    /// It can run during layout, so only log from it: don't change or reload the calendar.
    public var onMissingEvent: ((IndexPath) -> Void)?
    private var hasReportedMissingEvent = false

    public private(set) var calendarType: CalendarType

    var showColumnHeader: Bool

    private var hourGridDivision: HourGridDivision

    public init(calendarType: CalendarType, showColumnHeader: Bool, hourGridDivision: HourGridDivision = HourGridDivision.minutes_30) {
        self.calendarType = calendarType
        self.showColumnHeader = showColumnHeader
        self.hourGridDivision = hourGridDivision
        super.init(frame: .zero)
        setup()
    }
    
    public required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setup() {
        dateFormatter.dateFormat = "yyyyMMdd"
        dateFormatter.timeZone = calendar.timeZone
        
        flowLayout = WRWeekViewFlowLayout(showColumnHeader: self.showColumnHeader, calendar: calendar)
        flowLayout.hourGridDivisionValue = hourGridDivision
        flowLayout.delegate = self
        
        collectionView = OverlappingCollectionView(frame: bounds, collectionViewLayout: flowLayout)
        collectionView.delegate = self
        collectionView.dataSource = self
        collectionView.isDirectionalLockEnabled = true
        collectionView.bounces = false
        collectionView.showsVerticalScrollIndicator = false
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = UIColor.white
        
        if #available(iOS 11.0, *) {
            collectionView.dragDelegate = self
        }

        addSubview(collectionView)

        let views: [String: AnyObject] = ["collectionView": collectionView]
        addConstraints(NSLayoutConstraint.constraints(withVisualFormat: "V:|[collectionView]|", options: [], metrics: nil, views: views))
        addConstraints(NSLayoutConstraint.constraints(withVisualFormat: "H:|[collectionView]|", options: [], metrics: nil, views: views))
        
        registerViewClasses()
        
        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(tapHandler(_:)))
        tapGesture.cancelsTouchesInView = false
        tapGesture.delegate = self
        addGestureRecognizer(tapGesture)
    }
    
    func registerViewClasses() {
        let bundle = Bundle.module

        //cell
        collectionView.register(UINib.init(nibName: WREventCell.className, bundle: bundle),
                                forCellWithReuseIdentifier: ReuseIdentifiers.defaultCell)
        
        //supplementary
        collectionView.register(UINib.init(nibName: WRColumnHeader.className, bundle: bundle),
                                forSupplementaryViewOfKind: SupplementaryViewKinds.columnHeader,
                                withReuseIdentifier: ReuseIdentifiers.columnHeader)
        collectionView.register(UINib.init(nibName: WRRowHeader.className, bundle: bundle),
                                forSupplementaryViewOfKind: SupplementaryViewKinds.rowHeader,
                                withReuseIdentifier: ReuseIdentifiers.rowHeader)
        
        //decoration
        flowLayout.register(WRTodayBackground.self,
                            forDecorationViewOfKind: DecorationViewKinds.todayBackground)
        flowLayout.register(WRColumnHeaderBackground.self,
                            forDecorationViewOfKind: DecorationViewKinds.columnHeaderBackground)
        flowLayout.register(WRRowHeaderBackground.self,
                            forDecorationViewOfKind: DecorationViewKinds.rowHeaderBackground)
        flowLayout.register(WRGridLine.self,
                            forDecorationViewOfKind: DecorationViewKinds.verticalGridline)
        flowLayout.register(WRGridLine.self,
                            forDecorationViewOfKind: DecorationViewKinds.horizontalGridline)
        flowLayout.register(WRCornerHeader.self,
                            forDecorationViewOfKind: DecorationViewKinds.cornerHeader)
        flowLayout.register(WRCurrentTimeGridline.self,
                            forDecorationViewOfKind: DecorationViewKinds.currentTimeGridline)
        flowLayout.register(UINib(nibName: WRCurrentTimeIndicator.className, bundle: bundle),
                             forDecorationViewOfKind: DecorationViewKinds.currentTimeIndicator)
    }
    
    public override func layoutSubviews() {
        super.layoutSubviews()
        flowLayout.setColumnWidth((frame.width - flowLayout.rowHeaderWidth) / CGFloat(daysToShowOnScreen))
    }
    
    @objc func tapHandler(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: self)
        
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: getDateForX(point.x))
        let (hour, minute) = getDateForY(point.y)
        components.hour = hour
        components.minute = minute
        
        delegate?.tap(date: calendar.date(from: components)!)
    }
    
    // MARK: - public actions
    public func setCalendarDate(_ date: Date, animated: Bool = false) {
        calendarDate = date
        updateView(animated)
    }

    public func setCalendarType(_ calendarType: CalendarType){
        self.calendarType = calendarType
        updateView()
    }

    // MARK: - events
    public func setEvents(events: [WREventType]) {
        self.events = events
        forceReload(true)
    }
    
    public func addEvent(event: WREventType) {
        events.append(event)
        forceReload(true)
    }
    
    public func addEvents(events: [WREventType]) {
        self.events.append(contentsOf: events)
        forceReload(true)
    }
    
    public func removeEventWithId(_ id: String) {
        self.events = self.events.filter { (event) -> Bool in
            return event.id != id
        }
        forceReload(true)
    }
    
    public func forceReload(_ reloadEvents: Bool) {
        if reloadEvents {
            groupEventsBySection()
        }
        hasReportedMissingEvent = false
        flowLayout.invalidateLayoutCache()
        collectionView.reloadData()
    }
    
    public func handleOrientationChange() {
        flowLayout.invalidateLayoutCache()
        flowLayout.invalidateLayout()
        // Must scroll to current time if orientation change
        shouldScrollToCurrentTime = true
        updateView()
    }

    public func updateViewToNextPage() {
        isNextPreviousButtonClicked = true
        setCurrentPage(currentPage+1, animated: true)
    }
    
    public func updateViewToPreviousPage() {
        isNextPreviousButtonClicked = true
        setCurrentPage(currentPage-1, animated: true)
    }
    
    // MARK: - private actions
    //  Get date from point
    public func getDateForX(_ x: CGFloat) -> Date {
        let section = Int((x + collectionView.contentOffset.x - flowLayout.rowHeaderWidth) / flowLayout.sectionWidth)
        return calendar.date(from: flowLayout.daysForSection(section))!
    }
    
    public func getDateForY(_ y: CGFloat) -> (Int, Int) {
        let adjustedY = y - flowLayout.columnHeaderHeight + collectionView.contentOffset.y - flowLayout.contentsMargin.top - flowLayout.sectionMargin.top
        let hour = Int(adjustedY / flowLayout.hourHeight)
        let minute = Int((adjustedY / flowLayout.hourHeight - CGFloat(hour)) * 60)
        let numberOfDivisions = 60 / flowLayout.hourGridDivisionValue.rawValue

        // Round down to gridline
        let roundedMinute = (minute / flowLayout.hourGridDivisionValue.rawValue) * flowLayout.hourGridDivisionValue.rawValue
        return (hour, roundedMinute)
    }
    
    fileprivate func groupEventsBySection() {
        eventBySection = events.group { dateFormatter.string(from: $0.startDate) }
    }
    
    /// Returns nil when `indexPath` is out of date. `updateView` and the `timeZone` setter change which day a section
    /// stands for before the collection view reloads, so a layout pass in between asks for items that no longer exist.
    /// The pending reload then corrects what is on screen.
    fileprivate func event(at indexPath: IndexPath) -> WREventType? {
        let key = dateFormatter.string(from: flowLayout.dateForColumnHeader(at: indexPath))
        guard let events = eventBySection[key], indexPath.item < events.count else {
            reportMissingEvent(at: indexPath)
            return nil
        }
        return events[indexPath.item]
    }

    private func reportMissingEvent(at indexPath: IndexPath) {
        guard !hasReportedMissingEvent else { return }
        hasReportedMissingEvent = true
        os_log("No event for section %ld item %ld", type: .error, indexPath.section, indexPath.item)
        onMissingEvent?(indexPath)
    }

    fileprivate func placeholderStartDate(at indexPath: IndexPath) -> Date {
        flowLayout.dateForColumnHeader(at: indexPath)
    }

    fileprivate func updateView(_ animated: Bool = false) {
        switch calendarType {
        case .week:
            daysToShowOnScreen = 7
            let weekComponent = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: calendarDate)
            startDate = calendar.date(from: weekComponent)
        case .day:
            daysToShowOnScreen = 1
            startDate = calendarDate
        }

        currentPage = Int(pageCount / 2) + 1
        daysToShow = daysToShowOnScreen * pageCount
        initDate = startDate - (daysToShowOnScreen * (currentPage - 1)).days
        DispatchQueue.main.async { [unowned self] in
            self.layoutSubviews()
            self.forceReload(false)
            self.setCurrentPage(self.currentPage, animated: animated)
            
            // 처음 화면이 보여지거나 schedule type이 바뀔때만 현재 시간 보여줌
            if self.shouldScrollToCurrentTime {
                self.flowLayout.scrollCollectionViewToTime(self.calendarDate)
                self.shouldScrollToCurrentTime = false
            }
        }
    }
    
    fileprivate func loadNextPage() {
        guard !loading else { return }
        DispatchQueue.main.async { [unowned self] in
            self.loading = true
            self.daysToShow = self.daysToShow + self.daysToShowOnScreen
            self.forceReload(false)
            self.loading = false
        }
    }
    
    fileprivate func loadPrevPage() {
        guard !loading else { return }
        DispatchQueue.main.async { [unowned self] in
            self.loading = true
            self.daysToShow = self.daysToShow + self.daysToShowOnScreen
            self.initDate = self.initDate - self.daysToShowOnScreen.days
            self.forceReload(false)
            self.setCurrentPage(self.currentPage + 1, animated: false)
            self.loading = false
        }
    }
    
    fileprivate func setCurrentPage(_ _currentPage: Int, animated: Bool = true) {
        currentPage = _currentPage
        let pageWidth = CGFloat(daysToShowOnScreen) * flowLayout.sectionWidth
        if currentPage < 1 { currentPage = 1 }
        
        collectionView.setContentOffset(CGPoint.init(x: pageWidth * CGFloat(currentPage - 1),
        y: collectionView.contentOffset.y),
                                        animated: animated)
        
        let startDate =  flowLayout.dateForColumnHeader(at: IndexPath(row: 0, section: (currentPage - 1) * daysToShowOnScreen))
        
        flowLayout.currentPageStartDate = startDate
        flowLayout.currentPageInterval = daysToShowOnScreen
        
        delegate?.view(startDate: startDate, interval: daysToShowOnScreen)
    }
    
    // directionalLockEnabled 이 제대로 작동안해서 직접 막아야 함
    fileprivate func determineScrollDirection() -> ScrollDirection {
        var scrollDirection: ScrollDirection
        
        if initialContentOffset.x != collectionView.contentOffset.x &&
            initialContentOffset.y != collectionView.contentOffset.y {
            scrollDirection = .crazy
        } else {
            if initialContentOffset.x > collectionView.contentOffset.x {
                scrollDirection = .left
            } else if initialContentOffset.x < collectionView.contentOffset.x {
                scrollDirection = .right
            } else if initialContentOffset.y > collectionView.contentOffset.y {
                scrollDirection = .up
            } else if initialContentOffset.y < collectionView.contentOffset.y {
                scrollDirection = .down
            } else {
                scrollDirection = .none
            }
        }
        return scrollDirection
    }
    
    fileprivate func determineScrollDirectionAxis() -> ScrollDirection {
        if isNextPreviousButtonClicked {
            return .horizontal
        } else {
            let scrollDirection = determineScrollDirection()
            switch scrollDirection {
            case .left, .right:
                return .horizontal
            case .up, .down:
                return .vertical
            default:
                return .none
            }
        }
    }
}

extension WRWeekView: UIGestureRecognizerDelegate {
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if shouldDetectTapGestureInEventCell {
            return true
        }
        if touch.view?.tag == -1  {
            return false
        } else {
            return true
        }
    }
}

extension WRWeekView: UICollectionViewDelegate, UICollectionViewDataSource {
    public func numberOfSections(in collectionView: UICollectionView) -> Int {
        return daysToShow
    }
    
    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        // Open the event that the cell shows: until a pending reload runs, `indexPath` can stand for another day's event.
        guard let event = (collectionView.cellForItem(at: indexPath) as? WREventCell)?.event else { return }
        delegate?.selectEvent(event)
    }
    
    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        let date = flowLayout.dateForColumnHeader(at: IndexPath(item: 0, section: section))
        let key = dateFormatter.string(from: date)
        
        if let events = eventBySection[key] {
            return events.count
        } else {
            return 0
        }
    }
    
    public func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ReuseIdentifiers.defaultCell,
                                                      for: indexPath) as? WREventCell
        guard cell != nil else { fatalError() }
        
        cell!.event = event(at: indexPath)
        
        return cell!
    }
    
    public func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView {
        var view: UICollectionReusableView
        
        if kind == SupplementaryViewKinds.columnHeader {
            let columnHeader = collectionView.dequeueReusableSupplementaryView(ofKind: kind,
                                                                               withReuseIdentifier: ReuseIdentifiers.columnHeader,
                                                                               for: indexPath) as! WRColumnHeader
            
            columnHeader.calendarType = self.calendarType
            columnHeader.date = flowLayout.dateForColumnHeader(at: indexPath)
            columnHeader.calendar = self.calendar
            view = columnHeader
        } else if kind == SupplementaryViewKinds.rowHeader {
            let rowHeader = collectionView.dequeueReusableSupplementaryView(ofKind: kind,
                                                                            withReuseIdentifier: ReuseIdentifiers.rowHeader,
                                                                            for: indexPath) as! WRRowHeader
            rowHeader.date = flowLayout.dateForTimeRowHeader(at: indexPath)
            rowHeader.calendar = self.calendar
            view = rowHeader
        } else {
            view = UICollectionReusableView()
        }
        
        return view
    }
    
    public func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        initialContentOffset = scrollView.contentOffset
    }
    
    public func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        // y방향 스크롤시에는 페이징 불필요
        if velocity.x == 0 && velocity.y != 0 { return }
        
        targetContentOffset.pointee = scrollView.contentOffset
        let pageWidth = CGFloat(daysToShowOnScreen) * flowLayout.sectionWidth
        var assistanceOffset: CGFloat = pageWidth / 3.0
        
        if velocity.x < 0 {
            assistanceOffset = -assistanceOffset
        }
        
        let assistedScrollPosition = (scrollView.contentOffset.x + assistanceOffset) / pageWidth
        let currentPage = Int(round(assistedScrollPosition)) + 1
        
        setCurrentPage(currentPage)
    }
    
    public func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        if currentPage < Int(pageCount / 2) {
            loadPrevPage()
        }
        isNextPreviousButtonClicked = false
    }
    
    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let scrollDirection = determineScrollDirectionAxis()
        var newOffset: CGPoint
        
        if scrollDirection != .vertical && scrollDirection != .horizontal {
            if abs(scrollView.contentOffset.x) > abs(scrollView.contentOffset.y) {
                newOffset = CGPoint(x: scrollView.contentOffset.x, y: initialContentOffset.y);
            } else {
                newOffset = CGPoint(x: initialContentOffset.x, y: scrollView.contentOffset.y);
            }
            scrollView.contentOffset = newOffset
        }
        
        let currentOffset = scrollView.contentOffset.x
        let maximumOffset = scrollView.contentSize.width - scrollView.frame.width
        let diff: CGFloat = 50
        
        if maximumOffset - currentOffset <= diff {
            loadNextPage()
        }
    }
}

extension WRWeekView: WRWeekViewFlowLayoutDelegate {
    func collectionView(_ collectionView: UICollectionView, layout: WRWeekViewFlowLayout, dayForSection section: Int) -> Date {
        let date = initDate + section.days
        return date
    }
    
    func collectionView(_ collectionView: UICollectionView, layout: WRWeekViewFlowLayout, startTimeForItemAtIndexPath indexPath: IndexPath) -> Date {
        return event(at: indexPath)?.startDate ?? placeholderStartDate(at: indexPath)
    }
    
    func collectionView(_ collectionView: UICollectionView, layout: WRWeekViewFlowLayout, endTimeForItemAtIndexPath indexPath: IndexPath) -> Date {
        // An hour long, so that the placeholder frame never has a negative height.
        return event(at: indexPath)?.endDate ?? placeholderStartDate(at: indexPath).addingTimeInterval(3600)
    }
}

extension WRWeekView: UICollectionViewDragDelegate {
    @available(iOS 11.0, *)
    public func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
        guard let eventCell = collectionView.cellForItem(at: indexPath) as? WREventCell else {
            return []
        }
        
        guard let event = eventCell.event else {
            return []
        }
        
        if !event.canDrag {
            return []
        }

        let eventId = event.id as NSString
        let itemProvider = NSItemProvider(object: eventId)
        let dragItem = UIDragItem(itemProvider: itemProvider)
        return [dragItem]
    }
}

// for groupBy
extension Sequence {
    func group<U: Hashable>(by key: (Iterator.Element) -> U) -> [U:[Iterator.Element]] {
        var categories: [U: [Iterator.Element]] = [:]
        for element in self {
            let key = key(element)
            if case nil = categories[key]?.append(element) {
                categories[key] = [element]
            }
        }
        return categories
    }
}
