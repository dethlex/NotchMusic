import CoreGraphics

struct ScreenMetrics: Equatable {
    /// Global AppKit coordinates, origin at bottom-left.
    var frame: CGRect
    var safeAreaTop: CGFloat
    var auxLeftWidth: CGFloat
    var auxRightWidth: CGFloat
}

struct NotchGeometry: Equatable {
    static let earWidth: CGFloat = 36
    static let expandedWidth: CGFloat = 380
    /// Height of the expanded panel below the notch; the area beside the notch holds the artwork and the gear.
    static let expandedContentHeight: CGFloat = 110
    /// Extra height for the three lyric lines under the controls.
    static let lyricsHeight: CGFloat = 58
    /// Height of the strip under the notch that names a track when it starts.
    static let announcementHeight: CGFloat = 22

    let notchRect: CGRect
    var showsLyrics = false

    init?(metrics: ScreenMetrics) {
        let width = metrics.frame.width - metrics.auxLeftWidth - metrics.auxRightWidth
        guard metrics.safeAreaTop > 0, width > 0 else { return nil }
        notchRect = CGRect(
            x: metrics.frame.minX + metrics.auxLeftWidth,
            y: metrics.frame.maxY - metrics.safeAreaTop,
            width: width,
            height: metrics.safeAreaTop
        )
    }

    var collapsedRect: CGRect {
        notchRect.insetBy(dx: -Self.earWidth, dy: 0)
    }

    var expandedRect: CGRect {
        let width = max(Self.expandedWidth, collapsedRect.width)
        let height = notchRect.height + Self.expandedContentHeight + (showsLyrics ? Self.lyricsHeight : 0)
        return CGRect(x: notchRect.midX - width / 2, y: notchRect.maxY - height, width: width, height: height)
    }

    var announcementRect: CGRect {
        var rect = collapsedRect
        rect.origin.y -= Self.announcementHeight
        rect.size.height += Self.announcementHeight
        return rect
    }

    func activationRect(earsVisible: Bool, isAnnouncing: Bool = false) -> CGRect {
        guard earsVisible else { return notchRect }
        return isAnnouncing ? announcementRect : collapsedRect
    }

    func shouldExpand(cursor: CGPoint, earsVisible: Bool, isAnnouncing: Bool = false) -> Bool {
        Self.contains(activationRect(earsVisible: earsVisible, isAnnouncing: isAnnouncing), cursor)
    }

    func shouldStayExpanded(cursor: CGPoint) -> Bool {
        Self.contains(expandedRect, cursor)
    }

    // CGRect.contains excludes maxY, but the cursor pinned to the top screen edge reports exactly maxY.
    private static func contains(_ rect: CGRect, _ point: CGPoint) -> Bool {
        point.x >= rect.minX && point.x <= rect.maxX && point.y >= rect.minY && point.y <= rect.maxY
    }
}
