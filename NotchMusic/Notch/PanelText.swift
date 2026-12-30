/// What the panel says about the player it shows.
enum PanelText {
    static func notRunning(_ source: PlayerSource) -> String { "\(source.name) is not running" }
    static func open(_ source: PlayerSource) -> String { "Open \(source.name)" }
    static func noAccess(_ source: PlayerSource) -> String { "No access to \(source.name)" }
    static func showSong(_ source: PlayerSource) -> String { "Show Song in \(source.name)" }
}
