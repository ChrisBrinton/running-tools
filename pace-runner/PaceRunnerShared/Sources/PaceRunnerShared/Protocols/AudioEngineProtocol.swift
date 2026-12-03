import Foundation
import AVFoundation

/// Protocol for audio tempo beats and voice alerts
///
/// AudioEngine generates:
/// - Tempo beats: Sample-accurate metronome clicks at target cadence
/// - Voice alerts: TTS announcements for mile markers and pace deviations
///
/// Constitution: ±5ms timing accuracy, minimal CPU for battery efficiency
public protocol AudioEngineProtocol: AnyObject {
    /// Whether audio is currently playing
    var isPlaying: Bool { get }

    /// Configure audio session and engine
    func setup() throws

    /// Start tempo beats at specified BPM
    /// - Parameter bpm: Beats per minute (cadence)
    func startTempoBeats(bpm: Int) throws

    /// Stop tempo beats
    func stopTempoBeats()

    /// Play voice alert
    /// - Parameter message: Text to speak
    func playVoiceAlert(_ message: String)

    /// Update tempo to new BPM
    /// - Parameter bpm: New beats per minute
    func updateTempo(bpm: Int) throws

    /// Sets the metronome volume
    /// - Parameter volume: 0.0 (silent) to 1.0 (max)
    func setMetronomeVolume(_ volume: Float)

    /// Sets the master volume for all audio output
    /// - Parameter volume: 0.0 (silent) to 1.0 (max)
    func setMasterVolume(_ volume: Float)

    /// Sets the beat volume multiplier (gain boost for metronome/debug sounds)
    /// - Parameter volume: 0.0 (silent) to 30.0 (30x boost)
    func setBeatVolume(_ volume: Float)

    /// Updates volume based on pace deviation (adaptive metronome)
    /// - Parameters:
    ///   - deviationSeconds: Absolute deviation from target pace in seconds
    ///   - toleranceSeconds: Tolerance before metronome starts playing
    ///   - maxDeviationSeconds: Deviation at which volume reaches maximum
    ///   - minVolume: Minimum volume when barely outside tolerance (0.0-1.0)
    ///   - maxVolume: Maximum volume when far off pace (0.0-1.0)
    func updateVolumeForDeviation(
        deviationSeconds: Int,
        toleranceSeconds: Int,
        maxDeviationSeconds: Int,
        minVolume: Float,
        maxVolume: Float
    )

    /// Updates beat frequency based on pace direction
    /// - Parameter isTooSlow: true = higher pitch (encourage speed up), false = lower pitch (encourage slow down)
    func updateBeatFrequency(isTooSlow: Bool)

    /// Reset beat frequency to normal pitch (on-pace)
    func resetBeatFrequency()

    /// Set emphasis beat mode for pace direction feedback
    /// - Parameter mode: 1 = upbeat (speed up), -1 = downbeat (slow down), 0 = normal
    func setEmphasisBeatMode(_ mode: Int)

    /// Suppresses the emphasis tone so every beat sounds identical.
    ///
    /// Mode 0 is not neutral to the ear — it still plays the distinct emphasis
    /// tone. Use this while the metronome demonstrates footfall rhythm rather
    /// than directing pace.
    /// - Parameter suppressed: true to make emphasis slots use the regular tone.
    func setEmphasisBeatsSuppressed(_ suppressed: Bool)

    /// Configures emphasis beat settings
    /// - Parameters:
    ///   - enabled: Whether emphasis beats are enabled
    ///   - interval: Play emphasis beat every Nth beat (2, 4, or 8)
    ///   - audioBeatsEnabled: Whether regular metronome beats are enabled
    func configureEmphasisBeat(enabled: Bool, interval: Int, audioBeatsEnabled: Bool)

    /// Configures the sound profile for beat generation
    /// - Parameter profile: The sound profile to use for regular and emphasis beats
    func configureSoundProfile(_ profile: BeatSoundProfile)

    /// Plays a debug sound (woodblock) for GPS filtering feedback
    func playDebugSound()

    /// Plays 3 debug sounds at startup to confirm audio is working
    func playDebugSoundsStartup()

    /// Enables or disables all spoken output. Disabling clears any queued
    /// announcement and stops mid-utterance.
    /// - Parameter enabled: false to silence every voice path.
    func setVoiceAlertsEnabled(_ enabled: Bool)

    /// Whether voice synthesis is currently speaking
    var isSpeaking: Bool { get }

    /// Play an important voice alert that bypasses throttling.
    /// Used for mile markers and workout completion announcements.
    /// Will queue if speech is already playing.
    /// - Parameters:
    ///   - message: Text to speak.
    ///   - completion: Invoked once the announcement has finished speaking, was
    ///     cancelled, or could not be spoken at all (voice alerts off). Always
    ///     called exactly once, so a caller may safely gate work on it — the
    ///     auto-end path waits on it before ending the workout.
    func playImportantAlert(_ message: String, completion: (() -> Void)?)

    /// Cleanup audio resources
    func teardown()
}

public extension AudioEngineProtocol {
    /// Fire-and-forget convenience for callers that do not need to know when the
    /// announcement finishes.
    func playImportantAlert(_ message: String) {
        playImportantAlert(message, completion: nil)
    }
}
