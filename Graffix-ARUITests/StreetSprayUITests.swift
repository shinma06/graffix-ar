import XCTest

@MainActor
final class StreetSprayUITests: XCTestCase {
    private var app: XCUIApplication!
    private let simulation = UUID().uuidString

    private func launch() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-GraffixStreetUITest"]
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
        tap("virtual.light.night")
        XCTAssertTrue(button("virtual.light.night").isSelected)
        XCTAssertNotEqual(day, centerOfWall(), "壁面の描画が変わる")
        attach("street-night-neon")

        tap("street.pieces")
        tap("street.piece.berlin-piece")
        tap("virtual.light.day")
        let hidden = centerOfWall()
        tap("virtual.light.night")
        XCTAssertNotEqual(hidden, centerOfWall(), "ベルリンの UV の線が現れる")
        tap("street.replay.start")
        let pause = button("street.replay.pause")
        XCTAssertTrue(pause.waitForExistence(timeout: 10))
        pause.tap()
        XCTAssertEqual(pause.label, "再生")
        app.sliders["street.replay.seek"].adjust(toNormalizedSliderPosition: 0.18)
        tap("street.replay.speed.2")
        pause.tap()
        tap("street.replay.close")
        for id in ["street.heart", "street.fire"] {
            XCTAssertEqual(button(id).value as? String, "0")
            tap(id)
            XCTAssertTrue(button(id).wait(for: \.isSelected, toEqual: true, timeout: 5))
            XCTAssertEqual(button(id).value as? String, "1")
        }

        tap("street.claimDrop")
        tap("street.drop.teleport")
        tap("street.claimDrop")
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
        paint(wall, from: .init(dx: 0.25, dy: 0.6), to: .init(dx: 0.53, dy: 0.32))
        XCTAssertTrue(button("spray.undo").isEnabled)
        tap("spray.undo")
        tap("spray.redo")
        tap("spray.adjust")
        tap("virtual.material.metalshutter")
        app.sliders["virtual.tilt"].adjust(toNormalizedSliderPosition: 0.85)
        app.sliders["virtual.distance"].adjust(toNormalizedSliderPosition: 0.32)
        tap("spray.mode.casual")
        tap("spray.controls.close")
        tap("virtual.light.night")
        tap("spray.capWheel")
        tap("spray.finish.neonluminous")
        tap("spray.color.teal")
        tap("spray.tools.close")
        paint(wall, from: .init(dx: 0.22, dy: 0.62), to: .init(dx: 0.46, dy: 0.32))
        paint(wall, from: .init(dx: 0.46, dy: 0.32), to: .init(dx: 0.49, dy: 0.56))
        paint(wall, from: .init(dx: 0.49, dy: 0.56), to: .init(dx: 0.77, dy: 0.32))
        tap("spray.capWheel")
        tap("spray.finish.uvnight")
        tap("spray.color.purple")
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
        tap("spray.layer.4.backward")
        tap("spray.layer.4.forward")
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
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10))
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
        let wall = element("street.wall")
        guard let image = wall.screenshot().image.cgImage else { XCTFail("壁面画像"); return nil }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let crop = CGRect(x: w * 0.2, y: h * 0.34, width: w * 0.6, height: h * 0.32)
        return image.cropping(to: crop).flatMap { UIImage(cgImage: $0).pngData() }
    }

    private func attach(_ name: String) {
        let image = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        image.name = name + ".png"
        image.lifetime = .keepAlways
        add(image)
    }
}
