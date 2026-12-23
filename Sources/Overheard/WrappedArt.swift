import SwiftUI

enum WrappedPalette {
    static let coral = Color(red: 1, green: 0.34, blue: 0.4)
    static let peach = Color(red: 1, green: 0.68, blue: 0.36)
    static let violet = Color(red: 0.65, green: 0.44, blue: 1)
    static let pink = Color(red: 1, green: 0.32, blue: 0.66)
    static let flame = LinearGradient(colors: [peach, coral, pink], startPoint: .topLeading, endPoint: .bottomTrailing)
    static func accent(_ index: Int) -> Color {
        [coral, peach, violet, pink, coral, coral, .indigo, pink][index]
    }
}

struct WrappedLaunchButton: View {
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "waveform").font(.title2.bold())
                Text(verbatim: "Meeting Wrapped").font(.system(size: 16, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                Text(verbatim: String(WrappedStats.calendar.component(.year, from: Date())))
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .overlay(Capsule().stroke(.black.opacity(0.55), lineWidth: 1))
                Image(systemName: "arrow.up.right").font(.headline)
                    .offset(x: hovered && !reduced ? 2 : 0, y: hovered && !reduced ? -2 : 0)
            }
            .foregroundStyle(.black).padding(.horizontal, 17)
            .frame(maxWidth: .infinity).frame(height: 52)
            .background(LinearGradient(colors: [WrappedPalette.peach, Color(red: 1, green: 0.49, blue: 0.47), Color(red: 1, green: 0.44, blue: 0.65)],
                                       startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 16))
            .shadow(color: WrappedPalette.coral.opacity(hovered ? 0.38 : 0.14), radius: 11, y: 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { value in withAnimation(.easeOut(duration: 0.18)) { hovered = value } }
    }
}

// A stack of projected ellipses forms the moving contour of the sound wave.
// Draw at a fixed design size so the same artwork works on the export and in the window.
struct WrappedArt: View {
    let page: Int
    var phase: Double = 0

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 600
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            let seconds = phase * 18 / .pi
            switch page {
            case 5: projector(&context, seconds); return
            case 6: night(&context, seconds); return
            case 7: vinyl(&context, seconds); return
            default: break
            }
            context.rotate(by: .degrees(page == 3 ? 15 : -24))
            if page == 1 { dial(&context) }
            else { sculpture(&context) }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func sculpture(_ context: inout GraphicsContext) {
        let hourglass = page == 3
        let count = hourglass ? 100 : 168
        if hourglass {
            // Animated sand follows the axis between the two bowls.
            for i in 0..<54 {
                let t = (Double(i)/54 + phase * 3).truncatingRemainder(dividingBy: 1)
                let x = sin(Double(i)*91) * (2 + 32 * t*t)
                let dot = CGRect(x: x, y: 198 * t*t, width: 4, height: 4)
                context.fill(Path(ellipseIn: dot), with: .color(WrappedPalette.peach))
            }
        }
        for i in 0..<count {
            let f = Double(i) / Double(count - 1)
            let a = 2 * Double.pi * f
            let bend = sin(3 * a + phase)
            let r = 175 + 18 * bend
            let width = hourglass ? 17 + 162 * pow(abs(2 * f - 1), 0.83) : 69 + 37 * sin(2 * a + phase) + 10 * bend
            var segment = context
            if hourglass {
                segment.translateBy(x: 0, y: 470 * (f - 0.5))
                segment.scaleBy(x: 1, y: 0.27)
            } else {
                segment.translateBy(x: r * cos(a), y: 0.87 * r * sin(a) + 24 * cos(2 * a + phase))
                segment.rotate(by: .radians(a + 0.44 * bend))
                segment.scaleBy(x: 1, y: 0.34 + 0.38 * abs(sin(a + phase)))
            }
            let circle = Path(ellipseIn: CGRect(x: -width, y: -width, width: width * 2, height: width * 2))
            let light = (cos(a + phase) + 1) / 2
            let hue = hourglass ? 0.78 + 0.17 * f : 0.83 + 0.26 * light
            let tint = Color(hue: hue.truncatingRemainder(dividingBy: 1), saturation: 0.68, brightness: 1)
            segment.fill(circle, with: .color(Color.black.opacity(hourglass ? 0.075 : 0.21)))
            segment.stroke(circle, with: .linearGradient(Gradient(colors: [.white.opacity(0.94), tint, tint.opacity(0.23)]),
                    startPoint: CGPoint(x: -width, y: -width), endPoint: CGPoint(x: width, y: width)), lineWidth: 1.65)
        }
    }

