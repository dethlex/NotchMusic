import Combine
import Foundation

/// Names a track for a moment when it starts playing; the collapsed notch shows it in a strip below.
@MainActor
final class TrackAnnouncer: ObservableObject {
    static let enabledKey = "announceTrackChanges"

    @Published private(set) var track: TrackInfo?
    private(set) var isEnabled: Bool
    /// The expanded panel shows the track itself.
    var isPanelExpanded = false {
        didSet { if isPanelExpanded { dismiss() } }
    }

    private let defaults: UserDefaults
    private let duration: Duration
    private var lastPlayed: TrackInfo?
    private var hiding: Task<Void, Never>?
    private var playerSink: AnyCancellable?

    init(defaults: UserDefaults = .standard, duration: Duration = .seconds(3)) {
        self.defaults = defaults
        self.duration = duration
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    func follow(_ player: PlayerState) {
        playerSink = player.$track.combineLatest(player.$status).sink { [weak self] track, status in
            self?.playerChanged(track: track, status: status)
        }
    }

    /// Returns the task that ends the announcement, if one was started.
    @discardableResult
    func playerChanged(track: TrackInfo?, status: PlaybackStatus) -> Task<Void, Never>? {
        guard status == .playing, let track else { return nil }
        let previous = lastPlayed
        lastPlayed = track
        // Compared with the track that played last, so a track switched on pause is named once it plays.
        guard let previous, !track.isSameTrack(as: previous), isEnabled, !isPanelExpanded else { return nil }
        return announce(track)
    }

    @discardableResult
    func announce(_ track: TrackInfo) -> Task<Void, Never> {
        hiding?.cancel()
        self.track = track
        let task = Task { [weak self, duration] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.track = nil
        }
        hiding = task
        return task
    }

    func dismiss() {
        hiding?.cancel()
        hiding = nil
        if track != nil { track = nil }
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.enabledKey)
        if !enabled { dismiss() }
    }
}
