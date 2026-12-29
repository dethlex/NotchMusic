/// AppleScript sources. Two rules hold for every one of them: it starts with an `is running` guard, so it can
/// never launch Music, and it has a timeout, so a hung Music cannot stall the script thread for minutes.
enum MusicScripts {
    private static let marker = LiveReply.notRunningMarker

    // Once Music stops answering (-600/-609: it is quitting) nothing else may be sent to it:
    // a further event could launch it again.
    static let live = """
    if application "Music" is running then
        try
            with timeout of 5 seconds
                tell application "Music"
                    set s to player state as text
                    if s is "stopped" then return {s, "", "", "", 0, 0, ""}
                    set n to ""
                    set a to ""
                    set al to ""
                    set d to 0
                    set p to 0
                    set f to ""
                    try
                        set t to current track
                        set n to name of t
                        set a to artist of t
                        set al to album of t
                        set d to duration of t
                    on error number errNum
                        if errNum is -600 or errNum is -609 then error number errNum
                    end try
                    try
                        set p to player position
                    on error number errNum
                        if errNum is -600 or errNum is -609 then error number errNum
                    end try
                    try
                        set f to (favorited of current track) as text
                    on error number errNum
                        if errNum is -600 or errNum is -609 then error number errNum
                    end try
                    if d is missing value then set d to 0
                    if p is missing value then set p to 0
                    return {s, n, a, al, d, p, f}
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

    static let artwork = """
    if application "Music" is running then
        try
            with timeout of 5 seconds
                tell application "Music"
                    set streamed to ((class of current track is URL track) as text)
                    if (count of artworks of current track) > 0 then return {streamed, raw data of artwork 1 of current track}
                    return {streamed}
                end tell
            end timeout
        end try
    end if
    return missing value
    """

    static func setFavorite(_ favorite: Bool) -> String {
        "set favorited of current track to \(favorite)"
    }

    static func command(_ command: String) -> String {
        """
        if application "Music" is running then
            with timeout of 5 seconds
                tell application "Music" to \(command)
            end timeout
            return "ok"
        else
            return "\(marker)"
        end if
        """
    }
}