    private func dial(_ context: inout GraphicsContext) {
        for i in 0..<180 {
            let angle = Double(i) * .pi / 90
            let wave = 0.5 + 0.25 * sin(angle * 5 + phase) + 0.25 * cos(angle * 9 - phase)
            var tick = context
            tick.rotate(by: .radians(angle))
            let h = i % 15 == 0 ? 103.0 : 12 + 73 * wave
            let path = Path(roundedRect: CGRect(x: -2.6, y: -165-h, width: 5.2, height: h), cornerRadius: 2.6)
            tick.fill(path, with: .color(i % 15 == 0 ? .white : WrappedPalette.peach.opacity(0.32 + 0.68 * wave)))
        }
        for (angle, length) in [(0.8 + phase * 0.12, 118.0), (-0.8 + phase, 156.0)] {
            var hand = context
            hand.rotate(by: .radians(angle))
            hand.fill(Path(roundedRect: CGRect(x: -7, y: -length, width: 14, height: length+7), cornerRadius: 7), with: .color(.white))
        }
        context.fill(Path(ellipseIn: CGRect(x: -17, y: -17, width: 34, height: 34)), with: .color(WrappedPalette.coral))
    }
}

struct WrappedWeek: View {
    let stats: WrappedStats
    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: geo.size.width * 0.028) {
                let calendar = WrappedStats.calendar
                let maximum = max(1, stats.weekdays.max() ?? 1)
                ForEach(0..<7, id: \.self) { offset in
                    let day = (offset + calendar.firstWeekday - 1) % 7
                    let peak = day == stats.peak
                    VStack(spacing: 8) {
                        Spacer(minLength: 0)
                        Text(verbatim: stats.weekdays[day].formatted()).fontWeight(.bold)
                        Capsule().fill(LinearGradient(colors: peak ? [WrappedPalette.peach, WrappedPalette.coral] : [WrappedPalette.violet, WrappedPalette.violet.opacity(0.18)], startPoint: .top, endPoint: .bottom))
                            .frame(height: max(3, geo.size.height * 0.68 * CGFloat(stats.weekdays[day]) / CGFloat(maximum)))
                        Text(verbatim: calendar.veryShortStandaloneWeekdaySymbols[day]).opacity(0.72)
                    }
                    .font(.system(size: min(22, geo.size.height * 0.08), weight: .medium, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(calendar.weekdaySymbols[day])
                    .accessibilityValue(stats.weekdays[day].formatted())
                }
            }.foregroundStyle(.white)
        }
    }
}

