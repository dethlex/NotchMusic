import Foundation

/// Names are spelled differently across catalogues ("Song (Remastered)", "Artist & Friends"), so one name only
/// has to contain the other.
enum LooseName {
    static func matches(_ found: String, _ wanted: String) -> Bool {
        let (theirs, ours) = (letters(found), letters(wanted))
        guard !theirs.isEmpty, !ours.isEmpty else { return true }
        return theirs.contains(ours) || ours.contains(theirs)
    }

    static func letters(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return String(folded.unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }
}
