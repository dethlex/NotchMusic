import Combine
import Foundation
import os

/// Lyrics of the current track: asks the provider once per track and remembers the answers until the app quits.
@MainActor
final class LyricsStore: ObservableObject {
    static let enabledKey = "showLyrics"
    private static let rememberedTracks = 200

    @Published private(set) var lyrics: SyncedLyrics?
    /// Whether the panel keeps room for the lyrics. While the next track's lyrics are loading it stays as it was,
    /// so the panel does not shrink and grow again on every track change.
    @Published private(set) var showsLyrics = false
    private(set) var isEnabled: Bool

    private struct Key: Hashable {
        var title: String
        var artist: String
        var album: String
    }

    private let provider: LyricsProvider
    private let defaults: UserDefaults
    private let requestDelay: Duration
    private let durationGrace: Duration
    private var isSuspended = false
    private var track: TrackInfo?
    private var loading: Task<Void, Never>?
    /// Tracks the service has answered for; nil means it has no synced lyrics.
    private var known: [Key: SyncedLyrics?] = [:]
    private var trackSink: AnyCancellable?
    private let log = Logger(subsystem: "local.notchmusic.app", category: "lyrics")

    init(
        provider: LyricsProvider,
        defaults: UserDefaults = .standard,
        requestDelay: Duration = .milliseconds(400),
        durationGrace: Duration = .milliseconds(1500)
    ) {
        self.provider = provider
        self.defaults = defaults
        self.requestDelay = requestDelay
        self.durationGrace = durationGrace
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    func follow(_ player: PlayerState) {
        trackSink = player.$track.sink { [weak self] track in
            self?.trackChanged(track)
        }
    }

    /// Returns the request started by the change, if any.
    @discardableResult
    func trackChanged(_ track: TrackInfo?) -> Task<Void, Never>? {
        if let track, let current = self.track, track.isSameTrack(as: current) {
            // A track can first be seen without its duration; nothing was asked for it then.
            guard current.duration <= 0, track.duration > 0 else { return nil }
        } else if track == nil, self.track == nil {
            return nil
        }
        self.track = track
        return load()
    }

    @discardableResult
    func setEnabled(_ enabled: Bool) -> Task<Void, Never>? {
        guard enabled != isEnabled else { return nil }
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.enabledKey)
        return load()
    }

    /// While suspended nothing is requested: there is no panel to show the lyrics in.
    @discardableResult
    func setSuspended(_ suspended: Bool) -> Task<Void, Never>? {
        guard suspended != isSuspended else { return nil }
        isSuspended = suspended
        return load()
    }

    // MARK: - Private

    private func load() -> Task<Void, Never>? {
        loading?.cancel()
        loading = nil
        lyrics = nil

        guard isEnabled, !isSuspended, let track else {
            showsLyrics = false
            return nil
        }
        guard track.duration > 0 else { return giveUpRoomSoon() }
        let key = Key(title: track.title, artist: track.artist, album: track.album)
        if let answer = known[key] {
            show(answer)
            return nil
        }

        let task = Task { [provider, requestDelay] in
            // Skipping through tracks should not send a request for each of them.
            try? await Task.sleep(for: requestDelay)
            guard !Task.isCancelled else { return }
            do {
                let found = try await provider.syncedLyrics(for: track)
                // Another track may have started, or the setting changed, while the service was answering.
                guard !Task.isCancelled else { return }
                if known.count >= Self.rememberedTracks { known.removeAll() }
                known.updateValue(found, forKey: key)
                log.info("lyrics: \(found?.lines.count ?? 0, privacy: .public) lines")
                show(found)
            } catch {
                guard !Task.isCancelled else { return }
                // Not remembered: the next time the track comes up the service is asked again.
                let failure = error as NSError
                log.error("lyrics request failed: \(failure.domain, privacy: .public) \(failure.code, privacy: .public)")
                show(nil)
            }
        }
        loading = task
        return task
    }

    /// A stream has no length to match timings against. An ordinary track can also be seen without its length for
    /// a moment, so the room is given up only after a pause.
    private func giveUpRoomSoon() -> Task<Void, Never>? {
        guard showsLyrics else { return nil }
        let task = Task { [durationGrace] in
            try? await Task.sleep(for: durationGrace)
            guard !Task.isCancelled else { return }
            showsLyrics = false
        }
        loading = task
        return task
    }

    private func show(_ found: SyncedLyrics?) {
        lyrics = found
        showsLyrics = found != nil
    }
}