// Bonus scenes use the same normalized canvas as the clock and the web recap.
extension WrappedArt {
    private func fill(_ colors: [Color], from x: Double, _ y: Double, to u: Double, _ v: Double) -> GraphicsContext.Shading {
        .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: x, y: y), endPoint: CGPoint(x: u, y: v))
    }

    private func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x-r, y: y-r, width: r*2, height: r*2))
    }

    private func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x,y: y,width: w,height: h), cornerRadius: radius)
    }

    func projector(_ g: inout GraphicsContext, _ seconds: Double) {
        let gold = WrappedPalette.peach
        var beam = Path()
        beam.move(to: CGPoint(x: 81,y: 22))
        for point in [CGPoint(x:299,y:-123),CGPoint(x:299,y:218),CGPoint(x:81,y:75)] { beam.addLine(to: point) }
        beam.closeSubpath()
        var light = g
        light.opacity = 0.86 + 0.12 * sin(seconds * 22)
        light.fill(beam, with: fill([.white,gold.opacity(0.35),.clear], from: 82,0,to: 300,0))
        for j in 0..<90 {
            let d = (Double(j)*31+seconds*30).truncatingRemainder(dividingBy: 210)
            light.fill(circle(85+d,50+sin(73*Double(j)+seconds)*d*0.68,1+Double(j%3)*0.45), with: .color(gold))
        }
        g.fill(box(-125,122,28,95,10), with: .color(gold))
        g.fill(box(-207,204,192,21,10), with: .color(gold))
        g.fill(box(15,9,83,81,12), with: .color(gold))
        g.fill(box(88,-4,23,107,9), with: .color(.white))
        g.fill(box(-243,-46,276,196,33), with: fill([gold,WrappedPalette.coral,.purple],from: 0,-46,to: 0,180))
        for j in 0..<6 { g.fill(box(CGFloat(-212+j*16),60,8,46,4),with:.color(.black.opacity(0.7))) }
        g.fill(circle(-35,52,17), with: .color(.white))
        for (x,y,r) in [(-171.0,-118.0,109.0),(24.0,-98.0,83.0)] {
            var reel = g
            reel.translateBy(x:x,y:y)
            reel.rotate(by: .radians(seconds * 1.25))
            reel.fill(circle(0,0,r), with: fill([.yellow,gold,WrappedPalette.coral],from:-r,-r,to:r,r))
            reel.stroke(circle(0,0,r-9), with:.color(.black.opacity(0.8)),lineWidth:4)
            for _ in 0..<6 {
                reel.rotate(by: .degrees(60))
                reel.fill(circle(0,r*0.56,r*0.212), with:.color(.black.opacity(0.9)))
            }
            reel.fill(circle(0,0,13), with: .color(.black))
        }
    }

    func night(_ g: inout GraphicsContext, _ seconds: Double) {
        for j in 0..<110 {
            let i = Double(j), x = sin(i*7654)*274, y = sin(i*194)*260
            let star = GraphicsContext.Shading.color(.white.opacity(0.5+0.46*sin(i+seconds*2)))
            g.fill(circle(x,y,1+Double(j%4)*0.59),with:star)
            if j%9 == 0 {
                g.fill(box(x-9,y-1,18,2,1),with:star)
                g.fill(box(x-1,y-9,2,18,1),with:star)
            }
        }
        g.translateBy(x:-7,y:10*sin(seconds))
        var moon = Path()
        moon.addArc(center:.zero,radius:184,startAngle:.degrees(-90),endAngle:.degrees(45),clockwise:true)
        moon.addQuadCurve(to: CGPoint(x:0,y:-184),control: CGPoint(x:-144,y:118))
        g.fill(moon,with:fill([.white,WrappedPalette.violet,.indigo],from:0,-190,to:-90,182))
        for j in 0..<3 {
            let i = Double(j)
            let z = Text(verbatim:"z").font(.system(size:43+i*19,weight:.bold,design:.rounded)).foregroundColor(.white)
            g.draw(z,at:CGPoint(x:60+i*51,y:-8-i*49+sin(seconds*2+i)*6))
        }
    }

    func vinyl(_ g: inout GraphicsContext, _ seconds: Double) {
        var disc = g
        disc.rotate(by: .degrees(-15))
        disc.scaleBy(x:1,y:0.86)
        disc.fill(circle(0,14,254),with:.color(.purple.opacity(0.5)))
        disc.fill(circle(0,0,254),with:fill([.purple.opacity(0.25),.black,.indigo.opacity(0.32),.black],from:-165,-215,to:175,215))
        for radius in stride(from:106,through:252,by:4) {
            disc.stroke(circle(0,0,CGFloat(radius)),with:.color(.pink.opacity(0.35)),lineWidth:1.25)
        }
        disc.rotate(by:.radians(seconds*1.55))
        for _ in 0..<2 {
            disc.rotate(by:.degrees(180))
            for i in -28...28 {
                var glint = Path()
                let a = Double(i)*0.011
                glint.addArc(center:.zero,radius:179,startAngle:.radians(a),endAngle:.radians(a+0.012),clockwise:false)
                disc.stroke(glint,with:.color(.white.opacity(0.25*pow(1-abs(Double(i))/28,2))),lineWidth:145)
            }
        }
        disc.fill(circle(0,0,101),with:fill([WrappedPalette.peach,WrappedPalette.pink,.purple],from:-70,-70,to:70,70))
        disc.draw(Text(verbatim:"SIDE A").font(.system(size:23,weight:.bold)).foregroundColor(.black),at:CGPoint(x:0,y:-44))
        disc.fill(circle(0,0,12),with:.color(.black))
        g.translateBy(x:226,y:-196)
        g.rotate(by:.degrees(15))
        g.fill(box(-9,0,18,194,8),with:.color(.white))
        g.fill(circle(0,0,33),with:.color(WrappedPalette.pink))
        g.translateBy(x:0,y:183)
        g.rotate(by:.degrees(31))
        g.fill(box(-9,0,18,82,6),with:.color(.white))
        g.fill(box(-19,56,38,70,8),with:.color(WrappedPalette.pink))
    }
}
