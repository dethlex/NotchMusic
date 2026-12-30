import Combine
import Foundation

/// Decides when the sound of the shown player is listened to and hands the bar heights to the equalizer view.
@MainActor
final class LiveEqualizer {
    static let enabledKey = "liveEqualizer"

    /// False where the system cannot tap the audio of another app.
    let isAvailable: Bool
    private(set) var isEnabled: Bool
    /// Gets the bar heights, or `nil` while there is nothing live to show. Not `@Published`: the heights
    /// change many times a second and must not re-render the panel.
    var sink: (([Float]?) -> Void)?
    var hasNotch = true {
        didSet { if hasNotch != oldValue { update() } }
    }

    private let defaults: UserDefaults
    private let makeTap: ((PlayerSource) -> AudioTap)?
    private let frameInterval: TimeInterval
    private var status = PlaybackStatus.notRunning
    private var source = PlayerSource.music
    private var tap: AudioTap?
    private var meter: SpectrumMeter?
    private var timer: Timer?
    private var sinks: Set<AnyCancellable> = []

    init(defaults: UserDefaults = .standard, makeTap: ((PlayerSource) -> AudioTap)?, frameInterval: TimeInterval = 1.0 / 30) {
        self.defaults = defaults
        self.makeTap = makeTap
        self.frameInterval = frameInterval
        isAvailable = makeTap != nil
        isEnabled = isAvailable && defaults.bool(forKey: Self.enabledKey)
    }

    func follow(_ player: PlayerState) {
        sinks = [
            player.$source.sink { [weak self] in self?.sourceChanged($0) },
            player.$status.sink { [weak self] in self?.statusChanged($0) },
        ]
    }

    func statusChanged(_ status: PlaybackStatus) {
        self.status = status
        update()
    }

    /// A tap hears one player only, so another player taking the panel needs a tap of its own.
    func sourceChanged(_ source: PlayerSource) {
        guard source != self.source else { return }
        self.source = source
        stop()
        update()
    }

    func setEnabled(_ enabled: Bool) {
        guard isAvailable, enabled != isEnabled else { return }
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.enabledKey)
        update()
    }

    /// Passes the newest heights on; the timer calls it while the tap runs.
    func tick() {
        guard let meter else { return }
        sink?(meter.take())
    }

    private func update() {
        let shouldRun = isEnabled && status == .playing && hasNotch
        if shouldRun, tap == nil, let makeTap {
            // A meter per run: whatever a stopped tap still delivers goes to its own, abandoned one.
            let meter = SpectrumMeter()
            let tap = makeTap(source)
            tap.start { samples, sampleRate in meter.feed(samples, sampleRate: sampleRate) }
            self.tap = tap
            self.meter = meter
            timer = Timer.scheduledTimer(withTimeInterval: frameInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        } else if !shouldRun {
            stop()
        }
    }

    private func stop() {
        guard let tap else { return }
        tap.stop()
        timer?.invalidate()
        self.tap = nil
        meter = nil
        timer = nil
        sink?(nil)
    }
}
