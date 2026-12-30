/// AppleScript sources for Spotify, under the two rules of `MusicScripts`: each starts with an `is running`
/// guard, so it can never launch Spotify, and each has a timeout.
enum SpotifyScripts {
    private static let marker = LiveReply.notRunningMarker

    /// The list `MusicScripts.live` returns, so `LiveReply` reads both. Spotify counts the duration in
    /// milliseconds and has no favorites to script, hence the empty last item.
    static let live = """
    if application "Spotify" is running then
        try
            with timeout of 5 seconds
                tell application "Spotify"
                    set s to player state as text
                    if s is "stopped" then return {s, "", "", "", 0, 0, ""}
                    set n to ""
                    set a to ""
                    set al to ""
                    set d to 0
                    set p to 0
                    try
                        set t to current track
                        set n to name of t
                        set a to artist of t
                        set al to album of t
                        set d to (duration of t) / 1000
                    on error number errNum
                        if errNum is -600 or errNum is -609 then error number errNum
                    end try
                    try
                        set p to player position
                    on error number errNum
                        if errNum is -600 or errNum is -609 then error number errNum
                    end try
                    if n is missing value then set n to ""
                    if a is missing value then set a to ""
                    if al is missing value then set al to ""
                    if p is missing value then set p to 0
                    return {s, n, a, al, d, p, ""}
                end tell
            end timeout
        on error number errNum
            if errNum is -600 or errNum is -609 then return {"\(marker)"}
            error number errNum
        end try
    else
        return {"\(marker)"}
    end if
    """

    /// {picture address, the track's own link}, "" for one Spotify does not have.
    static let addresses = """
    if application "Spotify" is running then
        try
            with timeout of 5 seconds
                tell application "Spotify"
                    set t to current track
                    set pictureAddress to ""
                    set trackAddress to ""
                    try
                        set pictureAddress to artwork url of t
                    on error number errNum
                        if errNum is -600 or errNum is -609 then error number errNum
                    end try
                    try
                        set trackAddress to spotify url of t
                    on error number errNum
                        if errNum is -600 or errNum is -609 then error number errNum
                    end try
                    if pictureAddress is missing value then set pictureAddress to ""
                    if trackAddress is missing value then set trackAddress to ""
                    return {pictureAddress, trackAddress}
                end tell
            end timeout
        end try
    end if
    return missing value
    """

    static func command(_ command: String) -> String {
        """
        if application "Spotify" is running then
            with timeout of 5 seconds
                tell application "Spotify" to \(command)
            end timeout
            return "ok"
        else
            return "\(marker)"
        end if
        """
    }
}
