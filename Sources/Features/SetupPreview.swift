import AVFoundation
import SwiftUI

// Two 4.8-second chapters per app. All example windows, filenames and clips
// are baked into the silent local assets. No live desktop or clipboard access.
struct SetupArtwork {
    var resources: URL

    static let bundled = SetupArtwork(resources: Bundle.main.resourceURL ?? Bundle.main.bundleURL)

    func asset(_ file: String) -> URL {
        resources.appendingPathComponent("Onboarding").appendingPathComponent(file)
    }

    func icon(_ app: SetupApp) -> Image {
        let file = resources.appendingPathComponent(app.rawValue + ".png")
        let icon = NSImage(contentsOf: file) ?? NSImage(contentsOf:
            resources.appendingPathComponent("Utilities").appendingPathComponent(app.rawValue + ".png"))
        return icon.map(Image.init(nsImage:)) ?? Image(systemName: "app")
    }

    var mascot: Image {
        NSImage(contentsOf: asset("Zen.webp")).map(Image.init(nsImage:)) ?? Image(systemName: "sparkles")
    }
}

private struct MovieLayer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.layer = AVPlayerLayer(player: player)
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        (view.layer as? AVPlayerLayer)?.player = player
    }
}

@MainActor
struct SetupPreview: View {
    let app: SetupApp
    let artwork: SetupArtwork
    var still: NSImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var player: AVPlayer?
    @State private var position = 0.0
    @State private var playing = false
    private let chapter = 4.8
    private var index: Int { position < chapter ? 0 : 1 }

    private func seek(_ part: Int) {
        player?.pause()
        position = Double(part) * chapter + (reduceMotion ? 3.8 : 0)
        player?.seek(to: CMTime(seconds: position, preferredTimescale: 600),
                     toleranceBefore: .zero, toleranceAfter: .zero)
        playing = !reduceMotion
        if playing { player?.play() }
    }

    private func togglePlayback() {
        if playing {
            player?.pause()
            playing = false
        } else if position >= 2 * chapter - 0.05 {
            seek(0)
        } else {
            player?.play()
            playing = true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.secondary.opacity(0.1)
                if let still {
                    Image(nsImage: still).resizable()
                } else if let player {
                    MovieLayer(player: player)
                    if !reduceMotion {
                        Button(action: togglePlayback) {
                            Color.clear.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(playing ? "Pause preview" : "Play preview")
                    }
                }
            }
            .frame(width: 532, height: 240)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            HStack(spacing: 5) {
                ForEach(0..<2, id: \.self) { part in
                    Button { seek(part) } label: {
                        Capsule().fill(.secondary.opacity(0.2))
                            .frame(width: 43, height: 3)
                            .overlay(alignment: .leading) {
                                let progress = min(1, max(0, position / chapter - Double(part)))
                                Capsule().fill(Color.accentColor.opacity(part < index ? 0.4 : 1))
                                    .frame(width: 43 * (reduceMotion && index == part ? 1 : progress))
                            }
                            .frame(height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(app.captions[part])
                    .accessibilityAddTraits(part == index ? .isSelected : [])
                }
            }
            Text(app.captions[index]).font(.system(size: 15)).foregroundStyle(.secondary)
        }
        .onAppear {
            guard still == nil else { return }
            let movie = AVPlayer(url: artwork.asset(app.rawValue + ".mp4"))
            movie.isMuted = true
            movie.actionAtItemEnd = .pause
            player = movie
            seek(0)
        }
        .onChange(of: reduceMotion) { _, _ in seek(index) }
        .task(id: playing) {
            while playing, !Task.isCancelled, let player {
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
                let seconds = player.currentTime().seconds
                if seconds.isFinite { position = seconds }
                if player.status == .failed || (player.rate == 0 && seconds >= 2 * chapter - 0.05) {
                    playing = false
                }
            }
        }
        .onDisappear { player?.pause(); playing = false; player = nil }
    }
}
