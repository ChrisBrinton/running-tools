import XCTest
import AVFoundation
@testable import PaceRunnerShared

/// Regression tests for the "Voice Alerts Enabled" setting.
///
/// The toggle wrote `AppSettings.voiceAlertsEnabled`, persisted it, and synced
/// it to the watch — but nothing at playback ever read it, so turning voice
/// cues off did nothing. Five separate speech call sites each would have had to
/// check it; none did. The switch is now enforced inside AudioEngine, at the two
/// entry points every spoken path funnels through.
final class VoiceAlertToggleTests: XCTestCase {

    /// Counts utterances instead of speaking them.
    private final class CountingSynthesizer: AVSpeechSynthesizer {
        var spoken: [String] = []
        var stopImmediateCount = 0

        override func speak(_ utterance: AVSpeechUtterance) {
            spoken.append(utterance.speechString)
        }

        override func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
            if boundary == .immediate { stopImmediateCount += 1 }
            return true
        }
    }

    private func makeEngine() -> (AudioEngine, CountingSynthesizer) {
        let synth = CountingSynthesizer()
        // A fixed date keeps the 30s alert throttle out of the way.
        let engine = AudioEngine(
            speechProvider: { synth },
            dateProvider: { Date(timeIntervalSince1970: 1_700_000_000) }
        )
        return (engine, synth)
    }

    // MARK: - The switch silences every path

    func testDisabledSuppressesPaceCues() {
        let (engine, synth) = makeEngine()
        engine.setVoiceAlertsEnabled(false)

        engine.playVoiceAlert("Speed up")

        XCTAssertTrue(synth.spoken.isEmpty,
                      "pace cues must be silent when voice alerts are off")
    }

    /// "Important" alerts bypass the throttle; they must NOT bypass the switch.
    /// This is the path mile markers, segment transitions and workout-complete
    /// all use.
    func testDisabledSuppressesImportantAlerts() {
        let (engine, synth) = makeEngine()
        engine.setVoiceAlertsEnabled(false)

        engine.playImportantAlert("Mile 1 complete. Pace 9 minutes per mile")
        engine.playImportantAlert("Workout complete")

        XCTAssertTrue(synth.spoken.isEmpty,
                      "important alerts must respect the master switch")
    }

    func testEnabledStillSpeaks() {
        let (engine, synth) = makeEngine()
        engine.setVoiceAlertsEnabled(true)

        engine.playVoiceAlert("Speed up")

        XCTAssertEqual(synth.spoken, ["Speed up"])
    }

    /// Default is on, so an existing install is unaffected until the user opts out.
    func testVoiceIsEnabledByDefault() {
        let (engine, synth) = makeEngine()

        engine.playVoiceAlert("Slow down")

        XCTAssertEqual(synth.spoken, ["Slow down"])
    }

    // MARK: - Mid-run changes

    func testTurningOffMidRunStopsSpeakingImmediately() {
        let (engine, synth) = makeEngine()
        engine.setVoiceAlertsEnabled(true)
        engine.playVoiceAlert("Speed up")
        XCTAssertEqual(synth.spoken.count, 1)

        engine.setVoiceAlertsEnabled(false)

        XCTAssertGreaterThan(synth.stopImmediateCount, 0,
            "disabling must cut off an in-flight utterance, not wait for it to finish")

        engine.playVoiceAlert("Slow down")
        engine.playImportantAlert("Mile 2 complete")
        XCTAssertEqual(synth.spoken.count, 1, "nothing further should be spoken")
    }

    func testTurningBackOnResumesSpeaking() {
        let (engine, synth) = makeEngine()
        engine.setVoiceAlertsEnabled(false)
        engine.playVoiceAlert("Speed up")
        XCTAssertTrue(synth.spoken.isEmpty)

        engine.setVoiceAlertsEnabled(true)
        engine.playImportantAlert("Mile 2 complete")

        XCTAssertEqual(synth.spoken, ["Mile 2 complete"])
    }

    /// Queued announcements must be dropped, not replayed when re-enabled.
    func testQueuedAlertsAreDiscardedWhileDisabled() {
        let (engine, synth) = makeEngine()
        engine.setVoiceAlertsEnabled(true)
        engine.playImportantAlert("Mile 1 complete")

        engine.setVoiceAlertsEnabled(false)
        engine.setVoiceAlertsEnabled(true)

        XCTAssertFalse(synth.spoken.contains("Mile 1 complete") && synth.spoken.count > 1,
            "a suppressed announcement must not resurface later")
    }

    // MARK: - The setting actually reaches the engine

    /// The missing link in the original bug: the value was stored and synced but
    /// never handed to the audio layer.
    func testSettingValueIsWhatGatesTheEngine() {
        for enabled in [true, false] {
            let (engine, synth) = makeEngine()
            var settings = AppSettings()
            settings.voiceAlertsEnabled = enabled

            // Mirrors what WorkoutManager does at start and on each pace update.
            engine.setVoiceAlertsEnabled(settings.voiceAlertsEnabled)
            engine.playVoiceAlert("Speed up")

            XCTAssertEqual(synth.spoken.isEmpty, !enabled,
                "voiceAlertsEnabled=\(enabled) should produce spoken=\(enabled)")
        }
    }

    func testAppSettingsRoundTripsTheFlag() throws {
        var settings = AppSettings()
        settings.voiceAlertsEnabled = false

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)

        XCTAssertFalse(decoded.voiceAlertsEnabled,
                       "the flag must survive persistence and watch sync")
    }
}
