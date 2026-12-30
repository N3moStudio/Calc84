#if os(iOS)
import SwiftUI
import AVFoundation
import AVKit
import Combine

/// AVKit draws the current preview, including any embedded subtitles. Only
/// MediaPreviewAsset owns playback, cleanup and the lifetime of its local URL.
struct MediaVideoSurface: View {
    let player: AVPlayer
    let item: AVPlayerItem
    let poster: UIImage?
    @State private var atPoster = true
    @State private var failed = false

    var body: some View {
        ZStack {
            MediaAVController(player: player)
            // AVKit initially has no drawable frame. Retain the existing
            // preview until real playback or a seek, including on slow opens.
            if atPoster, let poster {
                Image(uiImage: poster).resizable().scaledToFit().allowsHitTesting(false)
            }
            if failed {
                Label("Video can’t play", systemImage: "exclamationmark.triangle")
                    .padding().background(.black.opacity(0.8), in: Capsule())
            }
        }
        .onReceive(player.publisher(for: \.timeControlStatus).receive(on: RunLoop.main)) { status in
            if status == .playing { atPoster = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.timeJumpedNotification,
                                                      object: item).receive(on: RunLoop.main)) { _ in
            if player.currentTime().seconds > 0 { atPoster = false }
        }
        .onReceive(item.publisher(for: \.status).receive(on: RunLoop.main)) { state in
            failed = state == .failed
        }
    }
}

private struct MediaAVController: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.showsPlaybackControls = false
        controller.allowsPictureInPicturePlayback = false
        controller.updatesNowPlayingInfoCenter = false
        controller.videoGravity = .resizeAspect
        controller.view.backgroundColor = .black
        controller.view.isUserInteractionEnabled = false
        controller.player = player
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: ()) {
        controller.player = nil
    }
}

struct MediaPlaybackControls: View {
    @ObservedObject var asset: MediaPreviewAsset

    var body: some View {
        if let player = asset.player, let item = player.currentItem,
           !asset.item.isPreviewHidden || asset.revealed {
            MediaPlaybackBar(player: player, item: item)
                .id(ObjectIdentifier(player))
        }
    }
}

/// A local movie may report an indefinite duration during preparation. Avoid
/// invalid slider ranges and never manufacture progress from catalog metadata.
struct MediaPlaybackPosition {
    let seconds: Double
    let duration: Double

    init(seconds: Double, duration: Double) {
        self.duration = duration > 0 && duration < Double(Int64.max) / 600 ? duration : 0
        self.seconds = seconds.isFinite ? min(max(0, seconds), self.duration) : 0
    }

    var fraction: Double { duration > 0 ? seconds / duration : 0 }
    var atEnd: Bool { duration > 0 && seconds >= duration }

    func seekTime(for fraction: Double) -> Double? {
        guard duration > 0, fraction.isFinite else { return nil }
        return min(1, max(0, fraction)) * duration
    }
}

private struct MediaPlaybackBar: View {
    let player: AVPlayer
    let item: AVPlayerItem
    @State private var playing = false
    @State private var muted = false
    @State private var duration = 0.0
    @State private var elapsed = 0.0
    @State private var scrubbing = false
    @State private var observer: Any?
    @State private var captions: AVMediaSelectionGroup?
    @State private var selectedCaption: AVMediaSelectionOption?
    @State private var ended = false

    private var position: MediaPlaybackPosition {
        MediaPlaybackPosition(seconds: elapsed, duration: duration)
    }
    private var active: Bool {
        player.currentItem === item && UIApplication.shared.applicationState == .active
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: togglePlayback) {
                icon(playing ? "pause.fill" : "play.fill")
            }
            .accessibilityLabel(playing ? "Pause" : "Play")
            .accessibilityIdentifier("media.viewer.playPause")
            Slider(value: Binding(get: { position.fraction }, set: seek), in: 0...1,
                   onEditingChanged: { editing in
                       scrubbing = editing
                       if !editing { seek(position.fraction) }
                   })
            .frame(minHeight: 44)
            .disabled(position.duration == 0)
            .accessibilityLabel("Video position")
            .accessibilityValue("\(clock(position.seconds)) of \(clock(position.duration))")
            .accessibilityIdentifier("media.viewer.seek")
            .overlay(alignment: .top) {
                if scrubbing {
                    Text(clock(position.seconds)).font(.caption.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.85), in: Capsule())
                        .offset(y: -36).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            if let captions { captionMenu(captions) }
            Button { if active { player.isMuted.toggle() } } label: {
                icon(muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
            .accessibilityLabel(muted ? "Unmute" : "Mute")
            .accessibilityIdentifier("media.viewer.mute")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .modifier(MediaControlGlass(shape: Capsule(), interactive: false))
        .onAppear { observeTime() }
        .onDisappear {
            if let observer { player.removeTimeObserver(observer); self.observer = nil }
        }
        .onReceive(item.publisher(for: \.duration).receive(on: RunLoop.main)) { value in
            let seconds = MediaPlaybackPosition(seconds: 0, duration: value.seconds).duration
            if duration != seconds { duration = seconds }
        }
        .onReceive(player.publisher(for: \.timeControlStatus).receive(on: RunLoop.main)) { status in
            playing = status != .paused
        }
        .onReceive(player.publisher(for: \.isMuted).receive(on: RunLoop.main)) { muted = $0 }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .receive(on: RunLoop.main)) { _ in
            ended = true
            elapsed = position.duration
        }
        .task {
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: .legible),
                  !group.options.isEmpty, !Task.isCancelled, active else { return }
            captions = group
            selectedCaption = item.currentMediaSelection.selectedMediaOption(in: group)
        }
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 18, weight: .medium))
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private func captionMenu(_ group: AVMediaSelectionGroup) -> some View {
        Menu {
            if group.allowsEmptySelection {
                Button("Off", systemImage: selectedCaption == nil ? "checkmark" : "captions.bubble") {
                    choose(nil, in: group)
                }
            }
            ForEach(group.options.indices, id: \.self) { index in
                let option = group.options[index]
                Button(option.displayName, systemImage: selectedCaption == option ? "checkmark" : "captions.bubble") {
                    choose(option, in: group)
                }
            }
        } label: {
            icon(selectedCaption == nil ? "captions.bubble" : "captions.bubble.fill")
        }
        .accessibilityLabel("Captions")
        .accessibilityValue(selectedCaption?.displayName ?? "Off")
        .accessibilityIdentifier("media.viewer.captions")
    }

    private func choose(_ option: AVMediaSelectionOption?, in group: AVMediaSelectionGroup) {
        guard active else { return }
        item.select(option, in: group)
        selectedCaption = item.currentMediaSelection.selectedMediaOption(in: group)
    }

    private func observeTime() {
        guard observer == nil else { return }
        elapsed = player.currentTime().seconds
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 5), queue: .main) { value in
            MainActor.assumeIsolated {
                guard !scrubbing, !ended, active else { return }
                elapsed = value.seconds
            }
        }
    }

    private func seek(_ fraction: Double) {
        guard active, let target = position.seekTime(for: fraction) else { return }
        ended = false
        elapsed = target
        let time = CMTime(seconds: target, preferredTimescale: 600)
        // Fast keyframe seeks while dragging, then honor the exact release
        // point. VoiceOver adjustments also take the precise path.
        if scrubbing { player.seek(to: time) }
        else { player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) }
    }

    private func togglePlayback() {
        guard active else { return }
        if player.timeControlStatus != .paused { player.pause(); return }
        if ended || position.atEnd {
            ended = false
            elapsed = 0
            player.seek(to: .zero)
        }
        player.play()
    }

    private func clock(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}
#endif
