import SwiftUI

/// Barra di riproduzione: a riposo una linea sottile come un normale slider. Al passaggio del mouse si alza il grafico del volume
/// (come il grafico di YouTube, ma sul volume) con i tratti senza parlato in rosso, la linea di anteprima e l'etichetta con il tempo.
struct ScrubBar: View {
    let duration: Double
    let time: Double
    let levels: [Float]
    let gaps: [(start: Double, end: Double)]
    let seek: (Double) -> Void

    @State private var hoverX: CGFloat?
    @State private var dragX: CGFloat?

    private static let restHeight: CGFloat = 20
    private static let openHeight: CGFloat = 76
    private static let trackHeight: CGFloat = 4

    private var active: Bool { hoverX != nil || dragX != nil }

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let pointer = dragX ?? hoverX
            let height = active ? Self.openHeight : Self.restHeight
            Color.clear
                // il grafico cresce verso l'alto senza spostare il resto del player
                .overlay(alignment: .bottom) {
                    ZStack(alignment: .topLeading) {
                        Canvas { ctx, size in draw(ctx, size, played: dragX ?? CGFloat(time / max(duration, 1)) * size.width, hover: pointer) }
                        if let x = pointer { tooltip(at: x, width: w, height: height) }
                    }
                    .frame(width: w, height: height)
                    .animation(.spring(response: 0.32, dampingFraction: 0.78), value: active)
                }
                // l'area sensibile cresce con il grafico, altrimenti il mouse che sale lo farebbe richiudere
                .contentShape(Path(CGRect(x: 0, y: -(height - Self.restHeight), width: w, height: height)))
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p): hoverX = min(max(p.x, 0), w)
                    case .ended: hoverX = nil
                    }
                }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { dragX = min(max($0.location.x, 0), w) }
                    .onEnded { v in
                        seek(Double(min(max(v.location.x, 0), w) / w) * duration)
                        dragX = nil
                    })
        }
        .frame(height: Self.restHeight)
        .zIndex(1)
    }

    // MARK: dati

    /// Livello normalizzato 0…1 per colonna, con un po' di smussatura (il parlato a scatti diventa una curva).
    private func profile(columns: Int) -> [CGFloat] {
        guard !levels.isEmpty, columns > 0 else { return [] }
        let audible = levels.filter { $0 > Loudness.floorDB + 1 }.sorted()
        let hi = audible.last ?? 0
        let lo = audible.isEmpty ? hi - 40 : min(hi - 12, audible[audible.count / 20])
        let raw: [CGFloat] = (0..<columns).map { c in
            let a = c * levels.count / columns, b = max(a + 1, (c + 1) * levels.count / columns)
            let lv = levels[a..<min(b, levels.count)].max() ?? Loudness.floorDB
            return CGFloat(pow(Double(max(0, min(1, (lv - lo) / max(hi - lo, 1)))), 0.85))
        }
        return raw.indices.map { i in
            let r = max(0, i - 2)...min(raw.count - 1, i + 2)
            return raw[r].reduce(0, +) / CGFloat(r.count)
        }
    }

    private func inGap(_ t: Double) -> Bool { gaps.contains { t >= $0.start && t <= $0.end } }

    // MARK: etichetta

    private func tooltip(at x: CGFloat, width: CGFloat, height: CGFloat) -> some View {
        let t = Double(x / width) * duration
        var parts = [Transcriber.stamp(t)]
        if inGap(t) { parts.append(String(localized: "Silenzio")) }
        let cols = max(1, Int(width / 3))
        let norm = profile(columns: cols)
        let n = norm.isEmpty ? 0 : norm[min(norm.count - 1, Int(x / width * CGFloat(cols)))]
        let areaH = max(0, height - Self.restHeight)
        let y = max(10, height - Self.trackHeight - 4 - areaH * n - 22)
        return Text(parts.joined(separator: " · "))
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.black.opacity(0.85), in: Capsule())
            .fixedSize()
            .position(x: min(max(x, 70), width - 70), y: y)
            .opacity(height > Self.restHeight + 12 ? 1 : 0)
            .allowsHitTesting(false)
    }

    // MARK: disegno

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, played: CGFloat, hover: CGFloat?) {
        let w = size.width, h = size.height
        guard duration > 0 else { return }
        let trackH = Self.trackHeight
        let trackY = h - trackH - 4
        let areaH = max(0, h - Self.restHeight) // a riposo nessun grafico: solo la linea

        // grafico del volume: area liscia sopra la linea
        let cols = max(2, Int(w / 3))
        let norm = profile(columns: cols)
        if areaH > 2, !norm.isEmpty {
            func point(_ c: Int) -> CGPoint { CGPoint(x: CGFloat(c) / CGFloat(cols - 1) * w, y: trackY - 2 - areaH * norm[c]) }
            var curve = Path()
            curve.move(to: CGPoint(x: 0, y: trackY - 2))
            curve.addLine(to: point(0))
            for c in 1..<cols {
                let p = point(c), q = point(c - 1)
                curve.addQuadCurve(to: CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2), control: q)
            }
            curve.addLine(to: point(cols - 1))
            curve.addLine(to: CGPoint(x: w, y: trackY - 2))
            curve.closeSubpath()

            func clipped(_ from: CGFloat, _ to: CGFloat, _ shading: GraphicsContext.Shading) {
                guard to > from else { return }
                var c = ctx
                c.clip(to: Path(CGRect(x: from, y: 0, width: to - from, height: h)))
                c.fill(curve, with: shading)
            }
            clipped(0, w, .color(.white.opacity(0.22)))
            if let hv = hover { clipped(0, hv, .color(.white.opacity(0.18))) }
            clipped(0, played, .linearGradient(Gradient(colors: [.orange.opacity(0.85), .orange.opacity(0.35)]),
                                              startPoint: CGPoint(x: 0, y: trackY - areaH), endPoint: CGPoint(x: 0, y: trackY)))
            // i tratti muti: la curva diventa rossa
            for g in gaps {
                clipped(CGFloat(g.start / duration) * w, CGFloat(g.end / duration) * w, .color(.red.opacity(0.4)))
            }
        }

        // linea (la barra normale)
        let line = Path(roundedRect: CGRect(x: 0, y: trackY, width: w, height: trackH), cornerRadius: trackH / 2)
        ctx.fill(line, with: .color(.white.opacity(0.2)))
        if let hv = hover, hv > played { ctx.fill(Path(roundedRect: CGRect(x: 0, y: trackY, width: hv, height: trackH), cornerRadius: trackH / 2), with: .color(.white.opacity(0.28))) }
        for g in gaps {
            let x0 = CGFloat(g.start / duration) * w, x1 = CGFloat(g.end / duration) * w
            ctx.fill(Path(roundedRect: CGRect(x: x0, y: trackY, width: max(2, x1 - x0), height: trackH), cornerRadius: trackH / 2), with: .color(.red.opacity(0.65)))
        }
        ctx.fill(Path(roundedRect: CGRect(x: 0, y: trackY, width: max(0, played), height: trackH), cornerRadius: trackH / 2), with: .color(.orange))

        if active {
            if let hv = hover {
                ctx.fill(Path(CGRect(x: hv - 0.5, y: 4, width: 1, height: trackY + trackH - 4)), with: .color(.white.opacity(0.8)))
                if !norm.isEmpty {
                    let n = norm[min(norm.count - 1, Int(hv / w * CGFloat(cols)))]
                    ctx.fill(Path(ellipseIn: CGRect(x: hv - 3.5, y: trackY - 2 - areaH * n - 3.5, width: 7, height: 7)), with: .color(.white))
                }
            }
            ctx.fill(Path(ellipseIn: CGRect(x: played - 7, y: trackY + trackH / 2 - 7, width: 14, height: 14)), with: .color(.orange))
        }
    }
}
