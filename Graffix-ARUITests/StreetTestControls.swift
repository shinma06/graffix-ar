import XCTest

extension XCUIApplication {
    /// Scrolls the containing viewport until the center can receive a tap, including lazy rows on a compact phone.
    @MainActor func reveal(_ target: XCUIElement, forwardSearch: Int = 6, file: StaticString = #filePath, line: UInt = #line) {
        if !target.exists { _ = target.waitForExistence(timeout: 2) }
        var previous = CGRect.null
        var searchDown = false
        var previousDirection: Bool?
        var damping: CGFloat = 1
        for attempt in 0..<(forwardSearch * 2 + 2) {
            let screen = windows.firstMatch.frame
            let bounds = target.exists ? target.frame : .null
            if target.exists && target.isHittable && bounds.midY >= screen.minY && bounds.midY < screen.maxY {
                let enclosing = scrollViews.containing(.any, identifier: target.identifier).firstMatch
                if target.identifier.isEmpty || !enclosing.exists { return }
                var lower = min(screen.maxY, enclosing.frame.maxY)
                if tabBars.firstMatch.exists && tabBars.firstMatch.isHittable { lower = min(lower, tabBars.firstMatch.frame.minY) }
                let capture = buttons["capture.start"].firstMatch
                if capture.exists && capture.isHittable && !enclosing.buttons["capture.start"].exists {
                    lower = min(lower, capture.frame.minY)
                }
                if bounds.midY < lower && bounds.midY >= enclosing.frame.minY { return }
            }
            let scroll = scrollViews.allElementsBoundByIndex.filter { $0.exists }.max { $0.frame.height < $1.frame.height } ?? windows.firstMatch
            let viewport = scroll.frame.intersection(screen)
            guard !viewport.isEmpty else { break }
            var safeLower = viewport.maxY
            if tabBars.firstMatch.exists && tabBars.firstMatch.isHittable { safeLower = min(safeLower, tabBars.firstMatch.frame.minY) }
            let capture = buttons["capture.start"].firstMatch
            if capture.exists && capture.isHittable && !scroll.buttons["capture.start"].exists {
                safeLower = min(safeLower, capture.frame.minY)
            }
            let safeHeight = safeLower - viewport.minY > 40 ? safeLower - viewport.minY : viewport.height
            let aim = viewport.minY + safeHeight * 0.5
            if !bounds.isNull {
                let nextDirection = bounds.midY < aim
                if !previous.isNull, let prior = previousDirection, prior != nextDirection {
                    damping = max(0.125, damping * 0.5)
                }
                searchDown = nextDirection
                previousDirection = nextDirection
            } else {
                previousDirection = nil
                damping = 1
                if attempt == forwardSearch || (!previous.isNull && previous == bounds) { searchDown.toggle() }
            }
            previous = bounds
            let x = viewport.minX + max(7, viewport.width * 0.035)
            let onScreen = !bounds.isNull && bounds.maxY > viewport.minY && bounds.minY < viewport.maxY
            let maxTravel = safeHeight * (onScreen ? 0.45 : 0.60)
            let rawTravel = bounds.isNull ? maxTravel : min(abs(bounds.midY - aim), maxTravel)
            let travel = max(rawTravel * damping, min(28, maxTravel))
            let half = min(travel * 0.5, max(14, safeHeight * 0.5 - 12))
            let startY = searchDown ? aim - half : aim + half
            let endY = searchDown ? aim + half : aim - half
            let velocity: XCUIGestureVelocity = onScreen ? XCUIGestureVelocity(rawValue: 220) : .default
            let origin = coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: x, dy: startY)).press(forDuration: 0.05, thenDragTo:
                origin.withOffset(CGVector(dx: x, dy: endY)), withVelocity: velocity, thenHoldForDuration: 0.2)
        }
        XCTFail("操作できる位置へスクロールできませんでした。\(target) / \(frame)", file: file, line: line)
    }

    @MainActor func tapButton(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = buttons[id].firstMatch
        reveal(target, file: file, line: line)
        target.tap()
    }
}
