import XCTest

@MainActor
final class StreetSprayUITests: XCTestCase {
    private var app: XCUIApplication!
    private let simulation = UUID().uuidString

    private func launch(_ arguments: [String] = []) {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-GraffixStreetUITest"] + arguments
        app.launchEnvironment["GRAFFIX_SIMULATION"] = simulation
        app.launch()
    }

    func testStreetLightingReplayReactionsAndOnSiteReward() {
        launch()
        XCTAssertTrue(button("tab.street").isSelected)
        XCTAssertTrue(element("street.virtualWall").exists)
        XCTAssertTrue(button("virtual.light.day").isSelected)
        XCTAssertTrue(element("street.freshness").waitForExistence(timeout: 15))
        attach("street-day")
        let day = centerOfWall()
        let night = button("virtual.light.night")
        XCTAssertFalse(night.isSelected)
        XCTAssertGreaterThanOrEqual(night.frame.width, 44)
        XCTAssertGreaterThanOrEqual(night.frame.height, 44)
        night.coordinate(withNormalizedOffset: CGVector(dx: 0.83, dy: 0.82)).tap()
        XCTAssertTrue(night.isSelected)
        XCTAssertFalse(button("street.replay.pause").exists)
        XCTAssertNotEqual(day, centerOfWall(), "壁面の描画が変わる")
        attach("street-night-neon")

        tap("street.pieces")
        tap("street.piece.berlin-piece")
        tap("virtual.light.day")
        let daytimePurple = purplePixels(in: centerOfWall())
        tap("virtual.light.night")
        XCTAssertGreaterThan(purplePixels(in: centerOfWall()), daytimePurple + 20, "ベルリンの UV 塗膜が紫に発光する")
        tap("street.replay.start")
        let pause = button("street.replay.pause")
        XCTAssertTrue(pause.waitForExistence(timeout: 10))
        pause.tap()
        XCTAssertEqual(pause.label, "再生")
        let seek = app.sliders["street.replay.seek"]
        seek.adjust(toNormalizedSliderPosition: 0.18)
        let pausedAt = seek.value as? String
        tap("street.replay.speed.2")
        XCTAssertTrue(button("street.replay.speed.2").isSelected)
        pause.tap()
        let advances = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { (seek.value as? String) != pausedAt }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [advances], timeout: 8), .completed)
        tap("street.replay.close")
        for id in ["street.heart", "street.fire"] {
            XCTAssertEqual(button(id).value as? String, "0")
            tap(id)
            XCTAssertTrue(button(id).wait(for: \.isSelected, toEqual: true, timeout: 5))
            XCTAssertEqual(button(id).value as? String, "1")
        }

        tap("street.claimDrop")
        tap("street.drop.teleport")
        tap("street.drop.claim")
        XCTAssertTrue(button("locker.equip").waitForExistence(timeout: 10))
        tap("street.drop.close")
        tap("street.claimDrop")
        XCTAssertFalse(button("street.drop.claim").exists)
        tap("locker.equip")
        XCTAssertTrue(button("tab.spray").isSelected)
        XCTAssertTrue(button("spray.cap.needle").isSelected)
        tap("spray.capWheel")
        XCTAssertTrue(button("spray.color.reward").isSelected)
        XCTAssertTrue(button("spray.finish.uvnight").isSelected)
    }

    func testSprayOnSquareWallLayerEditsAndSavedGFXC() {
        launch()
        tap("tab.spray")
        let wall = element("virtual.pointer")
        XCTAssertTrue(wall.waitForExistence(timeout: 10))
        XCTAssertEqual(wall.frame.width, wall.frame.height, accuracy: 1)
        tap("spray.shake")
        let strokeRegion = CGRect(x: 0.33, y: 0.41, width: 0.12, height: 0.13)
        let bare = wallCrop(wall, region: strokeRegion)
        paint(wall, from: .init(dx: 0.25, dy: 0.6), to: .init(dx: 0.53, dy: 0.32))
        XCTAssertTrue(button("spray.undo").isEnabled)
        XCTAssertNotEqual(bare, wallCrop(wall, region: strokeRegion))
        tap("spray.undo")
        XCTAssertTrue(button("spray.redo").wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertEqual(bare, wallCrop(wall, region: strokeRegion), "Undo で下地に戻る")
        tap("spray.redo")
        XCTAssertNotEqual(bare, wallCrop(wall, region: strokeRegion), "Redo で同じ位置に塗膜が戻る")
        tap("spray.adjust")
        tap("virtual.material.metalshutter")
        XCTAssertTrue(button("virtual.material.metalshutter").isSelected)
        let tilt = app.sliders["virtual.tilt"], distance = app.sliders["virtual.distance"]
        let originalTilt = tilt.value as? String, originalDistance = distance.value as? String
        tilt.adjust(toNormalizedSliderPosition: 0.85)
        distance.adjust(toNormalizedSliderPosition: 0.32)
        XCTAssertNotEqual(tilt.value as? String, originalTilt)
        XCTAssertNotEqual(distance.value as? String, originalDistance)
        tap("spray.mode.casual")
        XCTAssertTrue(button("spray.mode.casual").isSelected)
        tap("spray.controls.close")
        tap("virtual.light.night")
        tap("spray.capWheel")
        tap("spray.finish.neonluminous")
        tap("spray.color.teal")
        XCTAssertTrue(button("spray.finish.neonluminous").isSelected)
        let teal = button("spray.color.teal")
        XCTAssertTrue(teal.isSelected)
        XCTAssertGreaterThanOrEqual(teal.frame.width, 44)
        XCTAssertGreaterThanOrEqual(teal.frame.height, 44)
        tap("spray.tools.close")
        paint(wall, from: .init(dx: 0.22, dy: 0.62), to: .init(dx: 0.46, dy: 0.32))
        paint(wall, from: .init(dx: 0.46, dy: 0.32), to: .init(dx: 0.49, dy: 0.56))
        paint(wall, from: .init(dx: 0.49, dy: 0.56), to: .init(dx: 0.77, dy: 0.32))
        tap("spray.capWheel")
        tap("spray.finish.uvnight")
        tap("spray.color.purple")
        XCTAssertTrue(button("spray.finish.uvnight").isSelected)
        XCTAssertTrue(button("spray.color.purple").isSelected)
        tap("spray.tools.close")
        paint(wall, from: .init(dx: 0.30, dy: 0.70), to: .init(dx: 0.78, dy: 0.56))
        attach("spray-studio-night")

        tap("spray.layers.list")
        tap("spray.role.tag")
        tap("spray.layers.add")
        let select = button("spray.layer.4.select")
        XCTAssertTrue(select.isSelected)
        tap("spray.layer.4.visible")
        XCTAssertEqual(button("spray.layer.4.visible").value as? String, "非表示")
        let other = button("spray.layer.3.select")
        XCTAssertLessThan(select.frame.midY, other.frame.midY)
        tap("spray.layer.4.backward")
        XCTAssertGreaterThan(select.frame.midY, other.frame.midY)
        tap("spray.layer.4.forward")
        XCTAssertLessThan(select.frame.midY, other.frame.midY)
        attach("spray-layers")
        tap("spray.layer.4.remove")
        XCTAssertFalse(select.exists)
        tap("spray.layers.close")
        tap("spray.save")
        tap("spray.save.confirm")
        XCTAssertTrue(element("spray.saved").waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        tap("tab.feed")
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "worksList.row.")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        saved.tap()
        XCTAssertTrue(app.images["workDetail.scene.preview"].waitForExistence(timeout: 10))
        app.segmentedControls["workDetail.mode"].buttons.element(boundBy: 1).tap()
        let status = app.staticTexts["workDetail.timelapse.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertTrue(status.label.contains("/ 5 ・"), "保存済み GFXC から5本のストロークを再読込する")
    }

    func testAccessibleCaptureAndSprayDockFitTheViewport() {
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait }
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        XCTAssertTrue(element("street.freshness").waitForExistence(timeout: 15))
        let street = element("street.wall")
        XCTAssertEqual(street.frame.width, street.frame.height, accuracy: 1)
        XCTAssertLessThan(street.frame.height, app.windows.firstMatch.frame.height)
        scrollTo(button("capture.start"))
        let photo = button("capture.photo"), reel = button("capture.reel"), shutter = button("capture.start")
        XCTAssertFalse(photo.frame.intersects(reel.frame))
        XCTAssertLessThanOrEqual(reel.frame.maxY, shutter.frame.minY)
        XCTAssertTrue(shutter.isHittable, "撮影ボタン \(shutter.frame) / 画面 \(app.frame)")
        tap("tab.spray")
        let wall = element("virtual.pointer")
        XCTAssertTrue(wall.waitForExistence(timeout: 15))
        XCTAssertEqual(wall.frame.width, wall.frame.height, accuracy: 1)
        XCTAssertLessThan(wall.frame.height, app.windows.firstMatch.frame.height)
        scrollTo(button("spray.trigger"))
        let shake = button("spray.shake"), trigger = button("spray.trigger")
        XCTAssertLessThanOrEqual(shake.frame.maxY, trigger.frame.minY)
        XCTAssertTrue(trigger.isHittable, "噴射ボタン \(trigger.frame) / 画面 \(app.frame)")
        tap("spray.capWheel")
        XCTAssertTrue(button("spray.tools.close").waitForExistence(timeout: 8))
    }

    private func scrollTo(_ target: XCUIElement) {
        let viewport = app.windows.firstMatch
        for _ in 0..<5 where !target.isHittable {
            let from = viewport.coordinate(withNormalizedOffset: .init(dx: 0.028, dy: 0.74))
            let to = viewport.coordinate(withNormalizedOffset: .init(dx: 0.028, dy: 0.24))
            from.press(forDuration: 0.06, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0)
        }
    }

    func testCapturePhotoAndReelPreviewWithCredits() {
        launch()
        XCTAssertTrue(element("street.freshness").waitForExistence(timeout: 15))
        tap("capture.start")
        let artist = app.switches["capture.creditArtist"]
        XCTAssertTrue(artist.waitForExistence(timeout: 15))
        XCTAssertEqual(artist.value as? String, "1")
        XCTAssertEqual(app.switches["capture.creditTrack"].value as? String, "1")
        artist.tap()
        XCTAssertEqual(artist.value as? String, "0")
        XCTAssertTrue(button("capture.share").wait(for: \.isEnabled, toEqual: true, timeout: 15))
        tap("capture.cancel")
        XCTAssertTrue(button("capture.start").waitForExistence(timeout: 10))
        tap("capture.reel")
        tap("capture.start")
        tap("capture.stop")
        let share = button("capture.share")
        XCTAssertTrue(share.waitForExistence(timeout: 120), "録画停止後に Reel のプレビューを表示する")
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 60), "クレジット付き Reel の共有準備が完了する")
        tap("capture.share")
        let activitySheet = app.otherElements["ActivityListView"]
        XCTAssertTrue(activitySheet.waitForExistence(timeout: 10))
        for id in ["header.closeButton", "Close", "閉じる", "Cancel", "キャンセル"] {
            let close = app.buttons[id].firstMatch
            if close.exists && close.isHittable { close.tap(); break }
        }
        for _ in 0..<3 where !activitySheet.waitForNonExistence(timeout: 1) {
            let top = activitySheet.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.025))
            let bottom = app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.98))
            top.press(forDuration: 0.1, thenDragTo: bottom, withVelocity: .fast, thenHoldForDuration: 0)
        }
        XCTAssertTrue(activitySheet.waitForNonExistence(timeout: 5))
        tap("capture.cancel")
        XCTAssertTrue(button("capture.start").waitForExistence(timeout: 10))
        XCTAssertTrue(button("capture.reel").isSelected)
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func button(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }
    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = button(id)
        XCTAssertTrue(target.waitForExistence(timeout: 12), id, file: file, line: line)
        if !target.isHittable {
            let scroll = app.scrollViews.firstMatch
            if scroll.exists { scroll.swipeUp() }
        }
        target.tap()
    }

    private func paint(_ wall: XCUIElement, from: CGVector, to: CGVector) {
        wall.coordinate(withNormalizedOffset: from).press(forDuration: 0.1, thenDragTo: wall.coordinate(withNormalizedOffset: to),
                                                          withVelocity: .slow, thenHoldForDuration: 0.1)
    }

    /// 比較対象に HUD と時刻表示を含めない。
    private func centerOfWall() -> Data? {
        wallCrop(element("street.wall"), region: CGRect(x: 0.2, y: 0.34, width: 0.6, height: 0.32))
    }

    private func wallCrop(_ wall: XCUIElement, region: CGRect) -> Data? {
        guard let image = wall.screenshot().image.cgImage else { XCTFail("壁面画像"); return nil }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let crop = CGRect(x: w * region.minX, y: h * region.minY, width: w * region.width, height: h * region.height)
        return image.cropping(to: crop).flatMap { UIImage(cgImage: $0).pngData() }
    }

    private func purplePixels(in data: Data?) -> Int {
        guard let data, let image = UIImage(data: data)?.cgImage else { XCTFail("UV 壁面画像"); return 0 }
        let width = 180, height = 96
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return stride(from: 0, to: pixels.count, by: 4).count { offset in
            let r = Int(pixels[offset]), g = Int(pixels[offset + 1]), b = Int(pixels[offset + 2])
            return r - g > 30 && b - g > 50 && b > 145
        }
    }

    private func attach(_ name: String) {
        let image = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        image.name = name + ".png"
        image.lifetime = .keepAlways
        add(image)
    }
}
