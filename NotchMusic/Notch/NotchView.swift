import SwiftUI

struct NotchView: View {
    @ObservedObject var model: NotchViewModel
    @ObservedObject var player: PlayerState
    @ObservedObject var lyrics: LyricsStore
    @ObservedObject var announcer: TrackAnnouncer

    private var earsVisible: Bool { player.status.showsEars }
    private var announced: TrackInfo? { earsVisible ? announcer.track : nil }

    private var shapeSize: CGSize {
        if model.isExpanded { return model.expandedSize }
        let ears = earsVisible ? NotchGeometry.earWidth * 2 : 0
        let strip = announced == nil ? 0 : NotchGeometry.announcementHeight
        return CGSize(width: model.notchSize.width + ears, height: model.notchSize.height + strip)
    }

    var body: some View {
        let radius: CGFloat = model.isExpanded ? 22 : 10
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)

        ZStack(alignment: .top) {
            shape.fill(.black)
            if model.isExpanded {
                expandedContent.transition(.opacity)
            } else if earsVisible {
                collapsedContent.transition(.opacity)
            }
        }
        .frame(width: shapeSize.width, height: shapeSize.height)
        .clipShape(shape)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(NotchMotion.animation(growing: model.isExpanded), value: model.isExpanded)
        .animation(NotchMotion.animation(growing: earsVisible), value: earsVisible)
        .animation(NotchMotion.animation(growing: announced != nil), value: announced)
        .animation(NotchMotion.animation(growing: true), value: model.expandedSize)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    // MARK: - Collapsed

    private var collapsedContent: some View {
        VStack(spacing: 0) {
            HStack {
                ArtworkView(image: player.artwork, size: 22)
                    .frame(width: NotchGeometry.earWidth)
                Spacer()
                EqualizerBars(isAnimating: player.status == .playing, tint: player.tint, equalizer: model.equalizer)
                    .frame(width: NotchGeometry.earWidth)
            }
            .frame(height: model.notchSize.height)
            if let announced {
                announcement(announced).transition(.opacity)
            }
        }
    }

    // The notch hides everything at its own height, so the track is named in a strip below it.
    private func announcement(_ track: TrackInfo) -> some View {
        let title = Text(track.title.isEmpty ? "Untitled" : track.title).foregroundStyle(.white)
        let artist = Text(track.artist.isEmpty ? "" : " — \(track.artist)").foregroundStyle(.white.opacity(0.6))
        return (title + artist)
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 12)
            .padding(.bottom, 3)
            .frame(maxWidth: .infinity)
            .frame(height: NotchGeometry.announcementHeight)
    }

    // MARK: - Expanded

    // The artwork sits beside the notch and reaches below it; the two text lines start right under the notch.
    private static let padding: CGFloat = 14
    private static let topPadding: CGFloat = 8
    private var artworkSize: CGFloat { model.notchSize.height + 30 }

    private var expandedContent: some View {
        Group {
            switch player.status {
            case .notRunning:
                message(PanelText.notRunning(player.source), button: PanelText.open(player.source)) {
                    model.controller.openPlayer()
                }
            case .noAccess:
                message(PanelText.noAccess(player.source), button: "Open Settings") {
                    model.controller.openAutomationSettings()
                }
            case .stopped, .paused, .playing:
                if let track = player.track {
                    VStack(spacing: 8) {
                        trackRow(track)
                        progressRow
                        controls
                        if lyrics.showsLyrics {
                            LyricsLines(lyrics: lyrics.lyrics, clock: player.clock).transition(.opacity)
                        }
                    }
                    .padding(.top, Self.topPadding)
                } else {
                    VStack(spacing: 10) {
                        Text("Not Playing").font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                        controls
                    }
                    .frame(maxHeight: .infinity)
                    .padding(.top, model.notchSize.height)
                }
            }
        }
        .padding(.horizontal, Self.padding)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .topTrailing) { settingsButton }
    }

    private var settingsButton: some View {
        Button {
            model.showSettings()
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 30, height: model.notchSize.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, Self.padding - 6)
        .accessibilityLabel("Settings")
    }

    private func message(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 10) {
            Text(text).font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
            Button(button, action: action)
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Capsule().fill(.white.opacity(0.18)))
                .contentShape(Capsule())
        }
        .frame(maxHeight: .infinity)
        .padding(.top, model.notchSize.height)
    }

    private func trackRow(_ track: TrackInfo) -> some View {
        HStack(alignment: .bottom, spacing: 0) {
            Button {
                model.controller.openSong()
            } label: {
                HStack(alignment: .bottom, spacing: 12) {
                    ArtworkView(image: player.artwork, size: artworkSize)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title.isEmpty ? "Untitled" : track.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                        Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " — "))
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    .lineLimit(1)
                    .truncationMode(.tail)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(PanelText.showSong(player.source))
            Spacer(minLength: 0)
        }
        .frame(height: artworkSize)
    }

    private var progressRow: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let clock = player.clock
            let position = clock?.position(at: context.date) ?? 0
            let duration = clock?.duration ?? 0
            HStack(spacing: 8) {
                Text(TimeFormat.clock(position))
                ProgressBar(fraction: clock?.fraction(at: context.date) ?? 0) { fraction in
                    Task { await model.controller.seek(toFraction: fraction) }
                }
                Text(duration > 0 ? TimeFormat.remaining(position: position, duration: duration) : "--:--")
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.white.opacity(0.6))
        }
    }

    private var controls: some View {
        HStack(spacing: 28) {
            controlButton("backward.fill", size: 17, label: "Previous") { await model.controller.previous() }
            controlButton(player.status == .playing ? "pause.fill" : "play.fill", size: 24,
                          label: player.status == .playing ? "Pause" : "Play") {
                await model.controller.togglePlayPause()
            }
            controlButton("forward.fill", size: 17, label: "Next") { await model.controller.next() }
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .trailing) { favoriteButton }
    }

    // Sits under the gear; the playback buttons stay centred under the notch.
    @ViewBuilder private var favoriteButton: some View {
        if let isFavorite = player.isFavorite {
            Button {
                Task { await model.controller.toggleFavorite() }
            } label: {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(isFavorite ? 1 : 0.75))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, -6)
            .accessibilityLabel(isFavorite ? "Remove from Favorites" : "Add to Favorites")
        }
    }

    private func controlButton(_ symbol: String, size: CGFloat, label: String, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size))
                .foregroundStyle(.white)
                .frame(width: 40, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.white.opacity(0.14)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.45))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
    }
}

