import XCTest

extension XCUIApplication {
    /// Scrolls the containing viewport until the center can receive a tap, including lazy rows on a compact phone.
    @MainActor func reveal(_ target: XCUIElement, forwardSearch: Int = 6, file: StaticString = #filePath, line: UInt = #line) {
        if !target.exists { _ = target.waitForExistence(timeout: 2) }
        var previous = CGRect.null
        var searchDown = false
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
            if !bounds.isNull { searchDown = bounds.midY < viewport.midY }
            else if attempt == forwardSearch || (!previous.isNull && previous == bounds) { searchDown.toggle() }
            previous = bounds
            let x = viewport.minX + max(7, viewport.width * 0.035)
            let top = viewport.minY + viewport.height * 0.23, bottom = viewport.minY + viewport.height * 0.72
            let origin = coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: x, dy: searchDown ? top : bottom)).press(forDuration: 0.05, thenDragTo:
                origin.withOffset(CGVector(dx: x, dy: searchDown ? bottom : top)), withVelocity: .fast, thenHoldForDuration: 0)
        }
        XCTFail("操作できる位置へスクロールできませんでした。\(target) / \(frame)", file: file, line: line)
    }

    @MainActor func tapButton(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = buttons[id].firstMatch
        reveal(target, file: file, line: line)
        target.tap()
    }
}
