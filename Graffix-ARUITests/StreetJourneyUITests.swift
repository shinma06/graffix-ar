import XCTest

@MainActor
final class StreetJourneyUITests: XCTestCase {
    private let app = XCUIApplication()

    private func launch(_ extraArguments: [String] = []) {
        continueAfterFailure = false
        app.launchArguments = ["-GraffixStreetUITest"] + extraArguments
        app.launchEnvironment["GRAFFIX_SIMULATION"] = UUID().uuidString
        app.launch()
    }

    func testMapToSameStreetClaimLockerAndSpray() {
        launch()
        XCTAssertTrue(app.staticTexts["street.freshness"].waitForExistence(timeout: 15))
        capture("01-street-day")
        app.tapButton("tab.map")
        for key in ["all", "nightneon", "openwalls", "mine", "livedrops"] {
            app.tapButton("map.filter." + key)
            XCTAssertTrue(app.buttons["map.filter." + key].isSelected)
        }
        for city in ["tokyo", "london", "nyc", "berlin"] {
            app.tapButton("map.city." + city)
            XCTAssertTrue(pin(city).waitForExistence(timeout: 8), city)
        }
        capture("05-map-radar-drop")
        pin("berlin").tap()
        XCTAssertTrue(app.buttons["map.spot.openDrop"].waitForExistence(timeout: 10))
        capture("06-map-spot-sheet")
        app.tapButton("map.spot.openStreet")
        expectStreetWork("berlin-piece")
        app.tapButton("virtual.light.night")
        XCTAssertTrue(app.staticTexts["夜にほどける結び目"].waitForExistence(timeout: 8))
        capture("02-street-night-neon")

        app.tapButton("tab.map")
        app.tapButton("map.list")
        app.tapButton("map.row.berlin-wall")
        app.tapButton("map.spot.openDrop")
        app.tapButton("street.drop.teleport")
        app.tapButton("street.drop.claim")
        XCTAssertTrue(app.buttons["locker.equip"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["street.claimStatus"].label.contains("紫外線ニードル"))
        app.tapButton("street.drop.close")
        app.tapButton("tab.feed")
        segment("feed.section", "Locker")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "獲得済み")).firstMatch.waitForExistence(timeout: 8))
        capture("08-locker")
        app.tapButton("locker.equip")
        XCTAssertTrue(app.buttons["tab.spray"].isSelected)
        app.tapButton("virtual.light.night")
        app.tapButton("spray.capWheel")
        for id in ["spray.cap.needle", "spray.color.reward", "spray.finish.uvnight"] {
            let choice = app.buttons[id].firstMatch
            app.reveal(choice)
            XCTAssertTrue(choice.isSelected, id)
        }
        app.tapButton("spray.tools.close")
        let wall = app.descendants(matching: .any)["virtual.pointer"].firstMatch
        for _ in 0..<4 { app.tapButton("spray.shake") }
        let before = wall.screenshot().image
        let points = [CGVector(dx: 0.2, dy: 0.57), .init(dx: 0.46, dy: 0.28), .init(dx: 0.53, dy: 0.62),
                      .init(dx: 0.76, dy: 0.33), .init(dx: 0.78, dy: 0.65)]
        for (start, end) in zip(points, points.dropFirst()) {
            wall.coordinate(withNormalizedOffset: start).press(forDuration: 0.1, thenDragTo: wall.coordinate(withNormalizedOffset: end),
                                                             withVelocity: XCUIGestureVelocity(rawValue: 75), thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(app.buttons["spray.undo"].isEnabled)
        capture("03-spray-studio-night")
        let after = wall.screenshot().image
        for (start, end) in zip(points, points.dropFirst()) {
            for fraction in [0.3, 0.5, 0.7] {
                let point = CGPoint(x: start.dx + (end.dx - start.dx) * fraction, y: start.dy + (end.dy - start.dy) * fraction)
                XCTAssertGreaterThan(newVioletPixels(before: before, after: after, at: point), 2,
                                     "報酬の紫インクが線の途中にも残る。\(point)")
            }
        }
        app.tapButton("spray.layers.list")
        XCTAssertTrue(app.buttons["spray.layers.add"].waitForExistence(timeout: 8))
        capture("04-spray-layers")
    }

    func testFeedReactionsFollowingProfileAndBerlinMovie() throws {
        launch()
        app.tapButton("tab.feed")
        let hero = app.buttons["feed.drop"].firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 15))
        capture("07-feed-wall-drop")
        app.reveal(hero)
        hero.tap()
        XCTAssertTrue(app.buttons["street.drop.close"].waitForExistence(timeout: 10))
        app.tapButton("street.drop.close")
        app.tapButton("tab.feed")
        let firstHeart = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.heart.'")).firstMatch
        app.reveal(firstHeart)
        let id = String(firstHeart.identifier.dropFirst("feed.heart.".count))
        for type in ["heart", "fire"] {
            let reaction = app.buttons["feed." + type + "." + id]
            app.reveal(reaction)
            XCTAssertTrue(reaction.label.contains("0 件"))
            reaction.tap()
            let label = type == "heart" ? "ハート 1 件" : "炎 1 件"
            XCTAssertTrue(reaction.wait(for: \.label, toEqual: label, timeout: 8))
            XCTAssertFalse(reaction.isEnabled)
        }
        app.tapButton("feed.replay")
        let position = app.sliders["street.replay.seek"]
        XCTAssertTrue(position.waitForExistence(timeout: 10))
        let advanced = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated {
                guard let value = position.value as? String, let seconds = value.split(separator: " ").first else { return false }
                return (Double(seconds) ?? 0) > 0
            }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [advanced], timeout: 8), .completed)
        expectStreetWork(id)
        XCTAssertFalse(app.buttons["street.drop.close"].exists)
        app.tapButton("tab.feed")
        app.tapButton("feed.profile")
        let follow = app.buttons["profile.follow"]
        app.reveal(follow)
        follow.tap()
        XCTAssertEqual(follow.value as? String, "フォロー中")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        segment("feed.scope", "フォロー中")
        let followed = app.buttons["feed.item." + id]
        app.reveal(followed)
        XCTAssertTrue(followed.exists)
        segment("feed.section", "Profile")
        XCTAssertTrue(app.descendants(matching: .any)["profile.name"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "公開作品")).firstMatch.exists)
        app.tapButton("profile.work.berlin-piece")
        let preview = app.images["workDetail.scene.preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 15))
        let day = inkPixels(preview.screenshot().image)
        segment("workDetail.scene.lighting", "夜（街灯）")
        let nightResult = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated {
                let night = self.inkPixels(preview.screenshot().image)
                return night.purple > day.purple + 12 && night.background < day.background - 15
            }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [nightResult], timeout: 15), .completed)
        capture("09-studio-night-uv")
        segment("workDetail.mode", "タイムラプス")
        let scrub = app.sliders["workDetail.timelapse.scrubber"]
        app.reveal(scrub)
        scrub.adjust(toNormalizedSliderPosition: 0.20)
        segment("workDetail.timelapse.speed", "×1")
        let play = app.buttons["workDetail.timelapse.playPause"]
        app.reveal(play)
        play.tap()
        XCTAssertTrue(play.wait(for: \.label, toEqual: "一時停止", timeout: 5))
        play.tap()
        segment("workDetail.timelapse.speed", "×4")
        app.tapButton("workDetail.timelapse.export")
        let receipt = app.staticTexts["share.received"]
        var lastValue = "", lastAdvance = ContinuousClock.now
        while !receipt.exists {
            // 共有画面への切替時に進捗表示が消えるため、取得済みの画面階層から値を読む。
            if let current = exportProgress(in: try app.snapshot()), current != lastValue {
                lastValue = current
                lastAdvance = .now
            }
            guard lastAdvance.duration(to: .now) < .seconds(120) else {
                XCTFail("MP4 の共有先に届く前に進捗が止まりました。\(lastValue)")
                return
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertTrue(receipt.label.hasSuffix(".mp4"))
        app.tapButton("share.close")
        XCTAssertTrue(receipt.waitForNonExistence(timeout: 5))
    }

    private func exportProgress(in snapshot: any XCUIElementSnapshot) -> String? {
        if snapshot.identifier == "workDetail.timelapse.progress" { return snapshot.value as? String }
        for child in snapshot.children {
            if let value = exportProgress(in: child) { return value }
        }
        return nil
    }

    func testDeletePublishedWorkFromStudioRemovesItAcrossTabsAndRelaunch() {
        launch()
        app.tapButton("tab.spray")
        let wall = app.descendants(matching: .any)["virtual.pointer"].firstMatch
        XCTAssertTrue(wall.waitForExistence(timeout: 10))
        wall.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).press(forDuration: 0.4)
        app.tapButton("spray.save")
        app.tapButton("spray.save.confirm")
        XCTAssertTrue(app.descendants(matching: .any)["spray.saved"].firstMatch.waitForExistence(timeout: 10))

        app.tapButton("tab.feed")
        segment("feed.section", "Profile")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'worksList.row.'")).firstMatch
        app.reveal(row)
        let id = String(row.identifier.dropFirst("worksList.row.".count))
        app.tapButton("profile.delete." + id)
        app.tapButton("work.delete.cancel")
        app.tapButton("worksList.row." + id)
        app.tapButton("profile.publish")
        app.tapButton("profile.publish.spot")
        app.buttons["東京・明け方の鉄扉（練習地点）"].tap()
        app.tapButton("profile.publish.confirm")
        XCTAssertTrue(app.buttons["profile.unpublish"].waitForExistence(timeout: 10))
        app.tapButton("tab.map")
        app.tapButton("map.filter.mine")
        app.tapButton("map.list")
        XCTAssertTrue(app.buttons["map.row." + id].waitForExistence(timeout: 10))
        app.tapButton("tab.feed")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        segment("feed.section", "Feed")
        app.tapButton("feed.item." + id)
        app.tapButton("workDetail.delete")
        app.tapButton("work.delete.confirm")
        XCTAssertTrue(app.navigationBars["作品スタジオ"].waitForNonExistence(timeout: 10))
        XCTAssertFalse(app.buttons["feed.item." + id].exists)
        segment("feed.section", "Profile")
        XCTAssertTrue(app.staticTexts["保存した作品はありません"].waitForExistence(timeout: 10))
        app.tapButton("tab.map")
        XCTAssertTrue(app.staticTexts["該当する地点はありません"].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        app.tapButton("tab.feed")
        segment("feed.section", "Profile")
        XCTAssertTrue(app.staticTexts["保存した作品はありません"].waitForExistence(timeout: 10))
    }

    func testMapAndFeedControlsAtLargestDynamicType() {
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        app.tapButton("tab.map")
        let expand = app.buttons["map.filters.expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 10))
        func check(_ control: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
            app.reveal(control, forwardSearch: 24, file: file, line: line)
            let bounds = control.frame, screen = app.windows.firstMatch.frame
            XCTAssertTrue(control.isHittable && control.isEnabled, control.identifier, file: file, line: line)
            XCTAssertGreaterThanOrEqual(bounds.minX, screen.minX, file: file, line: line)
            XCTAssertLessThanOrEqual(bounds.maxX, screen.maxX, file: file, line: line)
            XCTAssertGreaterThanOrEqual(bounds.width, 44, file: file, line: line)
            XCTAssertGreaterThanOrEqual(bounds.height, 44, file: file, line: line)
        }
        for id in ["map.filter.livedrops", "map.filter.nightneon", "map.filter.openwalls", "map.filter.mine",
                   "map.filter.all", "map.city.tokyo", "map.city.london", "map.city.nyc", "map.city.berlin"] {
            expand.tap()
            let button = app.buttons[id]
            check(button)
            button.tap()
        }
        app.tapButton("map.list")
        app.tapButton("map.row.berlin-wall")
        for id in ["map.spot.openStreet", "map.spot.openDrop", "map.spot.walk"] { check(app.buttons[id]) }
        check(app.switches["map.subscribe"].firstMatch)
        let close = app.buttons["map.spot.close"]
        check(close)
        close.tap()
        app.tapButton("tab.feed")
        check(app.buttons["feed.drop"].firstMatch)
        check(app.buttons["feed.refresh"])
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.item.'")).firstMatch
        check(card)
        check(app.buttons["feed.profile"].firstMatch)
        check(app.buttons["feed.replay"].firstMatch)
        let sections = app.buttons["feed.section"]
        check(sections)
        sections.tap()
        app.buttons["Profile"].tap()
        XCTAssertTrue(app.staticTexts["profile.name"].waitForExistence(timeout: 10))
    }

    private func expectStreetWork(_ id: String) {
        let sameWork = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", id),
                                                 object: app.buttons["street.pieces"])
        XCTAssertEqual(XCTWaiter.wait(for: [sameWork], timeout: 10), .completed)
    }

    private func pin(_ city: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "map.pin." + city + "-wall").firstMatch
    }

    private func segment(_ id: String, _ title: String) {
        let button = app.segmentedControls[id].buttons[title]
        app.reveal(button)
        button.tap()
        XCTAssertTrue(button.isSelected)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        attachment.name = name + ".png"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func newVioletPixels(before: UIImage, after: UIImage, at point: CGPoint) -> Int {
        guard let left = before.cgImage, let right = after.cgImage else { return 0 }
        let region = CGRect(x: CGFloat(left.width) * point.x - 10, y: CGFloat(left.height) * point.y - 10,
                            width: 21, height: 21).integral
        func colors(_ frame: CGImage) -> [UInt8] {
            guard let crop = frame.cropping(to: region) else { return [] }
            return rgba(crop, width: crop.width, height: crop.height)
        }
        let a = colors(left), b = colors(right)
        guard a.count == b.count else { return 0 }
        return stride(from: 0, to: a.count, by: 4).count { i in
            let red = Int(b[i]) - Int(a[i]), green = Int(b[i + 1]) - Int(a[i + 1]), blue = Int(b[i + 2]) - Int(a[i + 2])
            return red > green + 1 && blue > green + 3
        }
    }

    private func inkPixels(_ image: UIImage) -> (purple: Int, background: Int) {
        guard let source = image.cgImage else { XCTFail("画像がありません"); return (0, 0) }
        let w = 192, h = 144
        let rgb = rgba(source, width: w, height: h)
        let purple = stride(from: 0, to: rgb.count, by: 4).count { i in
            let r = Int(rgb[i]), g = Int(rgb[i + 1]), b = Int(rgb[i + 2])
            return r - g > 22 && b - g > 45 && b > 120
        }
        let neutral = stride(from: 0, to: rgb.count, by: 4).map { Int(rgb[$0 + 1]) }.sorted()
        return (purple, neutral[neutral.count / 2])
    }

    private func rgba(_ source: CGImage, width w: Int, height h: Int) -> [UInt8] {
        var rgb = [UInt8](repeating: 0, count: w * h * 4)
        let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        rgb.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                    bytesPerRow: 4 * w, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: format)!
            context.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return rgb
    }
}
