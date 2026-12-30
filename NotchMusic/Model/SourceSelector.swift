/// Decides which player the panel shows: the one that is playing, or the one that played last. Pure: it is told
/// what happened and answers which player to ask next. A player takes the panel only after it has answered, and
/// one that never did (not in `known`) is left alone until it starts playing, so that macOS does not ask for the
/// permission to control a player its owner does not use.
struct SourceSelector: Equatable {
    typealias Running = (PlayerSource) -> Bool

    private(set) var active: PlayerSource
    private(set) var known: Set<PlayerSource>
    /// Players whose last reported status was "playing".
    private var playing: Set<PlayerSource> = []
    /// Players that answered "no access" and have not answered since. One of them holds the panel only as long
    /// as there is no other player to show.
    private var refused: Set<PlayerSource> = []

    init(active: PlayerSource = .music, known: Set<PlayerSource> = []) {
        self.active = active
        self.known = known
    }

    /// At launch, once the active player has been asked: the other one, if it may be playing unnoticed.
    func candidateAtLaunch(isRunning: Running) -> PlayerSource? {
        let other = active.other
        return isRunning(other) && known.contains(other) && !playing.contains(active) ? other : nil
    }

    /// A player reported its status. Returns the player to ask, if the panel may have to change hands.
    mutating func reported(_ status: PlaybackStatus, by source: PlayerSource, isRunning: Running) -> PlayerSource? {
        let wasPlaying = playing.contains(source)
        note(status, of: source)
        if source != active {
            // Only the start counts: a hidden player that goes on to its next track must not take the panel back.
            return status == .playing && !wasPlaying ? source : nil
        }
        let other = active.other
        return status != .playing && playing.contains(other) && isRunning(other) ? other : nil
    }

    func launched(_ source: PlayerSource, isRunning: Running) -> PlayerSource? {
        source != active && !holds(active, isRunning) && known.contains(source) ? source : nil
    }

    mutating func terminated(_ source: PlayerSource, isRunning: Running) -> PlayerSource? {
        playing.remove(source)
        refused.remove(source)
        guard source == active else { return nil }
        let other = active.other
        return isRunning(other) && (playing.contains(other) || known.contains(other)) ? other : nil
    }

    /// The asked player answered. True: it is the active one now.
    mutating func answered(_ source: PlayerSource, status: PlaybackStatus, isRunning: Running) -> Bool {
        known.insert(source)
        refused.remove(source)
        note(status, of: source)
        guard source != active, status == .playing || !holds(active, isRunning) else { return false }
        active = source
        return true
    }

    /// The asked player did not answer. True: it is the active one now, to be shown as refused.
    mutating func failed(_ source: PlayerSource, noAccess: Bool, isRunning: Running) -> Bool {
        // Forgotten, so that its next start asks again.
        playing.remove(source)
        if noAccess { refuse(source) }
        guard source != active, noAccess, !isRunning(active) else { return false }
        active = source
        return true
    }

    /// The active player refused to answer. Returns the player to ask instead, if there is one.
    mutating func denied(_ source: PlayerSource, isRunning: Running) -> PlayerSource? {
        playing.remove(source)
        refuse(source)
        let other = active.other
        return source == active && isRunning(other) && known.contains(other) ? other : nil
    }

    /// No longer known either: while it only sits open it is not asked again, and so macOS does not ask.
    private mutating func refuse(_ source: PlayerSource) {
        refused.insert(source)
        known.remove(source)
    }

    private func holds(_ source: PlayerSource, _ isRunning: Running) -> Bool {
        isRunning(source) && !refused.contains(source)
    }

    private mutating func note(_ status: PlaybackStatus, of source: PlayerSource) {
        if status == .playing {
            playing.insert(source)
        } else {
            playing.remove(source)
        }
    }
}
