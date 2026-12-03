import XCTest
import AVFoundation
@testable import PaceRunnerShared

/// Tests for the completion signal that gates ending an auto-ending workout.
///
/// The end-of-workout announcement was cut off because the workout ended on a
/// flat 4s timer while the announcement itself ran longer — the spoken pace form
/// ("9 minutes 30 seconds per mile") is far longer than the "9:30" that budget
/// was sized for. The queue underneath had the same problem: a hardcoded 2.0s
/// "assume it finished". Completion now comes from the synthesizer delegate.
///
/// The contract these tests pin down: `playImportantAlert`'s completion is
/// called exactly once, on every path — spoken, cancelled, or never spoken at
/// all. A caller gating teardown on it must never be stranded.
final class AutoEndAnnouncementTests: XCTestCase {

    /// Captures utterances so a test can play the part of the speech delegate.
    private final class RecordingSynthesizer: AVSpeechSynthesizer {
        var captured: [AVSpeechUtterance] = []
        var stopImmediateCount = 0

        override func speak(_ utterance: AVSpeechUtterance) {
            captured.append(utterance)
        }

        override func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
            if boundary == .immediate { stopImmediateCount += 1 }
            return true
        }
    }

    private func makeEngine() -> (AudioEngine, RecordingSynthesizer) {
        let synth = RecordingSynthesizer()
        let engine = AudioEngine(
            speechProvider: { synth },
            dateProvider: { Date(timeIntervalSince1970: 1_700_000_000) }
        )
        return (engine, synth)
    }

    // MARK: - The announcement is allowed to finish

    func testCompletionDoesNotFireWhileStillSpeaking() {
        let (engine, synth) = makeEngine()
        var finished = false

        engine.playImportantAlert("Workout complete. Average pace 9 minutes per mile") {
            finished = true
        }

        XCTAssertEqual(synth.captured.count, 1, "the announcement should have started")
        XCTAssertFalse(finished,
            "ending the workout must wait for the announcement, not a fixed timer")
    }

    func testCompletionFiresWhenSpeechFinishes() {
        let (engine, synth) = makeEngine()
        var finished = false

        engine.playImportantAlert("Workout complete") { finished = true }
        guard let utterance = synth.captured.last else {
            return XCTFail("nothing was spoken")
        }

        engine.handleImportantSpeechEnded(utterance)

        XCTAssertTrue(finished, "completion should fire once the utterance finishes")
    }

    /// An interruption (a call, Siri, the audio-session interruption path) cancels
    /// mid-utterance. The caller still has to be released.
    func testCompletionFiresWhenSpeechIsCancelled() {
        let (engine, synth) = makeEngine()
        var finished = false

        engine.playImportantAlert("Workout complete") { finished = true }
        guard let utterance = synth.captured.last else {
            return XCTFail("nothing was spoken")
        }

        engine.speechSynthesizer(synth, didCancel: utterance)

        XCTAssertTrue(finished, "a cancelled announcement must still release the caller")
    }

    /// The delegate callback and the watchdog can both arrive. Ending twice would
    /// try to end an already-ended workout.
    func testCompletionFiresExactlyOnce() {
        let (engine, synth) = makeEngine()
        var count = 0

        engine.playImportantAlert("Workout complete") { count += 1 }
        guard let utterance = synth.captured.last else {
            return XCTFail("nothing was spoken")
        }

        engine.handleImportantSpeechEnded(utterance)   // delegate
        engine.handleImportantSpeechEnded(utterance)   // watchdog, later
        engine.speechSynthesizer(synth, didFinish: utterance)

        XCTAssertEqual(count, 1, "completion must be idempotent")
    }

    /// A callback for an utterance that is no longer current must not fire the
    /// completion belonging to a newer one.
    func testStaleUtteranceCallbackIsIgnored() {
        let (engine, synth) = makeEngine()

        var firstDone = false
        engine.playImportantAlert("Mile 1 complete") { firstDone = true }
        guard let first = synth.captured.last else { return XCTFail("no first utterance") }
        engine.handleImportantSpeechEnded(first)
        XCTAssertTrue(firstDone)

        var secondDone = false
        engine.playImportantAlert("Workout complete") { secondDone = true }

        // The old utterance reports again — must not complete the new one.
        engine.handleImportantSpeechEnded(first)
        XCTAssertFalse(secondDone, "a stale callback must not complete a newer announcement")

        guard let second = synth.captured.last, second !== first else {
            return XCTFail("expected a distinct second utterance")
        }
        engine.handleImportantSpeechEnded(second)
        XCTAssertTrue(secondDone)
    }

    // MARK: - Paths where nothing is spoken

    /// The failure this most needed guarding against: with voice alerts off,
    /// nothing is ever spoken, so a completion-gated auto-end would hang forever.
    func testCompletionFiresImmediatelyWhenVoiceIsDisabled() {
        let (engine, synth) = makeEngine()
        engine.setVoiceAlertsEnabled(false)
        var finished = false

        engine.playImportantAlert("Workout complete") { finished = true }

        XCTAssertTrue(synth.captured.isEmpty, "nothing should be spoken")
        XCTAssertTrue(finished,
            "with voice off the workout must still end — the completion cannot be skipped")
    }

    /// Turning voice off while the announcement is in flight discards it; whoever
    /// was waiting on it must be released rather than left hanging.
    func testDisablingVoiceMidAnnouncementReleasesTheWaiter() {
        let (engine, _) = makeEngine()
        var finished = false

        engine.playImportantAlert("Workout complete") { finished = true }
        XCTAssertFalse(finished)

        engine.setVoiceAlertsEnabled(false)

        XCTAssertTrue(finished,
            "discarding the announcement must still release the caller")
    }

    func testDisablingVoiceReleasesQueuedWaitersToo() {
        let (engine, _) = makeEngine()
        var firstDone = false
        var secondDone = false

        engine.playImportantAlert("Mile 5 complete") { firstDone = true }
        engine.playImportantAlert("Workout complete") { secondDone = true }

        engine.setVoiceAlertsEnabled(false)

        XCTAssertTrue(firstDone, "in-flight announcement's waiter released")
        XCTAssertTrue(secondDone, "queued announcement's waiter released")
    }

    // MARK: - Queue keeps draining

    func testQueueAdvancesAfterACompletion() {
        let (engine, synth) = makeEngine()

        engine.playImportantAlert("Mile 5 complete")
        engine.playImportantAlert("Workout complete")

        XCTAssertEqual(synth.captured.count, 1,
            "the second announcement must wait its turn, not overlap")

        engine.handleImportantSpeechEnded(synth.captured[0])

        XCTAssertEqual(synth.captured.count, 2, "the queue should advance on completion")
        XCTAssertEqual(synth.captured[1].speechString, "Workout complete")
    }

    /// Callers that do not care when speech ends keep working unchanged.
    func testFireAndForgetCallersStillWork() {
        let (engine, synth) = makeEngine()

        engine.playImportantAlert("Mile 1 complete. Pace 9 minutes per mile")

        XCTAssertEqual(synth.captured.count, 1)
        XCTAssertEqual(synth.captured[0].speechString,
                       "Mile 1 complete. Pace 9 minutes per mile")
    }
}
