import AVFAudio
import CoreHaptics
import CoreMotion
import UIKit
import XCTest
@testable import Graffix_AR

@MainActor
final class SpraySensoryTests: XCTestCase {
    private func frame(_ id: UInt64, hiss: UInt16 = 6000, rattle: UInt16 = 0) -> AudioSensoryF {
        .init(frameId: id, canvasMs: 16, rattleBps: rattle, hissBps: hiss, pitchHz: 2400, hapticBps: 5200)
    }

    func testAVAudioSourceNodeOfflineHissAndRattleDecayToSilence() throws {
        let source = CanAudioSource(sampleRate: 48_000)
        let graph = AVAudioEngine()
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        // Install manual rendering before introducing the source: no hardware I/O participates.
        try graph.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
        let node = source.makeNode(format: format)
        graph.attach(node)
        try graph.connectNode(node, to: graph.mainMixerNode, format: format)
        try graph.start()
        defer { graph.stop() }
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: graph.manualRenderingFormat, frameCapacity: 1024))
        func block() throws -> [Float] {
            let status = try graph.renderOffline(1024, to: buffer)
            XCTAssertEqual(status, .success)
            let channel = try XCTUnwrap(buffer.floatChannelData?[0])
            return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        }
        XCTAssertTrue(try block().allSatisfy { $0 == 0 })
        XCTAssertTrue(source.enqueue(.init(hiss: 0.8, pitchHz: 2500)))
        let hiss = try block()
        XCTAssertTrue(hiss.allSatisfy { $0.isFinite && abs($0) <= 1 })
        XCTAssertGreaterThan(hiss.map(abs).max()!, 0.035)
        XCTAssertTrue(source.enqueue(.init(hiss: 0, pitchHz: 0)))
        _ = try block()
        XCTAssertTrue(try block().allSatisfy { $0 == 0 })
        XCTAssertTrue(source.enqueue(.init(collision: 0.9)))
        let hit = try block()
        XCTAssertTrue(hit.allSatisfy(\.isFinite))
        XCTAssertGreaterThan(hit.map(abs).max()!, 0.06)
        for _ in 0..<25 { XCTAssertTrue(try block().allSatisfy(\.isFinite)) }
        XCTAssertTrue(try block().allSatisfy { $0 == 0 })
        XCTAssertTrue(source.enqueue(.init(hiss: 1, pitchHz: 2200, collision: 1)))
        _ = try block()
        source.requestRelease()
        let exit = try block()
        XCTAssertGreaterThan(exit.prefix(100).map(abs).max()!, 0.01)
        XCTAssertTrue(exit.dropFirst(400).allSatisfy { $0 == 0 })
        XCTAssertTrue(try block().allSatisfy { $0 == 0 })
    }

    func testHissRampsAcrossFramesWithoutRestartingAtUnchangedTarget() {
        var synth = CanSynthesizer(sampleRate: 48_000)
        synth.setHiss(level: 1, pitchHz: 1800)
        for sample in 1...400 {
            let previous = synth.gain
            // A new display frame with identical setpoints during the 8.33 ms ramp.
            if sample == 200 { synth.setHiss(level: 1, pitchHz: 1800) }
            XCTAssertTrue(synth.nextSample().isFinite)
            XCTAssertEqual(synth.gain - previous, 1 / 400, accuracy: 0.00001)
        }
        XCTAssertEqual(synth.gain, 1)
        synth.setHiss(level: 0, pitchHz: 0)
        for _ in 0..<400 { _ = synth.nextSample() }
        XCTAssertEqual(synth.gain, 0)
        XCTAssertEqual(synth.nextSample(), 0)
    }

    func testCapPitchChangesSpectrumOfSameNoiseAtSameLevel() {
        func roughness(_ hz: UInt16) -> Float {
            var synth = CanSynthesizer(sampleRate: 44_100)
            synth.setHiss(level: 0.75, pitchHz: hz)
            var power: Float = 0, differences: Float = 0
            var previous: Float = 0
            for index in 0..<8192 {
                let value = synth.nextSample()
                if index >= 512 { power += value * value; differences += (value - previous) * (value - previous) }
                previous = value
            }
            return differences / power
        }
        XCTAssertGreaterThan(abs(roughness(1400) - roughness(4100)), 0.04)
    }

    func testScheduledImpulseBeginsInsideBuffer() {
        let rate = 48_000.0, start = AVAudioTime.hostTime(forSeconds: 1)
        let source = CanAudioSource(sampleRate: rate)
        XCTAssertTrue(source.enqueue(.init(hostTime: start + AVAudioTime.hostTime(forSeconds: 0.004), collision: 1)))
        var samples = Array(repeating: Float.zero, count: 512)
        samples.withUnsafeMutableBufferPointer { source.render(hostTime: start, samples: $0) }
        XCTAssertTrue(samples.prefix(191).allSatisfy { $0 == 0 })
        XCTAssertGreaterThan(samples[192..<212].map(abs).max()!, 0.04)
    }

    private final class Recorder: CanFeedbackOutput {
        var starts = 0, stops = 0
        var played = [CanFeedbackFrame]()
        func start() { starts += 1 }
        func stop() { stops += 1 }
        func play(_ cue: CanFeedbackFrame) { played.append(cue) }
    }

    func testBothOutputsReceiveSameCoreFrameDeadlineAndLifecycleStop() {
        let audio = Recorder(), haptic = Recorder(), events = NotificationCenter()
        let feedback = SensoryCoordinator(audio: audio, haptics: haptic, events: events, deadline: { 81_234 })
        var releases = 0
        feedback.onReset = { releases += 1 }
        feedback.activate()
        let first = frame(4, rattle: 1234)
        feedback.apply(first, sharpness: 0.7)
        feedback.apply(first, sharpness: 0.7)
        feedback.apply(frame(3), sharpness: 0.7)
        XCTAssertEqual(haptic.played, [.init(audio: first, sharpness: 0.7, hostTime: 81_234)])
        XCTAssertEqual(audio.played, haptic.played)
        events.post(name: UIApplication.willResignActiveNotification, object: nil)
        feedback.apply(frame(5), sharpness: 0.1)
        XCTAssertEqual(audio.stops, 1)
        XCTAssertEqual(haptic.stops, 1)
        XCTAssertEqual(audio.played.count, 1)
        events.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        feedback.apply(frame(6), sharpness: 0.2)
        XCTAssertEqual(audio.played.last?.audio.frameId, 6)
        feedback.deactivate()
        feedback.apply(frame(7), sharpness: 0.1)
        XCTAssertEqual(releases, 2)
        XCTAssertEqual(audio.played.count, 2)
        XCTAssertEqual(audio.played, haptic.played)
    }

    func testContinuousHapticParametersPreserveCoreLevelAndCapDensity() throws {
        let cue = CanFeedbackFrame(audio: frame(11), sharpness: 0.72, hostTime: 50)
        let parameters = SprayHapticEngine.continuousParameters(for: cue)
        let gain = try XCTUnwrap(parameters.first { $0.parameterID == .hapticIntensityControl })
        let sharpness = try XCTUnwrap(parameters.first { $0.parameterID == .hapticSharpnessControl })
        XCTAssertEqual(gain.value, 0.52, accuracy: 0.00001)
        XCTAssertEqual(sharpness.value, 0.72, accuracy: 0.00001)
    }

    func testForegroundAndExplicitActivationRecoverWithoutAResumptionMessage() {
        let audio = Recorder(), haptics = Recorder(), events = NotificationCenter()
        let feedback = SensoryCoordinator(audio: audio, haptics: haptics, events: events)
        feedback.activate()
        feedback.interruptionBegan()
        XCTAssertFalse(feedback.isRunning)
        events.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        feedback.apply(frame(4), sharpness: 0.5)
        feedback.interruptionBegan()
        XCTAssertFalse(feedback.isRunning)
        feedback.deactivate()
        feedback.activate()
        feedback.apply(frame(1), sharpness: 0.8)
        XCTAssertEqual(audio.played.map(\.audio.frameId), [4, 1])
        XCTAssertEqual(audio.played, haptics.played)
    }

    func testUnsupportedHapticsAndIndependentMute() {
        let audio = Recorder(), haptics = SprayHapticEngine(supported: false)
        let feedback = SensoryCoordinator(audio: audio, haptics: haptics)
        feedback.activate()
        haptics.click()
        feedback.apply(frame(1, rattle: 10_000), sharpness: 1)
        feedback.audioEnabled = false
        feedback.apply(frame(2), sharpness: 0.5)
        feedback.hapticsEnabled = false
        feedback.audioEnabled = true
        feedback.apply(frame(3), sharpness: 0.5)
        feedback.deactivate()
        XCTAssertEqual(audio.played.map(\.audio.frameId), [1, 3])
    }

    func testInterruptionEndingAfterForegroundRetriesOnlyEnabledAudio() {
        let audio = Recorder(), haptics = Recorder(), events = NotificationCenter()
        let feedback = SensoryCoordinator(audio: audio, haptics: haptics, events: events)
        feedback.activate()
        feedback.interruptionBegan()
        events.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        let audioStarts = audio.starts, hapticStarts = haptics.starts
        feedback.interruptionEnded(shouldResume: true)
        XCTAssertEqual(audio.starts, audioStarts + 1)
        XCTAssertEqual(haptics.starts, hapticStarts)
        feedback.audioEnabled = false
        feedback.interruptionEnded(shouldResume: true)
        XCTAssertEqual(audio.starts, audioStarts + 1)
    }

    func testAccelerometerRejectsGravityAndNonfiniteAndSaturatesAtHardImpact() {
        XCTAssertEqual(CanMotionSensor.impulse(for: .init(x: 0, y: -1, z: 0)), 0)
        XCTAssertEqual(CanMotionSensor.impulse(for: .init(x: .nan, y: 1, z: 2)), 0)
        XCTAssertEqual(CanMotionSensor.impulse(for: .init(x: 2.95, y: 0, z: 0)), 5000)
        XCTAssertEqual(CanMotionSensor.impulse(for: .init(x: 0, y: -6, z: 0)), 10_000)
    }
}
