// 会议录音的播放条。左声道是麦克风，右声道是电脑里的声音，时间轴和全文一致。

import AVFoundation
import Observation
import SwiftUI

@MainActor @Observable
final class Player {
    private(set) var playing = false
    private(set) var time = 0.0
    private(set) var duration = 0.0
    private(set) var failed = false
    var rate: Float = 1 { didSet { if playing { audio?.rate = rate } } }
    private var audio: AVAudioPlayer?
    private var timer: Timer?

    func open(_ path: String) {
        guard audio == nil else { return }
        audio = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: path))
        audio?.enableRate = true
        audio?.prepareToPlay()
        duration = audio?.duration ?? 0
        failed = audio == nil
    }

    func toggle() { playing ? pause() : play() }

    func play() {
        guard let audio else { return }
        if time >= duration - 0.2 { audio.currentTime = 0 }
        audio.rate = rate
        audio.play()
        playing = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func pause() {
        audio?.pause()
        stopClock()
    }

    func stop() {
        audio?.stop()
        audio = nil
        stopClock()
    }

    func seek(_ seconds: Double) {
        let t = min(max(0, seconds), max(0, duration - 0.05))
        audio?.currentTime = t
        time = t
    }

    func jump(_ seconds: Double) { seek(seconds); play() }

    private func tick() {
        guard let audio else { return }
        if audio.isPlaying { time = audio.currentTime } else { time = duration; stopClock() }
    }

    private func stopClock() {
        playing = false
        timer?.invalidate()
        timer = nil
    }
}

struct PlayerBar: View {
    @Bindable var player: Player
    var chapters: [Chapter] = []
    var busy = false
    var split: () -> Void = {}
    static let rates: [Float] = [0.75, 1, 1.25, 1.5, 2]

    var body: some View {
        HStack(spacing: 14) {
            Button { player.seek(player.time - 10) } label: { Image(systemName: "gobackward.10") }
                .help(L("退 10 秒")).accessibilityLabel(L("退 10 秒"))
            Button(action: player.toggle) {
                Image(systemName: player.playing ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 30)).foregroundStyle(Theme.accent)
            }
            .keyboardShortcut("p", modifiers: .command)
            .help(player.playing ? L("暂停（⌘P）") : L("播放（⌘P）")).accessibilityLabel(player.playing ? L("暂停") : L("播放"))
            Button { player.seek(player.time + 10) } label: { Image(systemName: "goforward.10") }
                .help(L("进 10 秒")).accessibilityLabel(L("进 10 秒"))
            Text(clock(Int(player.time))).monospacedDigit().foregroundStyle(.secondary)
            Slider(value: Binding(get: { player.time }, set: { player.seek($0) }), in: 0...max(1, player.duration))
                .controlSize(.small).accessibilityLabel(L("播放位置")).accessibilityValue(clock(Int(player.time)))
            Text(clock(Int(player.duration))).monospacedDigit().foregroundStyle(.secondary)
            if chapters.isEmpty {
                Button(L("分话题"), action: split).foregroundStyle(busy ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Theme.accent)).disabled(busy)
                    .help(L("按话题分段，点了就跳过去。会把全文发给翻译服务，用一次模型"))
            } else {
                Menu(chapters.last { $0.start <= player.time + 0.05 }?.title ?? L("话题")) {
                    ForEach(chapters) { chapter in Button("\(clock(Int(chapter.start)))  \(chapter.title)") { player.jump(chapter.start) } }
                    Divider()
                    Button(L("重新分话题"), action: split).disabled(busy)
                }
                .menuStyle(.borderlessButton).frame(maxWidth: 150).help(L("跳到某个话题")).accessibilityLabel(L("话题"))
            }
            Picker(L("速度"), selection: $player.rate) {
                ForEach(Self.rates, id: \.self) { Text("\($0.formatted())×").tag($0) }
            }
            .labelsHidden().fixedSize().help(L("播放速度"))
        }
        .buttonStyle(.plain).font(.body)
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(.bar)
    }
}
