import Foundation

/// 多段音频拼接：段间插入静音，每段首尾淡入淡出，避免爆音
nonisolated enum AudioConcat {
    struct Piece: Sendable {
        var url: URL?
        var silenceAfter: Double   // 秒
    }

    static func concat(_ pieces: [Piece], to dst: URL, rate: Double = 22050) throws -> Double {
        var out: [Float] = []
        for p in pieces {
            if let u = p.url {
                var (s, _) = try AudioTrimmer.readMono(u, targetRate: rate)
                AudioTrimmer.fade(&s, rate: rate, ms: 8)
                out.append(contentsOf: s)
            }
            if p.silenceAfter > 0 { out.append(contentsOf: [Float](repeating: 0, count: Int(p.silenceAfter * rate))) }
        }
        // 限幅，防止叠加后超过 0 dBFS
        let peak = out.map(abs).max() ?? 0
        if peak > 0.99 { let g = 0.98 / peak; for i in out.indices { out[i] *= g } }
        try AudioTrimmer.writeWav(out, rate: rate, to: dst)
        return Double(out.count) / rate
    }
}