private struct EqualizerBars: NSViewRepresentable {
    let isAnimating: Bool
    let tint: NSColor?
    let equalizer: LiveEqualizer

    func makeNSView(context: Context) -> EqualizerBarsView {
        let view = EqualizerBarsView()
        // Straight to the layers: the heights change too often to go through SwiftUI.
        equalizer.sink = { [weak view] in view?.levels = $0 }
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: EqualizerBarsView, context: Context) {
        nsView.isAnimating = isAnimating
        nsView.tint = tint ?? .white
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: EqualizerBarsView, context: Context) -> CGSize? {
        EqualizerBarsView.size
    }
}

/// The previous, current and next line; they slide up as the song moves on.
private struct LyricsLines: View {
    let lyrics: SyncedLyrics?
    let clock: PlaybackClock?

    private static let spacing: CGFloat = 1
    private static let rowHeight = (NotchGeometry.lyricsHeight - 8 - spacing * 2) / 3

    private struct Row: Identifiable {
        let id: Int
        let text: String
        let isCurrent: Bool
    }

    private static func rows(_ window: LyricsWindow?) -> [Row] {
        guard let window else { return [] }
        let index = window.index ?? -1
        let current = window.current.flatMap { $0.isEmpty ? nil : $0 } ?? "♪"
        return [
            Row(id: index - 1, text: window.previous ?? "", isCurrent: false),
            Row(id: index, text: current, isCurrent: true),
            Row(id: index + 1, text: window.next ?? "", isCurrent: false),
        ]
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: clock?.isPlaying == true ? 0.1 : 1)) { context in
            let window = lyrics?.window(at: clock?.position(at: context.date) ?? 0)
            VStack(spacing: Self.spacing) {
                ForEach(Self.rows(window)) { row in
                    Text(row.text)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(row.isCurrent ? 1 : 0.4))
                        .scaleEffect(row.isCurrent ? 1 : 0.92)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        // A long line being sung shrinks before it is cut; its neighbours are only context.
                        .minimumScaleFactor(row.isCurrent ? 0.8 : 1)
                        .frame(maxWidth: .infinity)
                        .frame(height: Self.rowHeight)
                        .transition(.asymmetric(
                            insertion: .move(edge: .bottom).combined(with: .opacity),
                            removal: .move(edge: .top).combined(with: .opacity)
                        ))
                }
            }
            .animation(.easeInOut(duration: 0.3), value: window?.index)
        }
        .frame(height: NotchGeometry.lyricsHeight - 8)
        .clipped()
    }
}

private struct ProgressBar: View {
    let fraction: Double
    let onSeek: (Double) -> Void
    @State private var dragFraction: Double?

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(.white)
                    .frame(width: geometry.size.width * (dragFraction ?? fraction))
            }
            .frame(height: 4)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { dragFraction = Self.fraction($0.location.x, in: geometry.size.width) }
                    .onEnded { value in
                        onSeek(Self.fraction(value.location.x, in: geometry.size.width))
                        dragFraction = nil
                    }
            )
        }
        .frame(height: 14)
    }

    private static func fraction(_ x: CGFloat, in width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return min(max(Double(x / width), 0), 1)
    }
}
