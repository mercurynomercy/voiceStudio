@preconcurrency import AVFoundation
import Foundation
import Observation

/// 全局唯一播放器：同一时间只播放一个文件（参考音频 / 情绪样本 / 结果 / 作品）
@Observable
final class AudioPlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var currentURL: URL?
    private(set) var isPlaying = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var timer: Timer?

    var progress: Double { duration > 0 ? currentTime / duration : 0 }

    func isPlaying(_ url: URL?) -> Bool { isPlaying && url != nil && currentURL == url }

    func toggle(_ url: URL) {
        if currentURL == url, let p = player {
            if p.isPlaying { pause() } else { resume() }
        } else {
            play(url)
        }
    }

    func play(_ url: URL, from time: Double = 0) {
        stop()
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.delegate = self
        p.currentTime = time
        p.play()
        player = p
        currentURL = url
        duration = p.duration
        isPlaying = true
        startTimer()
    }

    func pause() { player?.pause(); isPlaying = false }
    func resume() { player?.play(); isPlaying = true; startTimer() }

    func stop() {
        player?.stop(); player = nil
        timer?.invalidate(); timer = nil
        isPlaying = false; currentTime = 0
    }

    /// 点击波形跳转（fraction 0…1）
    func seek(_ url: URL, fraction: Double) {
        if currentURL != url || player == nil {
            play(url)
        }
        guard let p = player else { return }
        p.currentTime = max(0, min(p.duration, fraction * p.duration))
        currentTime = p.currentTime
        if !p.isPlaying { p.play(); isPlaying = true; startTimer() }
    }

    func time(for url: URL?) -> Double { url == currentURL ? currentTime : 0 }
    func fraction(for url: URL?) -> Double { url == currentURL ? progress : 0 }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let p = self.player else { return }
                self.currentTime = p.currentTime
            }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.isPlaying = false
            self.currentTime = self.duration
            self.timer?.invalidate()
        }
    }

    static func formatTime(_ t: Double) -> String {
        let s = max(0, Int(t.rounded(.down)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
