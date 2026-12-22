import SwiftUI
import AVFoundation
import UIKit

/// Draws one card. `revealed` shows the answer side under the question.
struct CardFaceView: View {
    @EnvironmentObject var store: Store
    let card: Card
    let revealed: Bool
    @State private var zoomImage: String? = nil
    @State private var showMore = false

    var body: some View {
        VStack(alignment: .center, spacing: 14) {
            deckLabel
            question
            if revealed {
                Divider().padding(.vertical, 4)
                answer
            }
        }
        .frame(maxWidth: .infinity)
        .sheet(item: Binding(get: { zoomImage.map { ZoomTarget(name: $0) } },
                             set: { zoomImage = $0?.name })) { target in
            DiagramZoomView(name: target.name)
        }
    }

    // MARK: Question side

    private var deckLabel: some View {
        let d = store.deck(card.deck)
        return Text("\(d?.emoji ?? "") \(d?.name ?? "")")
            .font(.caption)
            .foregroundColor(.secondary)
            .lineLimit(1)
    }

    @ViewBuilder
    private var question: some View {
        switch card.kind {
        case "lesson":
            VStack(spacing: 10) {
                Text(L("📘 Mini-leçon : lis-la, pas besoin de tout mémoriser", "📘 Mini-lesson: read it, no need to memorise it all"))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Theme.purple)
                    .multilineTextAlignment(.center)
                if !card.emoji.isEmpty { Text(card.emoji).font(.system(size: 48)) }
                rich(card.front)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
            }
        case "rev":
            VStack(spacing: 10) {
                if !card.emoji.isEmpty { Text(card.emoji).font(.system(size: 54)) }
                rich(card.back)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text(verbatim: card.hint)
                    .font(.system(.title3, design: .monospaced))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                Text(L("🗣️ Dis-le en français", "🗣️ Say it in French"))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        case "prod":
            VStack(spacing: 10) {
                if !card.emoji.isEmpty { Text(card.emoji).font(.system(size: 54)) }
                Text(verbatim: card.front)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text(L("🗣️ Dis-le à voix haute en français, puis vérifie", "🗣️ Say it out loud in French, then check"))
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
        default:
            VStack(spacing: 10) {
                if let img = card.frontImage, DiagramImage.load(img) != nil {
                    DiagramImage(name: img).frame(maxHeight: 220).onTapGesture { zoomImage = img }
                }
                rich(card.front)
                    .font(.system(size: card.front.count > 60 ? 24 : 32, weight: .bold))
                    .multilineTextAlignment(.center)
                if let clips = card.frontAudio, !clips.isEmpty {
                    AudioButton(files: clips)
                } else if card.speakFront {
                    SpeakButton(text: card.spokenFront)
                }
            }
        }
    }

    // MARK: Answer side

    @ViewBuilder
    private var answer: some View {
        switch card.kind {
        case "lesson":
            VStack(spacing: 10) {
                rich(card.back)
                    .font(.title3.weight(.semibold))
                    .foregroundColor(Theme.blue)
                    .multilineTextAlignment(.center)
                if !card.image.isEmpty {
                    DiagramImage(name: card.image)
                        .onTapGesture { zoomImage = card.image }
                }
                details
            }
        case "rev":
            VStack(spacing: 10) {
                rich(card.front)
                    .font(.system(size: 30, weight: .bold))
                    .multilineTextAlignment(.center)
                SpeakButton(text: card.front)
                GenderBadge(gender: card.gender)
                details
            }
        case "prod":
            VStack(spacing: 10) {
                rich(card.back)
                    .font(.title2.weight(.bold))
                    .foregroundColor(Theme.blue)
                    .multilineTextAlignment(.center)
                SpeakButton(text: card.back)
                details
            }
        default:
            VStack(spacing: 10) {
                if !card.emoji.isEmpty { Text(card.emoji).font(.system(size: 48)) }
                rich(card.back)
                    .font(.title3.weight(.bold))
                    .foregroundColor(Theme.blue)
                    .multilineTextAlignment(.center)
                GenderBadge(gender: card.gender)
                if let clips = card.backAudio, !clips.isEmpty {
                    AudioButton(files: clips)
                }
                if !card.image.isEmpty {
                    DiagramImage(name: card.image)
                        .onTapGesture { zoomImage = card.image }
                }
                details
            }
        }
    }

    @ViewBuilder
    private var details: some View {
        if !card.exFR.isEmpty {
            ExampleBox(fr: card.exFR, en: card.exEN)
        }
        if !card.notes.isEmpty && !(showMore || store.settings.expandDetails || card.isLesson) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { showMore = true }
            } label: {
                Label(L("Astuce, piège & détails", "Tip, trap & details"), systemImage: "chevron.down.circle")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(Theme.purple)
        }
        if !card.notes.isEmpty && (showMore || store.settings.expandDetails || card.isLesson) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(card.notes.enumerated()), id: \.offset) { _, n in
                    rich(n)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(12)
            .background(Color(uiColor: .tertiarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

struct ZoomTarget: Identifiable {
    let name: String
    var id: String { name }
}

struct ExampleBox: View {
    @EnvironmentObject var store: Store
    let fr: String
    let en: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Theme.red)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 6) {
                rich(fr, boldColor: Theme.blue)
                    .italic()
                    .font(.body)
                if !en.isEmpty {
                    Text(verbatim: plain(en))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            }
            Spacer(minLength: 0)
            SpeakButton(text: fr, small: true)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .background(Theme.red.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct SpeakButton: View {
    @EnvironmentObject var store: Store
    let text: String
    var small: Bool = false

    var body: some View {
        Button {
            Speaker.shared.speak(text, language: store.settings.voiceLanguage, rate: store.settings.speechRate)
        } label: {
            Image(systemName: "speaker.wave.2.fill")
                .font(small ? .body : .title3)
                .padding(small ? 6 : 10)
                .background(Theme.blue.opacity(0.12))
                .foregroundColor(Theme.blue)
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Écouter", "Listen"))
    }
}

struct DiagramImage: View {
    let name: String
    var body: some View {
        if let img = DiagramImage.load(name) {
            Image(uiImage: img)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption)
                        .padding(6)
                        .background(.ultraThinMaterial)
                        .clipShape(Circle())
                        .padding(6)
                }
        }
    }

    static func load(_ name: String) -> UIImage? {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        if let url = Bundle.main.url(forResource: base, withExtension: ext.isEmpty ? "png" : ext) {
            return UIImage(contentsOfFile: url.path)
        }
        if MediaStore.exists(name) { return UIImage(contentsOfFile: MediaStore.url(name).path) }
        return UIImage(named: name)
    }
}

struct DiagramZoomView: View {
    let name: String
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1

    var body: some View {
        NavigationView {
            ScrollView([.horizontal, .vertical]) {
                if let img = DiagramImage.load(name) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(width: UIScreen.main.bounds.width * scale)
                        .gesture(MagnificationGesture().onChanged { v in scale = min(max(v, 1), 4) })
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
    }
}

/// Plays the deck's own recordings (imported Anki audio), one after another.
final class ClipPlayer: NSObject, AVAudioPlayerDelegate {
    static let shared = ClipPlayer()
    private var player: AVAudioPlayer?
    private var queue: [URL] = []

    func play(_ files: [String]) {
        Speaker.shared.stop()
        queue = files.map { MediaStore.url($0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        next()
    }

    func stop() {
        queue.removeAll()
        player?.stop()
        player = nil
    }

    private func next() {
        guard !queue.isEmpty else {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            return
        }
        let url = queue.removeFirst()
        player = try? AVAudioPlayer(contentsOf: url)
        player?.delegate = self
        if player?.play() != true { next() }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) { next() }
}

struct AudioButton: View {
    let files: [String]
    var body: some View {
        Button { ClipPlayer.shared.play(files) } label: {
            Image(systemName: "speaker.wave.2.fill")
                .font(.title2)
                .padding(14)
                .background(Circle().fill(Theme.blue.opacity(0.15)))
        }
        .buttonStyle(.plain)
        .foregroundColor(Theme.blue)
        .accessibilityLabel("Play audio")
    }
}
