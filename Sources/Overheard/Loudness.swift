import Accelerate
import AVFoundation

/// Profilo del volume di una registrazione (dBFS per tratto) per disegnare la forma d'onda sulla barra del player.
enum Loudness {
    static let floorDB: Float = -80

    static func db(meanSquare: Double) -> Float {
        meanSquare <= 1e-8 ? floorDB : max(floorDB, Float(10 * log10(meanSquare)))
    }

    /// Somma i quadrati dei campioni in `buckets` tratti uguali di `totalFrames` frame, a pezzi.
    struct Accumulator {
        private(set) var sums: [Double]
        private(set) var counts: [Int]
        let totalFrames: Int

        init(buckets: Int, totalFrames: Int) {
            sums = [Double](repeating: 0, count: buckets)
            counts = [Int](repeating: 0, count: buckets)
            self.totalFrames = max(totalFrames, 1)
        }

        mutating func add(_ p: UnsafePointer<Float>, count: Int, startFrame: Int) {
            let n = sums.count
            var i = 0
            while i < count {
                let frame = startFrame + i
                let b = min(n - 1, frame * n / totalFrames)
                let nextStart = b == n - 1 ? Int.max : ((b + 1) * totalFrames + n - 1) / n
                let len = max(1, min(count - i, nextStart - frame))
                var r: Float = 0
                vDSP_svesq(p + i, 1, &r, vDSP_Length(len))
                sums[b] += Double(r)
                counts[b] += len
                i += len
            }
        }

        var levels: [Float] { zip(sums, counts).map { $1 == 0 ? Loudness.floorDB : Loudness.db(meanSquare: $0 / Double($1)) } }
    }

    /// dBFS per tratto di un file audio (canali mediati).
    static func levels(of url: URL, buckets: Int) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1 << 16) else { return nil }
        let channels = Int(file.processingFormat.channelCount)
        var acc = Accumulator(buckets: buckets, totalFrames: Int(file.length))
        var pos = 0
        while pos < Int(file.length) {
            if Task.isCancelled { return nil }
            guard (try? file.read(into: buf)) != nil, buf.frameLength > 0, let data = buf.floatChannelData else { break }
            // un solo canale alla volta nel conteggio: la media tra canali è la media dei loro quadrati
            for c in 0..<channels { acc.add(data[c], count: Int(buf.frameLength), startFrame: pos) }
            pos += Int(buf.frameLength)
        }
        return acc.levels
    }

    /// Il più forte tra le tracce (call e microfono) in ogni tratto.
    static func profile(urls: [URL], buckets: Int) -> [Float] {
        var out: [Float] = []
        for url in urls {
            guard let l = levels(of: url, buckets: buckets) else { continue }
            out = out.isEmpty ? l : zip(out, l).map(max)
        }
        return out
    }

    // MARK: cache (le registrazioni lunghe costano secondi da rileggere)

    private static func cacheURL(_ urls: [URL], buckets: Int) -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let sizes = urls.map { (try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int) ?? 0 }
        let key = (urls.first?.deletingLastPathComponent().lastPathComponent ?? "x") + "-" + sizes.map(String.init).joined(separator: "-") + "-\(buckets)"
        return caches.appendingPathComponent("Overheard/levels/\(key).json")
    }

    static func cachedProfile(urls: [URL], buckets: Int) -> [Float] {
        let cache = cacheURL(urls, buckets: buckets)
        if let cache, let data = try? Data(contentsOf: cache), let l = try? JSONDecoder().decode([Float].self, from: data), l.count == buckets { return l }
        let l = profile(urls: urls, buckets: buckets)
        if let cache, l.count == buckets {
            try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(l).write(to: cache)
        }
        return l
    }
}
