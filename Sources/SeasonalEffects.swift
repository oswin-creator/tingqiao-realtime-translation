import AppKit
import SwiftUI

private struct SeasonalGust {
    let x: CGFloat
    let startedAt = Date.now
}

private final class SeasonalOverlayState: ObservableObject {
    @Published var active = false
    @Published var gust: SeasonalGust?
}

struct ControlBarSeasonalOverlay: View {
    let mode: SeasonalEffectMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var state = SeasonalOverlayState()

    var body: some View {
        if mode != .off {
            let still = reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            SeasonalWindowProbe(onActivity: { active in
                if state.active != active { state.active = active }
                if !active { state.gust = nil }
            }, onClick: { x in
                if !still { state.gust = SeasonalGust(x: x) }
            })
            .overlay(alignment: .top) {
                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: still || !state.active)) { timeline in
                    let season = mode.resolved(for: timeline.date)
                    let now = still || !state.active ? nil : timeline.date
                    Canvas { context, size in
                        SeasonalArtwork(season: season, now: now, gust: now == nil ? nil : state.gust)
                            .draw(in: context, size: size)
                    }.frame(height: 62)
                }.offset(y: -48)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct SeasonalWindowProbe: NSViewRepresentable {
    var onActivity: (Bool) -> Void
    var onClick: (CGFloat) -> Void

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {
        view.onActivity = onActivity
        view.onClick = onClick
        view.refreshActivity()
    }
    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.disconnect() }

    final class Probe: NSView {
        var onActivity: (Bool) -> Void = { _ in }
        var onClick: (CGFloat) -> Void = { _ in }
        private var monitor: Any?
        private var reportedActivity: Bool?
        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            disconnect()
            guard let window else { return }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                         NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                         NSWindow.didDeminiaturizeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(activityChanged(_:)), name: name, object: window)
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                if let self, event.window === self.window,
                   !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    let point = self.convert(event.locationInWindow, from: nil)
                    if point.x >= 0, point.x <= self.bounds.width, point.y >= -60, point.y <= self.bounds.height {
                        self.onClick(point.x)
                    }
                }
                return event
            }
            refreshActivity()
        }

        @objc private func activityChanged(_ notification: Notification) { refreshActivity() }

        func refreshActivity() {
            let active = window.map { $0.isKeyWindow && $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) } ?? false
            guard reportedActivity != active else { return }
            reportedActivity = active
            DispatchQueue.main.async { [weak self] in
                guard let self, self.reportedActivity == active else { return }
                self.onActivity(active)
            }
        }

        func disconnect() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            NotificationCenter.default.removeObserver(self)
            reportedActivity = nil
        }
    }
}

private struct SeasonalArtwork {
    let season: SeasonalEffectMode
    let now: Date?
    let gust: SeasonalGust?

    private let edge: CGFloat = 48

    // Winter palette
    private let snowBlue = Color(red: 0.56, green: 0.77, blue: 0.96)
    private let snowMid = Color(red: 0.79, green: 0.90, blue: 0.99)
    private let pineDark = Color(red: 0.12, green: 0.43, blue: 0.30)
    private let pineMid = Color(red: 0.18, green: 0.54, blue: 0.38)
    private let pineLight = Color(red: 0.25, green: 0.63, blue: 0.45)
    private let berryRed = Color(red: 0.87, green: 0.24, blue: 0.24)
    private let starGold = Color(red: 0.98, green: 0.80, blue: 0.26)
    private let carrot = Color(red: 0.95, green: 0.49, blue: 0.15)
    private let hatCharcoal = Color(red: 0.19, green: 0.22, blue: 0.30)

    // Spring palette
    private let grassDark = Color(red: 0.24, green: 0.60, blue: 0.36)
    private let grassMid = Color(red: 0.36, green: 0.72, blue: 0.45)
    private let grassBright = Color(red: 0.55, green: 0.84, blue: 0.58)
    private let twigPlum = Color(red: 0.48, green: 0.33, blue: 0.34)
    private let jasmineYellow = Color(red: 0.97, green: 0.81, blue: 0.28)
    private let jasmineLight = Color(red: 1.0, green: 0.93, blue: 0.62)
    private let tulipRose = Color(red: 0.94, green: 0.47, blue: 0.60)
    private let tulipBlush = Color(red: 0.99, green: 0.74, blue: 0.81)
    private let sakuraPink = Color(red: 0.98, green: 0.75, blue: 0.83)
    private let sakuraDeep = Color(red: 0.90, green: 0.48, blue: 0.62)
    private let lavenderSoft = Color(red: 0.63, green: 0.67, blue: 0.93)
    private let lavenderDeep = Color(red: 0.47, green: 0.51, blue: 0.82)
    private let daisyWhite = Color(red: 0.99, green: 0.99, blue: 0.97)
    private let butterflyBlue = Color(red: 0.52, green: 0.77, blue: 0.96)
    private let wateringCanMint = Color(red: 0.47, green: 0.76, blue: 0.73)

    // Summer palette
    private let sandLight = Color(red: 0.99, green: 0.94, blue: 0.82)
    private let sandWarm = Color(red: 0.93, green: 0.81, blue: 0.60)
    private let sandStroke = Color(red: 0.83, green: 0.69, blue: 0.47)
    private let coralRed = Color(red: 0.91, green: 0.37, blue: 0.31)
    private let skyBlue = Color(red: 0.33, green: 0.68, blue: 0.92)
    private let aquaBoard = Color(red: 0.25, green: 0.76, blue: 0.78)
    private let shellPink = Color(red: 0.95, green: 0.66, blue: 0.61)
    private let trunkWarm = Color(red: 0.64, green: 0.46, blue: 0.31)
    private let trunkDeep = Color(red: 0.47, green: 0.32, blue: 0.20)
    private let palmDark = Color(red: 0.12, green: 0.49, blue: 0.30)
    private let palmMid = Color(red: 0.19, green: 0.64, blue: 0.39)
    private let palmBright = Color(red: 0.32, green: 0.77, blue: 0.49)

    // Autumn palette
    private let barkBrown = Color(red: 0.44, green: 0.27, blue: 0.19)
    private let barkDark = Color(red: 0.31, green: 0.18, blue: 0.13)
    private let mapleBurgundy = Color(red: 0.63, green: 0.15, blue: 0.15)
    private let mapleCrimson = Color(red: 0.84, green: 0.24, blue: 0.20)
    private let mapleOrange = Color(red: 0.93, green: 0.47, blue: 0.17)
    private let mapleGold = Color(red: 0.96, green: 0.72, blue: 0.22)
    private let ginkgoGold = Color(red: 0.97, green: 0.80, blue: 0.28)
    private let autumnBedLight = Color(red: 0.96, green: 0.82, blue: 0.56)
    private let autumnBedWarm = Color(red: 0.86, green: 0.52, blue: 0.27)

    private var phase: Double { now.map { $0.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 336) } ?? 0 }
    private var gustAge: Double {
        guard let now, let gust else { return .infinity }
        return max(0, now.timeIntervalSince(gust.startedAt))
    }

    func draw(in context: GraphicsContext, size: CGSize) {
        guard size.width > 68 else { return }
        switch season {
        case .winter: drawWinter(in: context, width: size.width)
        case .spring: drawSpringGarden(in: context, width: size.width)
        case .summer: drawSummerPalms(in: context, width: size.width)
        case .autumn: drawAutumnMaples(in: context, width: size.width)
        case .off, .auto: return
        }
        let gustLimit = season == .winter ? 2.2 : 2.0
        if let gust, gustAge < gustLimit {
            drawGust(in: context, width: size.width, origin: gust.x, duration: gustLimit)
        }
    }

    private func adaptiveSteps(for spanWidth: CGFloat) -> Int {
        max(56, min(180, Int(spanWidth / 8)))
    }

    private func adaptiveTaperSpan(for spanWidth: CGFloat, preferred: CGFloat = 34) -> CGFloat {
        min(preferred, max(12, spanWidth * 0.16))
    }

    private func random(_ seed: Int) -> CGFloat {
        CGFloat((seed * 137 + seed * seed * 29 + 47) % 997) / 997
    }

    private func rimY(at x: CGFloat, width: CGFloat) -> CGFloat {
        let corner = max(0, 16 - min(x, width - x))
        return edge + 16 - sqrt(max(0, 256 - corner * corner))
    }

    private func edgeTaper(at x: CGFloat, left: CGFloat, right: CGFloat, span: CGFloat = 34) -> CGFloat {
        let dLeft = max(0, min(1, (x - left) / span))
        let dRight = max(0, min(1, (right - x) / span))
        let t = min(dLeft, dRight)
        return t * t * (3 - 2 * t)
    }

    private func windEnvelope(at x: CGFloat, duration: Double, radius: CGFloat = 125) -> CGFloat {
        guard let gust, gustAge < duration else { return 0 }
        let p = gustAge / duration
        let dist = (x - gust.x) / radius
        let spatial = exp(-dist * dist)
        let primaryPush = exp(-p * 3.1) * (1 - exp(-p * 24))
        let springTail = 0.34 * pow(1 - p, 2) * sin(p * 11.5)
        return spatial * (primaryPush + springTail)
    }

    private func sway(at x: CGFloat, index: Int, breezeAmp: CGFloat = 1.6, gustAmp: CGFloat = 20) -> CGFloat {
        let breeze = now == nil ? 0 : sin(phase * 1.4 + Double(index) * 0.9) * breezeAmp
        let direction: CGFloat = x < (gust?.x ?? x) ? -1 : 1
        return breeze + direction * gustAmp * windEnvelope(at: x, duration: 2.0)
    }

    // MARK: - Winter: Thick Snow Bank + Christmas Trees + Snowman + Rich Snowfall

    private func drawWinter(in context: GraphicsContext, width: CGFloat) {
        let treeSpecs: [(CGFloat, CGFloat)] = width >= 620
            ? [(0.062, 30), (0.135, 22), (0.93, 27)]
            : width >= 360 ? [(0.08, 27), (0.92, 24)] : [(0.11, 24)]
        for (idx, spec) in treeSpecs.enumerated() {
            let tx = width * spec.0
            let ty = rimY(at: tx, width: width) - 5
            drawChristmasTree(in: context, base: CGPoint(x: tx, y: ty), height: spec.1, index: idx)
        }

        if width >= 300 {
            let snowmanX = width >= 620 ? width * 0.845 : width * 0.78
            let snowmanY = rimY(at: snowmanX, width: width) - 5
            drawSnowman(in: context, base: CGPoint(x: snowmanX, y: snowmanY))
        }

        // Thick sculpted snow bank along top rim — smoothly tapers to 0 at both curved corners
        let left: CGFloat = 10
        let right = width - left
        let spanW = right - left
        var crest = Path()
        var basePoints: [CGPoint] = []
        let steps = adaptiveSteps(for: spanW)
        let taperSpan = adaptiveTaperSpan(for: spanW, preferred: 32)
        for i in 0...steps {
            let x = left + spanW * CGFloat(i) / CGFloat(steps)
            let y = rimY(at: x, width: width)
            let taper = edgeTaper(at: x, left: left, right: right, span: taperSpan)
            basePoints.append(CGPoint(x: x, y: y + 1.0 * taper))
            let wave = (7.2 + 2.2 * sin(x * 0.025) + 1.4 * cos(x * 0.063) + 0.8 * sin(x * 0.11)) * taper
            let dip = 9.0 * max(0, windEnvelope(at: x, duration: 2.2, radius: 95)) * taper
            let h = taper > 0.001 ? max(0.3 * taper, wave - dip) : 0
            let pt = CGPoint(x: x, y: y - h)
            if i == 0 { crest.move(to: pt) } else { crest.addLine(to: pt) }
        }
        var bank = crest
        for pt in basePoints.reversed() { bank.addLine(to: pt) }
        bank.closeSubpath()

        context.fill(bank, with: .linearGradient(
            Gradient(colors: [.white.opacity(0.96), snowMid.opacity(0.90), snowBlue.opacity(0.76)]),
            startPoint: CGPoint(x: 0, y: edge - 13), endPoint: CGPoint(x: 0, y: edge + 3)
        ))
        context.stroke(crest, with: .color(snowBlue.opacity(0.74)), style: StrokeStyle(lineWidth: 1.0, lineCap: .round, lineJoin: .round))
        context.stroke(crest, with: .color(.white.opacity(0.85)), lineWidth: 0.45)

        // Snow dots
        for i in 0..<24 {
            let t = drift(i, cycle: 7.5 + Double(i % 4) * 1.4)
            let x = 10 + random(i + 8) * (width - 20) + 6 * sin(t * 2 * .pi + Double(i))
            let y = 3 + t * (edge - 6)
            let r = 1.15 + random(i + 50) * 1.45
            let alpha = (0.48 + random(i + 64) * 0.44) * fade(t)
            dot(in: context, x: x, y: y, radius: r, color: (i.isMultiple(of: 2) ? Color.white : snowMid).opacity(alpha))
            dot(in: context, x: x, y: y, radius: r * 1.35, color: snowBlue.opacity(alpha * 0.35))
        }
        // Crystalline 6-point snowflakes
        for i in 0..<10 {
            let t = drift(i + 41, cycle: 10 + Double(i % 3) * 2.2)
            let x = 16 + random(i + 91) * (width - 32) + 8 * sin(t * 2 * .pi)
            let y = 5 + t * (edge - 12)
            let r = 3.1 + random(i + 107) * 1.8
            drawSnowflakeCrystal(in: context, center: CGPoint(x: x, y: y), radius: r, angle: t * 3.2 + Double(i),
                                 color: snowBlue.opacity(0.78 * fade(t)))
        }
    }

    private func drawChristmasTree(in context: GraphicsContext, base: CGPoint, height: CGFloat, index: Int) {
        let bend = sway(at: base.x, index: index, breezeAmp: 1.1, gustAmp: 13)
        let trunkW = height * 0.14
        let trunkH = height * 0.18
        let trunkRect = CGRect(x: base.x - trunkW / 2, y: base.y - trunkH, width: trunkW, height: trunkH + 2)
        context.fill(Path(roundedRect: trunkRect, cornerRadius: 1.5), with: .color(barkBrown.opacity(0.9)))

        let tiers = 4
        let colors = [pineDark, pineMid, pineLight, pineMid]
        for tier in 0..<tiers {
            let f0 = CGFloat(tier) / CGFloat(tiers)
            let f1 = CGFloat(tier + 1) / CGFloat(tiers)
            let yBottom = base.y - trunkH * 0.65 - f0 * (height * 0.72)
            let yTop = base.y - trunkH * 0.65 - (f1 * 0.88 + 0.14) * (height * 0.84)
            let halfW = height * (0.37 - f0 * 0.085)
            let shiftB = bend * (0.25 + f0 * 0.55)
            let shiftT = bend * (0.45 + f1 * 0.55)

            var tri = Path()
            tri.move(to: CGPoint(x: base.x + shiftT, y: yTop))
            tri.addLine(to: CGPoint(x: base.x + shiftB + halfW, y: yBottom))
            tri.addQuadCurve(to: CGPoint(x: base.x + shiftB - halfW, y: yBottom),
                             control: CGPoint(x: base.x + shiftB, y: yBottom + 3.2))
            tri.closeSubpath()
            context.fill(tri, with: .color(colors[tier].opacity(0.95)))

            // Snow cap along lower bough edge
            var snowCap = Path()
            snowCap.move(to: CGPoint(x: base.x + shiftB - halfW * 0.88, y: yBottom - 1.4))
            snowCap.addQuadCurve(to: CGPoint(x: base.x + shiftB + halfW * 0.88, y: yBottom - 1.4),
                                 control: CGPoint(x: base.x + shiftB, y: yBottom + 3.4))
            context.stroke(snowCap, with: .color(.white.opacity(0.92)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))

            // Subtle festive fairy lights on tiers
            if tier < 3 {
                let ox = base.x + shiftB + (tier.isMultiple(of: 2) ? -halfW * 0.36 : halfW * 0.34)
                let oy = (yTop + yBottom) * 0.56
                let bulbColor: Color = tier == 0 ? berryRed : (tier == 1 ? starGold : snowBlue)
                let pulse = now == nil ? 0.9 : 0.72 + 0.28 * sin(phase * 3.5 + Double(index + tier))
                dot(in: context, x: ox, y: oy, radius: 1.65, color: bulbColor.opacity(pulse))
                let ox2 = base.x + shiftB + (tier.isMultiple(of: 2) ? halfW * 0.28 : -halfW * 0.25)
                dot(in: context, x: ox2, y: oy + 1.2, radius: 1.4, color: starGold.opacity(pulse))
            }
        }

        // Golden star on tree apex
        let apex = CGPoint(x: base.x + bend, y: base.y - height)
        drawStar(in: context, center: apex, outerR: 3.3, innerR: 1.4, color: starGold.opacity(0.96))
    }

    private func drawSnowman(in context: GraphicsContext, base: CGPoint) {
        let tilt = sway(at: base.x, index: 7, breezeAmp: 0.5, gustAmp: 7.5)
        let bodyR: CGFloat = 7.7
        let headR: CGFloat = 5.1
        let bodyCenter = CGPoint(x: base.x + tilt * 0.28, y: base.y - bodyR + 1.2)
        let headCenter = CGPoint(x: base.x + tilt * 0.72, y: bodyCenter.y - bodyR - headR * 0.62)

        // Lower body snowball
        let bodyRect = CGRect(x: bodyCenter.x - bodyR, y: bodyCenter.y - bodyR, width: bodyR * 2, height: bodyR * 2)
        context.fill(Path(ellipseIn: bodyRect), with: .radialGradient(
            Gradient(colors: [.white, snowMid.opacity(0.95)]),
            center: CGPoint(x: bodyCenter.x - 1.9, y: bodyCenter.y - 2.2), startRadius: 0.8, endRadius: bodyR * 1.15
        ))
        context.stroke(Path(ellipseIn: bodyRect), with: .color(snowBlue.opacity(0.55)), lineWidth: 0.7)

        // Coal buttons
        dot(in: context, x: bodyCenter.x, y: bodyCenter.y - 1.7, radius: 0.9, color: hatCharcoal)
        dot(in: context, x: bodyCenter.x, y: bodyCenter.y + 1.7, radius: 0.9, color: hatCharcoal)

        // Head snowball
        let headRect = CGRect(x: headCenter.x - headR, y: headCenter.y - headR, width: headR * 2, height: headR * 2)
        context.fill(Path(ellipseIn: headRect), with: .radialGradient(
            Gradient(colors: [.white, snowMid.opacity(0.94)]),
            center: CGPoint(x: headCenter.x - 1.3, y: headCenter.y - 1.5), startRadius: 0.8, endRadius: headR * 1.15
        ))
        context.stroke(Path(ellipseIn: headRect), with: .color(snowBlue.opacity(0.55)), lineWidth: 0.65)

        // Eyes & carrot nose
        dot(in: context, x: headCenter.x - 1.75, y: headCenter.y - 1.2, radius: 0.8, color: hatCharcoal)
        dot(in: context, x: headCenter.x + 1.6, y: headCenter.y - 1.2, radius: 0.8, color: hatCharcoal)
        var nose = Path()
        nose.move(to: CGPoint(x: headCenter.x + 0.15, y: headCenter.y - 0.2))
        nose.addLine(to: CGPoint(x: headCenter.x + 4.3, y: headCenter.y + 0.55))
        nose.addLine(to: CGPoint(x: headCenter.x + 0.15, y: headCenter.y + 1.25))
        nose.closeSubpath()
        context.fill(nose, with: .color(carrot))

        // Cozy red scarf + fluttering tail
        let neckY = headCenter.y + headR - 0.6
        let scarfBar = CGRect(x: headCenter.x - 5.1, y: neckY - 1.1, width: 10.2, height: 2.6)
        context.fill(Path(roundedRect: scarfBar, cornerRadius: 1.2), with: .color(berryRed))
        let tailWave = (now == nil ? 0 : sin(phase * 3.2) * 1.3) + tilt * 0.72
        var scarfTail = Path()
        scarfTail.move(to: CGPoint(x: headCenter.x + 2.4, y: neckY + 0.9))
        scarfTail.addQuadCurve(to: CGPoint(x: headCenter.x + 5.5 + tailWave, y: neckY + 5.5),
                               control: CGPoint(x: headCenter.x + 4.9 + tailWave * 0.5, y: neckY + 2.7))
        context.stroke(scarfTail, with: .color(berryRed), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))

        // Cute mini top hat
        var hatCtx = context
        hatCtx.translateBy(x: headCenter.x, y: headCenter.y - headR + 0.6)
        hatCtx.rotate(by: .radians(Double(tilt) * 0.028 - 0.08))
        hatCtx.fill(Path(roundedRect: CGRect(x: -5.7, y: -1.4, width: 11.4, height: 1.9), cornerRadius: 0.95), with: .color(hatCharcoal))
        hatCtx.fill(Path(roundedRect: CGRect(x: -3.6, y: -6.5, width: 7.2, height: 5.6), cornerRadius: 1.1), with: .color(hatCharcoal))
        hatCtx.fill(Path(CGRect(x: -3.6, y: -2.4, width: 7.2, height: 1.3)), with: .color(berryRed))
        hatCtx.fill(Path(roundedRect: CGRect(x: -3.1, y: -7.3, width: 6.2, height: 1.5), cornerRadius: 0.75), with: .color(.white.opacity(0.95)))
    }

    private func drawSnowflakeCrystal(in context: GraphicsContext, center: CGPoint, radius: CGFloat, angle: Double, color: Color) {
        var ctx = context
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: .radians(angle))
        var path = Path()
        for k in 0..<3 {
            let a = Double(k) * .pi / 3
            let dx = cos(a) * radius
            let dy = sin(a) * radius
            path.move(to: CGPoint(x: -dx, y: -dy))
            path.addLine(to: CGPoint(x: dx, y: dy))
        }
        ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.0, lineCap: .round))
        dot(in: ctx, x: 0, y: 0, radius: radius * 0.28, color: .white.opacity(0.92))
    }

    private func drawStar(in context: GraphicsContext, center: CGPoint, outerR: CGFloat, innerR: CGFloat, color: Color) {
        var star = Path()
        for i in 0..<10 {
            let r = i.isMultiple(of: 2) ? outerR : innerR
            let a = Double(i) * .pi / 5 - .pi / 2
            let pt = CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r)
            if i == 0 { star.move(to: pt) } else { star.addLine(to: pt) }
        }
        star.closeSubpath()
        context.fill(star, with: .color(color))
    }

    // MARK: - Spring: Botanical Miniature Flower Garden (Smooth Tapered Meadow + Tulips, Sakura, Jasmine, Lavender, Fence, Watering Can & Butterflies)

    private func drawSpringGarden(in context: GraphicsContext, width: CGFloat) {
        // 1. Soft velvety meadow rim that smoothly tapers to 0px at both curved corners
        let left: CGFloat = 10
        let right = width - left
        let spanW = right - left
        var turfCrest = Path()
        var rimPts: [CGPoint] = []
        let steps = adaptiveSteps(for: spanW)
        let taperSpan = adaptiveTaperSpan(for: spanW, preferred: 36)
        for i in 0...steps {
            let x = left + spanW * CGFloat(i) / CGFloat(steps)
            let y = rimY(at: x, width: width)
            let taper = edgeTaper(at: x, left: left, right: right, span: taperSpan)
            rimPts.append(CGPoint(x: x, y: y + 0.8 * taper))
            let h = (4.6 + 1.6 * sin(x * 0.042) + 0.9 * cos(x * 0.10)) * taper
            let pt = CGPoint(x: x, y: y - h)
            if i == 0 { turfCrest.move(to: pt) } else { turfCrest.addLine(to: pt) }
        }
        var turf = turfCrest
        for pt in rimPts.reversed() { turf.addLine(to: pt) }
        turf.closeSubpath()
        context.fill(turf, with: .linearGradient(
            Gradient(colors: [grassBright.opacity(0.88), grassMid.opacity(0.86), grassDark.opacity(0.78)]),
            startPoint: CGPoint(x: 0, y: edge - 8), endPoint: CGPoint(x: 0, y: edge + 2)
        ))
        context.stroke(turfCrest, with: .color(grassDark.opacity(0.32)), style: StrokeStyle(lineWidth: 0.7, lineCap: .round))

        // 2. Charming white wooden garden picket fence + vintage mint watering can (hidden only on ultra-narrow bars)
        let showFence = width >= 460
        let showCan = width >= 360
        if showFence {
            let fenceX = width * (width >= 660 ? 0.74 : 0.72)
            drawGardenFence(in: context, centerX: fenceX, baseY: rimY(at: fenceX, width: width) - 2.6)
        }
        let canX = width * (width >= 660 ? 0.25 : 0.27)
        if showCan {
            drawWateringCan(in: context, base: CGPoint(x: canX, y: rimY(at: canX, width: width) - 2.8))
        }

        // 3. Delicate tapered grass blades & young sprouts (capped for ultra-wide 5K/6K displays)
        let bladeCount = min(110, max(24, Int(width / 13)))
        let innerBladeSpan = max(1, spanW - 32)
        for i in 0..<bladeCount {
            let x = left + 16 + innerBladeSpan * (CGFloat(i) + random(i + 3) * 0.65) / CGFloat(bladeCount)
            let taper = edgeTaper(at: x, left: left + 10, right: right - 10, span: min(28, innerBladeSpan * 0.2))
            let baseY = rimY(at: x, width: width) - 1.5 * taper
            let bend = sway(at: x, index: i, breezeAmp: 1.2, gustAmp: 12)
            let h = (4.5 + random(i + 19) * 6.8) * (0.45 + 0.55 * taper)
            let tip = CGPoint(x: x + bend + (i.isMultiple(of: 2) ? 1.8 : -1.8), y: baseY - h)
            var blade = Path()
            blade.move(to: CGPoint(x: x - 0.65, y: baseY + 0.8))
            blade.addQuadCurve(to: tip, control: CGPoint(x: x + bend * 0.35 - 0.3, y: baseY - h * 0.55))
            blade.addQuadCurve(to: CGPoint(x: x + 0.65, y: baseY + 0.8), control: CGPoint(x: x + bend * 0.35 + 0.5, y: baseY - h * 0.52))
            blade.closeSubpath()
            let col = i % 3 == 0 ? grassBright : (i % 3 == 1 ? grassMid : grassDark)
            context.fill(blade, with: .color(col.opacity(0.84)))
        }

        // 4. Full botanical garden across the entire top rim — capped for ultra-wide displays
        let flowerCount = min(56, max(10, Int(width / 25)))
        let innerFlowerSpan = max(1, spanW - 44)
        for i in 0..<flowerCount {
            let frac = (CGFloat(i) + 0.3 + random(i + 11) * 0.4) / CGFloat(flowerCount)
            let x = left + 22 + innerFlowerSpan * frac
            if showCan && abs(x - canX) < 11 { continue }
            let taper = edgeTaper(at: x, left: left + 12, right: right - 12, span: min(36, innerFlowerSpan * 0.22))
            let baseY = rimY(at: x, width: width) - 2.2 * taper
            let h = (11.5 + random(i + 23) * 12.5) * (0.65 + 0.35 * taper)
            let bend = sway(at: x, index: i, breezeAmp: 1.4, gustAmp: 15)

            switch i % 4 {
            case 0:
                drawBotanicalTulip(in: context, base: CGPoint(x: x, y: baseY), height: h, bend: bend,
                                   rose: (i / 4).isMultiple(of: 2), scale: 0.82 + random(i + 37) * 0.26)
            case 1:
                drawSakuraSprig(in: context, base: CGPoint(x: x, y: baseY), height: h, bend: bend,
                                scale: 0.80 + random(i + 41) * 0.26)
            case 2:
                drawLavenderSprig(in: context, base: CGPoint(x: x, y: baseY), height: h * 0.96, bend: bend)
            default:
                drawWinterJasmine(in: context, base: CGPoint(x: x, y: baseY), height: h * 0.92, bend: bend,
                                  scale: 0.82 + random(i + 53) * 0.24)
            }
        }

        // 5. Delicate fluttering butterflies hovering over the garden (dart away on click gust)
        let butterflySpecs: [(CGFloat, CGFloat, Color)] = width >= 620
            ? [(0.34, 24, butterflyBlue), (0.60, 20, jasmineYellow), (0.83, 25, tulipBlush)]
            : [(0.38, 22, butterflyBlue), (0.68, 21, jasmineYellow)]
        for (idx, b) in butterflySpecs.enumerated() {
            let baseX = width * b.0
            let driftX = now == nil ? 0 : sin(phase * 1.1 + Double(idx) * 2.1) * 10
            let driftY = now == nil ? 0 : cos(phase * 1.9 + Double(idx) * 1.7) * 3.2
            let gustPush = sway(at: baseX, index: idx + 20, breezeAmp: 0, gustAmp: 22)
            let bx = max(24, min(width - 24, baseX + driftX + gustPush))
            let by = rimY(at: bx, width: width) - b.1 + driftY - abs(gustPush) * 0.35
            drawButterfly(in: context, center: CGPoint(x: bx, y: by), color: b.2, index: idx,
                          tilt: Double(gustPush) * 0.03 + (idx.isMultiple(of: 2) ? 0.18 : -0.18))
        }

        // 6. Soft drifting cherry-blossom & jasmine petals
        for i in 0..<16 {
            let t = drift(i + 31, cycle: 9.8 + Double(i % 4) * 1.6)
            let x = 18 + random(i + 71) * (width - 36) + sin(t * 2.4 * .pi + Double(i)) * 15
            let y = 4 + t * (edge - 9)
            let col = i % 3 == 0 ? sakuraPink : (i % 3 == 1 ? jasmineLight : daisyWhite)
            drawNotchedPetal(in: context, at: CGPoint(x: x, y: y), size: 3.6, angle: t * 5.8 + Double(i), color: col.opacity(0.84 * fade(t)))
        }
    }

    private func drawBotanicalTulip(in context: GraphicsContext, base: CGPoint, height: CGFloat, bend: CGFloat, rose: Bool, scale: CGFloat) {
        let tip = CGPoint(x: base.x + bend, y: base.y - height)
        var stem = Path()
        stem.move(to: CGPoint(x: base.x, y: base.y + 0.8))
        stem.addQuadCurve(to: tip, control: CGPoint(x: base.x + bend * 0.35, y: base.y - height * 0.5))
        context.stroke(stem, with: .color(grassDark.opacity(0.9)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))

        // Slender curved tulip leaves hugging the stem base
        for side: CGFloat in [-1, 1] {
            var leaf = Path()
            let lh = height * (side < 0 ? 0.62 : 0.48)
            leaf.move(to: CGPoint(x: base.x, y: base.y + 0.5))
            leaf.addQuadCurve(to: CGPoint(x: base.x + side * 4.5 + bend * 0.25, y: base.y - lh),
                              control: CGPoint(x: base.x + side * 4.8, y: base.y - lh * 0.35))
            leaf.addQuadCurve(to: CGPoint(x: base.x, y: base.y + 0.5),
                              control: CGPoint(x: base.x + side * 1.5, y: base.y - lh * 0.52))
            leaf.closeSubpath()
            context.fill(leaf, with: .color((side < 0 ? grassMid : grassBright).opacity(0.88)))
        }

        // Cupped 3-petal tulip chalice
        let outerCol = rose ? tulipRose : jasmineYellow
        let innerCol = rose ? tulipBlush : jasmineLight
        var ctx = context
        ctx.translateBy(x: tip.x, y: tip.y)
        ctx.rotate(by: .radians(Double(bend) * 0.032))
        ctx.scaleBy(x: scale, y: scale)

        // Back center petal
        ctx.fill(Path(ellipseIn: CGRect(x: -2.4, y: -6.8, width: 4.8, height: 6.8)), with: .color(innerCol))
        // Left & right sculpted overlapping petals
        for side: CGFloat in [-1, 1] {
            var p = Path()
            p.move(to: CGPoint(x: 0, y: 0.4))
            p.addQuadCurve(to: CGPoint(x: side * 3.4, y: -5.8), control: CGPoint(x: side * 4.4, y: -1.4))
            p.addQuadCurve(to: CGPoint(x: 0, y: -1.6), control: CGPoint(x: side * 0.8, y: -5.8))
            p.closeSubpath()
            ctx.fill(p, with: .color(outerCol.opacity(0.95)))
        }
    }

    private func drawSakuraSprig(in context: GraphicsContext, base: CGPoint, height: CGFloat, bend: CGFloat, scale: CGFloat) {
        let tip = CGPoint(x: base.x + bend, y: base.y - height)
        var twig = Path()
        twig.move(to: CGPoint(x: base.x, y: base.y + 0.8))
        twig.addQuadCurve(to: tip, control: CGPoint(x: base.x + bend * 0.35 - 1.8, y: base.y - height * 0.52))
        context.stroke(twig, with: .color(twigPlum.opacity(0.82)), style: StrokeStyle(lineWidth: 1.05, lineCap: .round))

        // Tiny young leaf + side bud
        let mid = CGPoint(x: base.x + bend * 0.45, y: base.y - height * 0.48)
        ellipse(in: context, at: CGPoint(x: mid.x + 2.6, y: mid.y), size: CGSize(width: 2.0, height: 4.4), angle: 0.7, color: grassBright.opacity(0.88))
        dot(in: context, x: mid.x - 2.6, y: mid.y - 1.5, radius: 1.5, color: sakuraDeep.opacity(0.85))

        // 5-petal sakura bloom with subtle notched heart petals & delicate stamen dots
        var ctx = context
        ctx.translateBy(x: tip.x, y: tip.y)
        ctx.scaleBy(x: scale, y: scale)
        for p in 0..<5 {
            let a = Double(p) * 2 * .pi / 5 + Double(bend) * 0.035
            drawNotchedPetal(in: ctx, at: CGPoint(x: 2.8 * sin(a), y: -2.8 * cos(a)), size: 4.3, angle: a, color: sakuraPink.opacity(0.96))
        }
        dot(in: ctx, x: 0, y: 0, radius: 1.5, color: sakuraDeep.opacity(0.88))
        for s in 0..<4 {
            let sa = Double(s) * .pi / 2 + 0.4
            dot(in: ctx, x: 1.8 * cos(sa), y: 1.8 * sin(sa), radius: 0.45, color: jasmineLight)
        }
    }

    private func drawWinterJasmine(in context: GraphicsContext, base: CGPoint, height: CGFloat, bend: CGFloat, scale: CGFloat) {
        let tip = CGPoint(x: base.x + bend, y: base.y - height)
        var stem = Path()
        stem.move(to: CGPoint(x: base.x, y: base.y + 0.8))
        stem.addQuadCurve(to: tip, control: CGPoint(x: base.x + bend * 0.38 + 2.0, y: base.y - height * 0.5))
        context.stroke(stem, with: .color(grassDark.opacity(0.88)), style: StrokeStyle(lineWidth: 1.05, lineCap: .round))

        let mid = CGPoint(x: base.x + bend * 0.48, y: base.y - height * 0.46)
        ellipse(in: context, at: CGPoint(x: mid.x - 2.4, y: mid.y), size: CGSize(width: 1.8, height: 4.5), angle: -0.75, color: grassMid.opacity(0.9))
        ellipse(in: context, at: CGPoint(x: mid.x + 2.4, y: mid.y + 0.8), size: CGSize(width: 1.7, height: 4.2), angle: 0.72, color: grassBright.opacity(0.88))

        // 6 pointed slender teardrop petals with sunlit inner sheen
        var ctx = context
        ctx.translateBy(x: tip.x, y: tip.y)
        ctx.scaleBy(x: scale, y: scale)
        for p in 0..<6 {
            let a = Double(p) * .pi / 3 + Double(bend) * 0.035
            var pc = ctx
            pc.rotate(by: .radians(a))
            var petal = Path()
            petal.move(to: .zero)
            petal.addQuadCurve(to: CGPoint(x: 0, y: -5.2), control: CGPoint(x: -2.1, y: -2.8))
            petal.addQuadCurve(to: .zero, control: CGPoint(x: 2.1, y: -2.8))
            petal.closeSubpath()
            pc.fill(petal, with: .color(p.isMultiple(of: 2) ? jasmineYellow : jasmineLight))
        }
        dot(in: ctx, x: 0, y: 0, radius: 1.25, color: Color(red: 0.89, green: 0.54, blue: 0.12))
    }

    private func drawLavenderSprig(in context: GraphicsContext, base: CGPoint, height: CGFloat, bend: CGFloat) {
        let tip = CGPoint(x: base.x + bend, y: base.y - height)
        var stem = Path()
        stem.move(to: CGPoint(x: base.x, y: base.y + 0.8))
        stem.addQuadCurve(to: tip, control: CGPoint(x: base.x + bend * 0.38, y: base.y - height * 0.5))
        context.stroke(stem, with: .color(grassMid.opacity(0.88)), style: StrokeStyle(lineWidth: 1.0, lineCap: .round))

        // Clustered dainty lavender/periwinkle floret buds climbing the upper half
        for k in 0..<5 {
            let t = 0.52 + CGFloat(k) * 0.115
            let omt = 1 - t
            let fx = omt * omt * base.x + 2 * omt * t * (base.x + bend * 0.38) + t * t * tip.x
            let fy = omt * omt * base.y + 2 * omt * t * (base.y - height * 0.5) + t * t * tip.y
            let spread: CGFloat = (1 - CGFloat(k) * 0.14) * 2.1
            let col = k.isMultiple(of: 2) ? lavenderSoft : lavenderDeep
            ellipse(in: context, at: CGPoint(x: fx - spread * 0.7, y: fy), size: CGSize(width: 2.1, height: 3.0), angle: -0.35, color: col.opacity(0.92))
            ellipse(in: context, at: CGPoint(x: fx + spread * 0.7, y: fy - 0.5), size: CGSize(width: 2.1, height: 3.0), angle: 0.35, color: col.opacity(0.92))
        }
        ellipse(in: context, at: CGPoint(x: tip.x, y: tip.y - 1.2), size: CGSize(width: 2.0, height: 2.9), angle: Double(bend) * 0.04, color: lavenderSoft)
    }

    private func drawNotchedPetal(in context: GraphicsContext, at point: CGPoint, size: CGFloat, angle: Double, color: Color) {
        var ctx = context
        ctx.translateBy(x: point.x, y: point.y)
        ctx.rotate(by: .radians(angle))
        let s = size * 0.5
        var p = Path()
        p.move(to: CGPoint(x: 0, y: s * 0.9))
        p.addQuadCurve(to: CGPoint(x: -s * 0.62, y: -s * 0.9), control: CGPoint(x: -s * 1.15, y: 0))
        p.addLine(to: CGPoint(x: 0, y: -s * 0.48))
        p.addLine(to: CGPoint(x: s * 0.62, y: -s * 0.9))
        p.addQuadCurve(to: CGPoint(x: 0, y: s * 0.9), control: CGPoint(x: s * 1.15, y: 0))
        p.closeSubpath()
        ctx.fill(p, with: .color(color))
    }

    private func drawGardenFence(in context: GraphicsContext, centerX: CGFloat, baseY: CGFloat) {
        let picketWhite = Color(red: 0.98, green: 0.98, blue: 0.99)
        let picketEdge = Color(red: 0.82, green: 0.85, blue: 0.90)
        // Two horizontal rails behind pickets
        context.fill(Path(roundedRect: CGRect(x: centerX - 18, y: baseY - 10.2, width: 36, height: 1.8), cornerRadius: 0.6), with: .color(picketEdge.opacity(0.75)))
        context.fill(Path(roundedRect: CGRect(x: centerX - 18, y: baseY - 4.6, width: 36, height: 1.8), cornerRadius: 0.6), with: .color(picketEdge.opacity(0.75)))
        // 5 neat pointed white pickets
        for i in -2...2 {
            let px = centerX + CGFloat(i) * 7.6
            var picket = Path()
            picket.move(to: CGPoint(x: px - 2.1, y: baseY + 0.8))
            picket.addLine(to: CGPoint(x: px - 2.1, y: baseY - 11.4))
            picket.addLine(to: CGPoint(x: px, y: baseY - 14.0))
            picket.addLine(to: CGPoint(x: px + 2.1, y: baseY - 11.4))
            picket.addLine(to: CGPoint(x: px + 2.1, y: baseY + 0.8))
            picket.closeSubpath()
            context.fill(picket, with: .color(picketWhite.opacity(0.95)))
            context.stroke(picket, with: .color(picketEdge.opacity(0.75)), lineWidth: 0.6)
        }
    }

    private func drawWateringCan(in context: GraphicsContext, base: CGPoint) {
        let canDark = Color(red: 0.34, green: 0.62, blue: 0.60)
        // Spout reaching right & rose head
        var spout = Path()
        spout.move(to: CGPoint(x: base.x + 3.6, y: base.y - 3.0))
        spout.addLine(to: CGPoint(x: base.x + 10.0, y: base.y - 8.2))
        context.stroke(spout, with: .color(canDark), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
        ellipse(in: context, at: CGPoint(x: base.x + 10.6, y: base.y - 8.8), size: CGSize(width: 2.6, height: 3.8), angle: -0.6, color: wateringCanMint)
        // Curved top/back handle
        var handle = Path()
        handle.move(to: CGPoint(x: base.x - 4.0, y: base.y - 2.4))
        handle.addCurve(to: CGPoint(x: base.x + 1.8, y: base.y - 9.0),
                        control1: CGPoint(x: base.x - 8.2, y: base.y - 5.2),
                        control2: CGPoint(x: base.x - 5.6, y: base.y - 11.8))
        context.stroke(handle, with: .color(canDark), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))
        // Tapered pastel mint can body
        var body = Path()
        body.move(to: CGPoint(x: base.x - 4.6, y: base.y + 0.6))
        body.addLine(to: CGPoint(x: base.x - 3.6, y: base.y - 8.4))
        body.addLine(to: CGPoint(x: base.x + 3.6, y: base.y - 8.4))
        body.addLine(to: CGPoint(x: base.x + 4.6, y: base.y + 0.6))
        body.closeSubpath()
        context.fill(body, with: .linearGradient(Gradient(colors: [wateringCanMint, canDark]),
                                                 startPoint: CGPoint(x: base.x - 4, y: base.y - 8), endPoint: CGPoint(x: base.x + 4, y: base.y)))
        context.fill(Path(roundedRect: CGRect(x: base.x - 4.0, y: base.y - 9.2, width: 8.0, height: 1.5), cornerRadius: 0.7), with: .color(.white.opacity(0.8)))
    }

    private func drawButterfly(in context: GraphicsContext, center: CGPoint, color: Color, index: Int, tilt: Double) {
        let flap = now == nil ? 0.85 : 0.45 + 0.55 * abs(sin(phase * 7.5 + Double(index) * 1.4))
        var ctx = context
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: .radians(tilt))
        for side: CGFloat in [-1, 1] {
            let wx = side * 2.4 * CGFloat(flap)
            ellipse(in: ctx, at: CGPoint(x: wx, y: -1.4), size: CGSize(width: 4.0 * CGFloat(flap), height: 3.1), angle: Double(side) * -0.45, color: color.opacity(0.92))
            ellipse(in: ctx, at: CGPoint(x: wx * 0.78, y: 1.4), size: CGSize(width: 2.9 * CGFloat(flap), height: 2.3), angle: Double(side) * 0.4, color: color.opacity(0.82))
        }
        ctx.fill(Path(roundedRect: CGRect(x: -0.55, y: -2.4, width: 1.1, height: 4.8), cornerRadius: 0.5), with: .color(twigPlum.opacity(0.9)))
    }

    // MARK: - Summer: Refined Seaside Beach (Sand Dunes + Umbrella + Beach Ball + Surfboard + Sculpted Palms)

    private func drawSummerPalms(in context: GraphicsContext, width: CGFloat) {
        // 1. Soft sunlit golden sand dunes along the entire top rim — smoothly tapers to 0px at both curved corners
        let left: CGFloat = 10
        let right = width - left
        let spanW = right - left
        var sandCrest = Path()
        var basePts: [CGPoint] = []
        let steps = adaptiveSteps(for: spanW)
        let taperSpan = adaptiveTaperSpan(for: spanW, preferred: 34)
        for i in 0...steps {
            let x = left + spanW * CGFloat(i) / CGFloat(steps)
            let y = rimY(at: x, width: width)
            let taper = edgeTaper(at: x, left: left, right: right, span: taperSpan)
            basePts.append(CGPoint(x: x, y: y + 0.9 * taper))
            let dune = (5.4 + 2.0 * sin(x * 0.021) + 1.1 * cos(x * 0.053) + 0.5 * sin(x * 0.12)) * taper
            let dip = 4.6 * max(0, windEnvelope(at: x, duration: 2.0, radius: 88)) * taper
            let h = taper > 0.001 ? max(0.3 * taper, dune - dip) : 0
            let pt = CGPoint(x: x, y: y - h)
            if i == 0 { sandCrest.move(to: pt) } else { sandCrest.addLine(to: pt) }
        }
        var beach = sandCrest
        for pt in basePts.reversed() { beach.addLine(to: pt) }
        beach.closeSubpath()
        context.fill(beach, with: .linearGradient(
            Gradient(colors: [sandLight.opacity(0.97), sandWarm.opacity(0.92)]),
            startPoint: CGPoint(x: 0, y: edge - 9), endPoint: CGPoint(x: 0, y: edge + 2)
        ))
        context.stroke(sandCrest, with: .color(sandStroke.opacity(0.56)), style: StrokeStyle(lineWidth: 0.85, lineCap: .round))
        context.stroke(sandCrest, with: .color(.white.opacity(0.42)), lineWidth: 0.35)

        // Subtle warm sand sparkles along dune
        for i in 0..<18 {
            let sx = left + 16 + max(1, spanW - 32) * random(i + 101)
            let sy = rimY(at: sx, width: width) - 1.4 - random(i + 123) * 3.0
            dot(in: context, x: sx, y: sy, radius: 0.65, color: sandStroke.opacity(0.42))
        }

        // 2. Sculpted coastal palm trees (stationary curved trunks; ONLY serrated feathered fronds sway)
        let palmSpecs: [(CGFloat, CGFloat, CGFloat)] = width >= 660
            ? [(0.055, 23, 1), (0.118, 17.5, -1), (0.88, 24, -1), (0.94, 18.5, 1)]
            : width >= 340 ? [(0.08, 22, 1), (0.92, 22.5, -1)] : [(0.11, 20, 1)]
        for (idx, spec) in palmSpecs.enumerated() {
            let x = width * spec.0
            let baseY = rimY(at: x, width: width) - 3.6
            drawSculptedPalm(in: context, base: CGPoint(x: x, y: baseY), height: spec.1, lean: spec.2, index: idx)
        }

        // 3. Striped Beach Umbrella + Beach Towel + Colorful Beach Ball (gracefully adapts on narrow bars)
        if width >= 360 {
            let umbrellaX = width * (width >= 660 ? 0.225 : 0.26)
            let umbrellaBaseY = rimY(at: umbrellaX, width: width) - 3.4
            if width >= 460 {
                drawBeachTowel(in: context, center: CGPoint(x: umbrellaX + 16, y: rimY(at: umbrellaX + 16, width: width) - 3.6))
                drawBeachBall(in: context, center: CGPoint(x: umbrellaX + 27, y: rimY(at: umbrellaX + 27, width: width) - 6.8))
            }
            drawBeachUmbrella(in: context, base: CGPoint(x: umbrellaX, y: umbrellaBaseY))
        }

        // 4. Miniature Sandcastle (center beach) + Leaning Pastel Surfboard (right-center)
        if width >= 460 {
            let castleX = width * (width >= 660 ? 0.47 : 0.50)
            drawSandcastle(in: context, base: CGPoint(x: castleX, y: rimY(at: castleX, width: width) - 3.6))
        }
        if width >= 400 {
            let boardX = width * (width >= 660 ? 0.785 : 0.76)
            let boardBaseY = rimY(at: boardX, width: width) - 3.2
            drawSurfboard(in: context, base: CGPoint(x: boardX, y: boardBaseY))
        }

        // 5. Detailed Fan Scallop Shells & Coral Starfish nestled on the sand
        let shellFracs: [CGFloat] = width >= 660 ? [0.36, 0.585, 0.69] : (width >= 460 ? [0.39, 0.64] : [0.52])
        for (idx, frac) in shellFracs.enumerated() {
            let sx = width * frac
            let sy = rimY(at: sx, width: width) - 3.2
            if idx == 1 {
                drawStarfish(in: context, center: CGPoint(x: sx, y: sy), radius: 3.8)
            } else {
                drawScallopShell(in: context, base: CGPoint(x: sx, y: sy + 1.4), scale: idx == 0 ? 1.0 : 0.88,
                                 color: idx == 0 ? shellPink : Color(red: 0.98, green: 0.88, blue: 0.76))
            }
        }

        // 6. Gentle sunlit summer air motes
        for i in 0..<11 {
            let t = drift(i + 17, cycle: 12 + Double(i % 3) * 2)
            let x = 16 + random(i + 36) * (width - 32) + sin(t * 2 * .pi) * 14
            let y = 6 + t * (edge - 15)
            dot(in: context, x: x, y: y, radius: 1.05 + random(i + 8) * 1.15, color: starGold.opacity(0.48 * fade(t)))
        }
    }

    private func drawSculptedPalm(in context: GraphicsContext, base: CGPoint, height: CGFloat, lean: CGFloat, index: Int) {
        // Stationary graceful curved trunk with organic bark texture
        let crown = CGPoint(x: base.x + lean * height * 0.30, y: base.y - height)
        let ctrl = CGPoint(x: base.x - lean * height * 0.05, y: base.y - height * 0.48)
        let baseHalfW: CGFloat = height > 20 ? 2.4 : 1.95
        let topHalfW: CGFloat = 0.9

        var trunk = Path()
        trunk.move(to: CGPoint(x: base.x - baseHalfW, y: base.y + 1.8))
        trunk.addQuadCurve(to: CGPoint(x: crown.x - topHalfW, y: crown.y),
                           control: CGPoint(x: ctrl.x - (baseHalfW + topHalfW) * 0.46, y: ctrl.y))
        trunk.addLine(to: CGPoint(x: crown.x + topHalfW, y: crown.y))
        trunk.addQuadCurve(to: CGPoint(x: base.x + baseHalfW, y: base.y + 1.8),
                           control: CGPoint(x: ctrl.x + (baseHalfW + topHalfW) * 0.46, y: ctrl.y))
        trunk.closeSubpath()
        context.fill(trunk, with: .linearGradient(
            Gradient(colors: [trunkWarm, trunkDeep]),
            startPoint: CGPoint(x: base.x - baseHalfW, y: crown.y), endPoint: CGPoint(x: base.x + baseHalfW, y: base.y)
        ))

        for seg in 1...5 {
            let s = CGFloat(seg) / 6.0
            let omt = 1 - s
            let px = omt * omt * base.x + 2 * omt * s * ctrl.x + s * s * crown.x
            let py = omt * omt * base.y + 2 * omt * s * ctrl.y + s * s * crown.y
            let w = baseHalfW * omt + topHalfW * s
            var ring = Path()
            ring.move(to: CGPoint(x: px - w * 0.9, y: py + 0.3))
            ring.addQuadCurve(to: CGPoint(x: px + w * 0.9, y: py - 0.3), control: CGPoint(x: px, y: py - 0.8))
            context.stroke(ring, with: .color(trunkDeep.opacity(0.60)), lineWidth: 0.75)
        }

        // Only the 6 gracefully arching, drooping palm fronds sway in the breeze / click gust (no vertical antenna)
        let leafSway = sway(at: crown.x, index: index, breezeAmp: 1.4, gustAmp: 11.5)
        let scale = height / 22.0
        // (side: -1 left / +1 right, reachX, tipDropY, archLiftY, color)
        let fronds: [(CGFloat, CGFloat, CGFloat, CGFloat, Color)] = [
            (-1, 14.5, 6.2, 4.5, palmDark),
            ( 1, 14.5, 6.2, 4.5, palmDark),
            (-1, 16.5, 2.2, 7.8, palmMid),
            ( 1, 16.5, 2.2, 7.8, palmMid),
            (-1, 12.2, -1.8, 9.6, palmBright),
            ( 1, 12.2, -1.8, 9.6, palmBright),
        ]
        for (fIdx, f) in fronds.enumerated() {
            let gustDelta = leafSway * (0.48 + CGFloat(fIdx % 3) * 0.16)
            drawDroopingPalmFrond(in: context, origin: crown, side: f.0,
                                  reachX: f.1 * scale, tipDropY: f.2 * scale, archLiftY: f.3 * scale,
                                  gustX: gustDelta, color: f.4)
        }

        // Three neat glossy coconuts nestled under the stationary crown
        dot(in: context, x: crown.x - 1.6, y: crown.y + 1.5, radius: 1.55, color: trunkDeep)
        dot(in: context, x: crown.x + 1.5, y: crown.y + 1.6, radius: 1.55, color: trunkDeep)
        dot(in: context, x: crown.x, y: crown.y + 2.2, radius: 1.45, color: trunkWarm)
        dot(in: context, x: crown.x - 2.0, y: crown.y + 1.1, radius: 0.45, color: sandLight.opacity(0.65))
        dot(in: context, x: crown.x + 1.1, y: crown.y + 1.2, radius: 0.45, color: sandLight.opacity(0.65))
    }

    private func drawDroopingPalmFrond(in context: GraphicsContext, origin: CGPoint, side: CGFloat,
                                       reachX: CGFloat, tipDropY: CGFloat, archLiftY: CGFloat,
                                       gustX: CGFloat, color: Color) {
        let tip = CGPoint(x: origin.x + side * reachX + gustX, y: origin.y + tipDropY + abs(gustX) * 0.16)
        let ctrl = CGPoint(x: origin.x + side * reachX * 0.48 + gustX * 0.45, y: origin.y - archLiftY)

        var blade = Path()
        blade.move(to: origin)
        blade.addQuadCurve(to: tip, control: ctrl)

        // Return along drooping underside with 5 crisp botanical feather-notches
        let notches = 5
        for n in stride(from: notches, through: 1, by: -1) {
            let t = CGFloat(n) / CGFloat(notches + 1)
            let omt = 1 - t
            let sx = omt * omt * origin.x + 2 * omt * t * ctrl.x + t * t * tip.x
            let sy = omt * omt * origin.y + 2 * omt * t * ctrl.y + t * t * tip.y
            let depth = 1.9 + sin(t * .pi) * 2.8
            blade.addLine(to: CGPoint(x: sx + side * 0.5, y: sy + depth))
            blade.addLine(to: CGPoint(x: sx - side * 0.25, y: sy + depth * 0.28))
        }
        blade.closeSubpath()
        context.fill(blade, with: .color(color.opacity(0.95)))

        var rib = Path()
        rib.move(to: origin)
        rib.addQuadCurve(to: tip, control: ctrl)
        context.stroke(rib, with: .color(Color(red: 0.62, green: 0.92, blue: 0.68).opacity(0.68)), lineWidth: 0.7)
    }

    private func drawSandcastle(in context: GraphicsContext, base: CGPoint) {
        let castleLight = Color(red: 0.96, green: 0.85, blue: 0.63)
        let castleShade = Color(red: 0.85, green: 0.70, blue: 0.46)
        let flagWave = now == nil ? 0 : sin(phase * 3.8) * 1.1

        // Main base wall + left & right turrets
        context.fill(Path(roundedRect: CGRect(x: base.x - 8.5, y: base.y - 6.8, width: 17, height: 7.4), cornerRadius: 1.0),
                     with: .linearGradient(Gradient(colors: [castleLight, castleShade]),
                                           startPoint: CGPoint(x: base.x, y: base.y - 7), endPoint: CGPoint(x: base.x, y: base.y)))
        context.fill(Path(roundedRect: CGRect(x: base.x - 9.5, y: base.y - 10.6, width: 4.6, height: 11.2), cornerRadius: 0.8), with: .color(castleLight))
        context.fill(Path(roundedRect: CGRect(x: base.x + 4.9, y: base.y - 10.6, width: 4.6, height: 11.2), cornerRadius: 0.8), with: .color(castleLight))
        // Center keep tower
        context.fill(Path(roundedRect: CGRect(x: base.x - 3.2, y: base.y - 12.6, width: 6.4, height: 13.2), cornerRadius: 0.8), with: .color(castleLight))
        context.stroke(Path(roundedRect: CGRect(x: base.x - 3.2, y: base.y - 12.6, width: 6.4, height: 13.2), cornerRadius: 0.8),
                       with: .color(castleShade.opacity(0.6)), lineWidth: 0.5)

        // Battlement crenellations on top of towers
        for bx in [-9.2, -6.4, -2.9, -0.8, 1.3, 5.2, 8.0] {
            let by: CGFloat = abs(bx) < 3.5 ? base.y - 14.0 : base.y - 11.9
            context.fill(Path(CGRect(x: base.x + bx, y: by, width: 1.6, height: 1.5)), with: .color(castleLight))
        }
        // Cute arched doorway
        var door = Path()
        door.move(to: CGPoint(x: base.x - 1.9, y: base.y + 0.4))
        door.addLine(to: CGPoint(x: base.x - 1.9, y: base.y - 3.0))
        door.addQuadCurve(to: CGPoint(x: base.x + 1.9, y: base.y - 3.0), control: CGPoint(x: base.x, y: base.y - 5.2))
        door.addLine(to: CGPoint(x: base.x + 1.9, y: base.y + 0.4))
        door.closeSubpath()
        context.fill(door, with: .color(trunkWarm.opacity(0.72)))

        // Tiny fluttery coral flag on central tower
        var pole = Path()
        pole.move(to: CGPoint(x: base.x, y: base.y - 13.8))
        pole.addLine(to: CGPoint(x: base.x, y: base.y - 19.2))
        context.stroke(pole, with: .color(castleShade), lineWidth: 0.85)
        var flag = Path()
        flag.move(to: CGPoint(x: base.x, y: base.y - 19.2))
        flag.addLine(to: CGPoint(x: base.x + 5.2, y: base.y - 17.8 + flagWave))
        flag.addLine(to: CGPoint(x: base.x, y: base.y - 16.2))
        flag.closeSubpath()
        context.fill(flag, with: .color(coralRed.opacity(0.95)))
    }

    private func drawBeachUmbrella(in context: GraphicsContext, base: CGPoint) {
        let wobble = sway(at: base.x, index: 9, breezeAmp: 0.4, gustAmp: 6.5)
        let poleTilt: CGFloat = -0.18
        let poleLen: CGFloat = 19.5
        let top = CGPoint(x: base.x + sin(poleTilt) * poleLen, y: base.y - cos(poleTilt) * poleLen)

        // Soft shadow on sand
        ellipse(in: context, at: CGPoint(x: base.x + 2, y: base.y + 0.5), size: CGSize(width: 18, height: 2.8),
                angle: 0, color: sandStroke.opacity(0.32))

        // Stationary tilted umbrella pole
        var pole = Path()
        pole.move(to: CGPoint(x: base.x, y: base.y + 1.0))
        pole.addLine(to: top)
        context.stroke(pole, with: .color(Color(red: 0.78, green: 0.62, blue: 0.44)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))

        // Scalloped 5-panel red & cream striped umbrella canopy (gently quivers in gust)
        var ctx = context
        ctx.translateBy(x: top.x, y: top.y)
        ctx.rotate(by: .radians(Double(poleTilt) + Double(wobble) * 0.014))
        let rx: CGFloat = 13.5
        let ry: CGFloat = 6.2
        let cream = Color(red: 1.0, green: 0.98, blue: 0.94)

        let segments: [(CGFloat, CGFloat, Color)] = [
            (-1.0, -0.58, coralRed),
            (-0.58, -0.20, cream),
            (-0.20, 0.20, coralRed),
            (0.20, 0.58, cream),
            (0.58, 1.0, coralRed),
        ]
        for (a, b, col) in segments {
            var panel = Path()
            panel.move(to: CGPoint(x: 0, y: -1.5))
            panel.addQuadCurve(to: CGPoint(x: a * rx, y: ry), control: CGPoint(x: a * rx * 0.72, y: -0.6))
            panel.addQuadCurve(to: CGPoint(x: b * rx, y: ry), control: CGPoint(x: (a + b) * 0.5 * rx, y: ry - 1.3))
            panel.addQuadCurve(to: CGPoint(x: 0, y: -1.5), control: CGPoint(x: b * rx * 0.72, y: -0.6))
            panel.closeSubpath()
            ctx.fill(panel, with: .color(col.opacity(0.96)))
        }
        // Soft canopy rim outline & top finial knob
        var dome = Path()
        dome.move(to: CGPoint(x: -rx, y: ry))
        dome.addQuadCurve(to: CGPoint(x: 0, y: -1.5), control: CGPoint(x: -rx * 0.72, y: -0.6))
        dome.addQuadCurve(to: CGPoint(x: rx, y: ry), control: CGPoint(x: rx * 0.72, y: -0.6))
        ctx.stroke(dome, with: .color(coralRed.opacity(0.45)), lineWidth: 0.6)
        dot(in: ctx, x: 0, y: -2.3, radius: 1.2, color: cream)
    }

    private func drawBeachTowel(in context: GraphicsContext, center: CGPoint) {
        let rect = CGRect(x: center.x - 9.5, y: center.y - 1.8, width: 19, height: 3.4)
        context.fill(Path(roundedRect: rect, cornerRadius: 1.2), with: .color(skyBlue.opacity(0.88)))
        for s in stride(from: -6.5, through: 6.5, by: 4.3) {
            let stripe = CGRect(x: center.x + s - 0.9, y: center.y - 1.8, width: 1.8, height: 3.4)
            context.fill(Path(stripe), with: .color(.white.opacity(0.88)))
        }
    }

    private func drawBeachBall(in context: GraphicsContext, center: CGPoint) {
        let roll = sway(at: center.x, index: 13, breezeAmp: 0.3, gustAmp: 5.5)
        let r: CGFloat = 3.8
        let c = CGPoint(x: center.x + roll * 0.45, y: center.y)
        let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)

        var ctx = context
        ctx.clip(to: Path(ellipseIn: rect))
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: .radians(Double(roll) * 0.14))
        ctx.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2)), with: .color(.white))
        // 3 colored curved stripes (coral, sunny yellow, sky blue)
        ctx.fill(Path(CGRect(x: -r, y: -r, width: r * 0.72, height: r * 2)), with: .color(coralRed.opacity(0.95)))
        ctx.fill(Path(ellipseIn: CGRect(x: -r * 0.25, y: -r * 1.15, width: r * 0.7, height: r * 2.3)), with: .color(starGold.opacity(0.95)))
        ctx.fill(Path(CGRect(x: r * 0.35, y: -r, width: r * 0.75, height: r * 2)), with: .color(skyBlue.opacity(0.95)))
        dot(in: ctx, x: 0, y: -r * 0.75, radius: 1.1, color: .white)

        context.stroke(Path(ellipseIn: rect), with: .color(sandStroke.opacity(0.45)), lineWidth: 0.55)
    }

    private func drawSurfboard(in context: GraphicsContext, base: CGPoint) {
        var ctx = context
        ctx.translateBy(x: base.x, y: base.y)
        ctx.rotate(by: .radians(0.20))
        var board = Path()
        board.move(to: CGPoint(x: 0, y: -17.5))
        board.addQuadCurve(to: CGPoint(x: 3.1, y: -5.5), control: CGPoint(x: 3.6, y: -12.5))
        board.addLine(to: CGPoint(x: 2.3, y: 1.5))
        board.addLine(to: CGPoint(x: -2.3, y: 1.5))
        board.addLine(to: CGPoint(x: -3.1, y: -5.5))
        board.addQuadCurve(to: CGPoint(x: 0, y: -17.5), control: CGPoint(x: -3.6, y: -12.5))
        board.closeSubpath()
        ctx.fill(board, with: .linearGradient(
            Gradient(colors: [aquaBoard, Color(red: 0.16, green: 0.62, blue: 0.68)]),
            startPoint: CGPoint(x: 0, y: -17.5), endPoint: CGPoint(x: 0, y: 1.5)
        ))
        // Crisp vertical white racing stripe + coral accent band
        var stripe = Path()
        stripe.move(to: CGPoint(x: 0, y: -16.8))
        stripe.addLine(to: CGPoint(x: 0, y: 1.2))
        ctx.stroke(stripe, with: .color(.white.opacity(0.92)), lineWidth: 1.3)
        ctx.fill(Path(CGRect(x: -2.8, y: -10.2, width: 5.6, height: 1.8)), with: .color(coralRed.opacity(0.92)))
        ctx.stroke(board, with: .color(.white.opacity(0.5)), lineWidth: 0.5)
    }

    private func drawScallopShell(in context: GraphicsContext, base: CGPoint, scale: CGFloat, color: Color) {
        var ctx = context
        ctx.translateBy(x: base.x, y: base.y)
        ctx.scaleBy(x: scale, y: scale)
        var shell = Path()
        shell.move(to: CGPoint(x: -1.4, y: 0))
        shell.addLine(to: CGPoint(x: -4.2, y: -2.4))
        shell.addQuadCurve(to: CGPoint(x: 0, y: -4.8), control: CGPoint(x: -2.8, y: -5.0))
        shell.addQuadCurve(to: CGPoint(x: 4.2, y: -2.4), control: CGPoint(x: 2.8, y: -5.0))
        shell.addLine(to: CGPoint(x: 1.4, y: 0))
        shell.closeSubpath()
        ctx.fill(shell, with: .color(color.opacity(0.94)))
        var ribs = Path()
        for rx in [-2.2, 0.0, 2.2] {
            ribs.move(to: CGPoint(x: 0, y: -0.4))
            ribs.addLine(to: CGPoint(x: rx, y: -4.0))
        }
        ctx.stroke(ribs, with: .color(.white.opacity(0.55)), lineWidth: 0.5)
    }

    private func drawStarfish(in context: GraphicsContext, center: CGPoint, radius: CGFloat) {
        drawStar(in: context, center: center, outerR: radius, innerR: radius * 0.45, color: coralRed.opacity(0.88))
        dot(in: context, x: center.x, y: center.y, radius: 0.75, color: sandLight.opacity(0.8))
    }

    // MARK: - Autumn: Refined Japanese Maple Grove + Fallen Leaf Carpet + Ginkgo, Acorns & Warm Garden Lantern

    private func drawAutumnMaples(in context: GraphicsContext, width: CGFloat) {
        // 1. Warm undulating fallen-leaf rim carpet along the top edge — smoothly tapers to 0px at both curved corners
        let left: CGFloat = 10
        let right = width - left
        let spanW = right - left
        var bedCrest = Path()
        var bedBase: [CGPoint] = []
        let steps = adaptiveSteps(for: spanW)
        let taperSpan = adaptiveTaperSpan(for: spanW, preferred: 36)
        for i in 0...steps {
            let x = left + spanW * CGFloat(i) / CGFloat(steps)
            let y = rimY(at: x, width: width)
            let taper = edgeTaper(at: x, left: left, right: right, span: taperSpan)
            bedBase.append(CGPoint(x: x, y: y + 0.8 * taper))
            let hRaw = (4.2 + 1.5 * sin(x * 0.036) + 0.9 * cos(x * 0.088)) * taper
            let dip = 3.5 * max(0, windEnvelope(at: x, duration: 2.0, radius: 85)) * taper
            let h = taper > 0.001 ? max(0.25 * taper, hRaw - dip) : 0
            let pt = CGPoint(x: x, y: y - h)
            if i == 0 { bedCrest.move(to: pt) } else { bedCrest.addLine(to: pt) }
        }
        var bed = bedCrest
        for pt in bedBase.reversed() { bed.addLine(to: pt) }
        bed.closeSubpath()
        context.fill(bed, with: .linearGradient(
            Gradient(colors: [autumnBedLight.opacity(0.86), autumnBedWarm.opacity(0.82)]),
            startPoint: CGPoint(x: 0, y: edge - 7), endPoint: CGPoint(x: 0, y: edge + 2)
        ))
        context.stroke(bedCrest, with: .color(mapleOrange.opacity(0.40)), lineWidth: 0.75)

        // 2. Refined Japanese Maple trees (stationary dark-mahogany trunks & twigs; ONLY foliage sways)
        let trees: [(CGFloat, CGFloat, CGFloat)] = width >= 660
            ? [(0.062, 23.5, 1), (0.15, 18.5, -1), (0.855, 24.5, -1), (0.938, 19, 1)]
            : width >= 340 ? [(0.09, 22, 1), (0.91, 22.5, -1)] : [(0.12, 20, 1)]

        for (idx, spec) in trees.enumerated() {
            let x = width * spec.0
            let baseY = rimY(at: x, width: width) - 2.4
            let h = spec.1
            let lean = spec.2

            // Stationary flared curved trunk + graceful tiered limbs & twigs
            let mid = CGPoint(x: x + lean * h * 0.14, y: baseY - h * 0.45)
            let upper = CGPoint(x: x + lean * h * 0.04, y: baseY - h * 0.78)
            var trunk = Path()
            trunk.move(to: CGPoint(x: x - 2.3, y: baseY + 1.4))
            trunk.addQuadCurve(to: CGPoint(x: mid.x - 0.95, y: mid.y), control: CGPoint(x: x + lean * 1.8 - 1.3, y: baseY - h * 0.22))
            trunk.addLine(to: CGPoint(x: mid.x + 0.95, y: mid.y))
            trunk.addQuadCurve(to: CGPoint(x: x + 2.3, y: baseY + 1.4), control: CGPoint(x: x + lean * 1.8 + 1.3, y: baseY - h * 0.22))
            trunk.closeSubpath()
            context.fill(trunk, with: .linearGradient(
                Gradient(colors: [barkBrown, barkDark]),
                startPoint: CGPoint(x: x - 2, y: mid.y), endPoint: CGPoint(x: x + 2, y: baseY)
            ))

            let leftLimb = CGPoint(x: mid.x - h * 0.54, y: mid.y - h * 0.16)
            let rightLimb = CGPoint(x: mid.x + h * 0.52, y: mid.y - h * 0.13)
            let topLeft = CGPoint(x: upper.x - h * 0.34, y: upper.y - h * 0.12)
            let topRight = CGPoint(x: upper.x + h * 0.36, y: upper.y - h * 0.10)

            var limbs = Path()
            limbs.move(to: mid); limbs.addQuadCurve(to: upper, control: CGPoint(x: mid.x - lean * 2.2, y: (mid.y + upper.y) * 0.5))
            limbs.move(to: mid); limbs.addQuadCurve(to: leftLimb, control: CGPoint(x: mid.x - h * 0.26, y: mid.y - h * 0.18))
            limbs.move(to: mid); limbs.addQuadCurve(to: rightLimb, control: CGPoint(x: mid.x + h * 0.24, y: mid.y - h * 0.15))
            limbs.move(to: upper); limbs.addLine(to: topLeft)
            limbs.move(to: upper); limbs.addLine(to: topRight)
            context.stroke(limbs, with: .color(barkDark.opacity(0.92)), style: StrokeStyle(lineWidth: 1.15, lineCap: .round))

            // Only the layered foliage pads & individual maple leaves sway in the breeze / click gust
            let leafSway = sway(at: x, index: idx, breezeAmp: 1.05, gustAmp: 10.5)
            let pads: [(CGPoint, CGFloat, Int)] = [
                (leftLimb, 0.78, 6),
                (rightLimb, 0.76, 6),
                (topLeft, 0.72, 5),
                (topRight, 0.72, 5),
                (CGPoint(x: upper.x, y: upper.y - h * 0.16), 0.84, 7),
            ]
            // Subtle warm inner foliage depth shadow behind crisp leaf clusters
            for (pIdx, pad) in pads.enumerated() {
                let shift = leafSway * (0.45 + CGFloat(pIdx % 2) * 0.2)
                ellipse(in: context, at: CGPoint(x: pad.0.x + shift, y: pad.0.y + 0.6),
                        size: CGSize(width: h * 0.58 * pad.1, height: h * 0.24 * pad.1),
                        angle: 0, color: mapleBurgundy.opacity(0.32))
            }
            for (pIdx, pad) in pads.enumerated() {
                let (center, padScale, leafCount) = pad
                for k in 0..<leafCount {
                    let frac = CGFloat(k) / CGFloat(max(1, leafCount - 1)) - 0.5
                    let gustShift = leafSway * (0.48 + random(idx * 17 + pIdx * 5 + k) * 0.52)
                    let ox = frac * (h * 0.58) * padScale + (random(idx * 31 + pIdx * 13 + k) - 0.5) * 3.0 + gustShift
                    let oy = -abs(frac) * 2.2 + (random(idx * 19 + pIdx * 7 + k + 3) - 0.5) * 3.4 - abs(gustShift) * 0.10
                    let leafScale = (0.58 + random(idx * 23 + k * 5 + pIdx) * 0.34) * padScale
                    let leafAngle = Double(frac * 1.45) + Double(gustShift) * 0.08 + Double(random(k + pIdx * 11) - 0.5) * 0.45
                    let col: Color
                    if oy > 1.0 { col = mapleBurgundy }
                    else if (k + pIdx) % 4 == 0 { col = mapleCrimson }
                    else if (k + pIdx) % 4 == 1 { col = mapleOrange }
                    else if (k + pIdx) % 4 == 2 { col = mapleCrimson }
                    else { col = mapleGold }
                    mapleLeaf(in: context, at: CGPoint(x: center.x + ox, y: center.y + oy),
                              scale: leafScale, angle: leafAngle, color: col.opacity(0.95))
                }
            }
        }

        // 3. Charming Autumn Garden Accents (gracefully adapts on narrow bars)
        if width >= 460 {
            let benchX = width * (width >= 660 ? 0.46 : 0.49)
            drawAutumnBench(in: context, base: CGPoint(x: benchX, y: rimY(at: benchX, width: width) - 2.4))
        }
        if width >= 360 {
            let lanternX = width * (width >= 660 ? 0.77 : 0.74)
            drawAutumnLantern(in: context, base: CGPoint(x: lanternX, y: rimY(at: lanternX, width: width) - 2.6))
        }
        if width >= 440 {
            let mushroomX = width * (width >= 660 ? 0.205 : 0.23)
            drawAutumnMushrooms(in: context, base: CGPoint(x: mushroomX, y: rimY(at: mushroomX, width: width) - 3.0))
        }

        let acornFracs: [CGFloat] = width >= 660 ? [0.25, 0.66] : (width >= 440 ? [0.29, 0.64] : [])
        for (idx, frac) in acornFracs.enumerated() {
            let ax = width * frac
            drawAcorn(in: context, center: CGPoint(x: ax, y: rimY(at: ax, width: width) - 4.0),
                      angle: idx.isMultiple(of: 2) ? -0.35 : 0.42)
        }

        // 4. Rich carpet of crisp maple & golden ginkgo leaves resting along the rim (capped for ultra-wide displays)
        let groundCount = min(44, max(10, Int(width / 36)))
        let innerLeafSpan = max(1, spanW - 28)
        for i in 0..<groundCount {
            let x = left + 14 + innerLeafSpan * (CGFloat(i) + random(i + 5) * 0.6) / CGFloat(groundCount)
            let bend = sway(at: x, index: i, breezeAmp: 0.7, gustAmp: 14)
            let y = rimY(at: x, width: width) - 2.6 - random(i + 21) * 3.2
            let angle = Double(random(i + 25) * 2.4 - 1.2) + Double(bend) * 0.08
            if i % 4 == 3 {
                ginkgoLeaf(in: context, at: CGPoint(x: x + bend, y: y), scale: 0.80 + random(i + 9) * 0.28,
                           angle: angle, color: ginkgoGold.opacity(0.94))
            } else {
                let col = i % 3 == 0 ? mapleCrimson : (i % 3 == 1 ? mapleOrange : mapleGold)
                mapleLeaf(in: context, at: CGPoint(x: x + bend, y: y), scale: 0.72 + random(i + 4) * 0.34,
                          angle: angle, color: col.opacity(0.94))
            }
        }

        // 5. Swirling falling maple & golden ginkgo leaves drifting smoothly down
        for i in 0..<18 {
            let t = drift(i + 43, cycle: 9.2 + Double(i % 4) * 1.8)
            let rawX = 14 + random(i + 12) * (width - 28) + sin(t * 2.4 * .pi + Double(i)) * 20 + t * 16
            let x = rawX.truncatingRemainder(dividingBy: max(1, width))
            let y = 4 + t * (edge - 8)
            let alpha = 0.90 * fade(t)
            if i % 4 == 0 {
                ginkgoLeaf(in: context, at: CGPoint(x: x, y: y), scale: 0.72 + random(i + 61) * 0.28,
                           angle: t * 6.0 + Double(i), color: ginkgoGold.opacity(alpha))
            } else {
                let col = i % 3 == 0 ? mapleCrimson : (i % 3 == 1 ? mapleOrange : mapleGold)
                mapleLeaf(in: context, at: CGPoint(x: x, y: y), scale: 0.64 + random(i + 61) * 0.32,
                          angle: t * 6.5 + Double(i), color: col.opacity(alpha))
            }
        }
    }

    private func drawAutumnBench(in context: GraphicsContext, base: CGPoint) {
        let woodLight = Color(red: 0.72, green: 0.46, blue: 0.26)
        let woodDark = Color(red: 0.50, green: 0.30, blue: 0.17)
        let iron = Color(red: 0.26, green: 0.25, blue: 0.28)
        // Wrought-iron legs & backrest uprights
        for lx in [-8.2, 8.2] {
            var leg = Path()
            leg.move(to: CGPoint(x: base.x + lx, y: base.y + 0.6))
            leg.addLine(to: CGPoint(x: base.x + lx, y: base.y - 10.6))
            context.stroke(leg, with: .color(iron), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))
        }
        // Two wooden backrest slats + seat plank
        context.fill(Path(roundedRect: CGRect(x: base.x - 10.2, y: base.y - 10.4, width: 20.4, height: 2.0), cornerRadius: 0.7), with: .color(woodLight))
        context.fill(Path(roundedRect: CGRect(x: base.x - 10.2, y: base.y - 7.6, width: 20.4, height: 2.0), cornerRadius: 0.7), with: .color(woodDark))
        context.fill(Path(roundedRect: CGRect(x: base.x - 11.0, y: base.y - 4.4, width: 22.0, height: 2.3), cornerRadius: 0.8), with: .color(woodLight))
        // Tiny red maple leaf resting on the bench seat
        mapleLeaf(in: context, at: CGPoint(x: base.x + 4.4, y: base.y - 5.2), scale: 0.48, angle: -0.3, color: mapleCrimson)
    }

    private func drawAutumnMushrooms(in context: GraphicsContext, base: CGPoint) {
        let cream = Color(red: 0.96, green: 0.91, blue: 0.82)
        for (dx, s, col) in [(-2.6, 1.0, mapleCrimson), (2.4, 0.76, mapleOrange)] as [(CGFloat, CGFloat, Color)] {
            let x = base.x + dx
            context.fill(Path(roundedRect: CGRect(x: x - 1.2 * s, y: base.y - 4.4 * s, width: 2.4 * s, height: 4.8 * s), cornerRadius: 0.8), with: .color(cream))
            var cap = Path()
            cap.move(to: CGPoint(x: x - 3.6 * s, y: base.y - 4.0 * s))
            cap.addQuadCurve(to: CGPoint(x: x + 3.6 * s, y: base.y - 4.0 * s), control: CGPoint(x: x, y: base.y - 9.2 * s))
            cap.closeSubpath()
            context.fill(cap, with: .color(col.opacity(0.94)))
            dot(in: context, x: x - 1.0 * s, y: base.y - 5.4 * s, radius: 0.55 * s, color: cream.opacity(0.9))
            dot(in: context, x: x + 1.2 * s, y: base.y - 5.0 * s, radius: 0.45 * s, color: cream.opacity(0.9))
        }
    }

    private func drawAutumnLantern(in context: GraphicsContext, base: CGPoint) {
        let stone = Color(red: 0.56, green: 0.53, blue: 0.50)
        let stoneDark = Color(red: 0.42, green: 0.39, blue: 0.37)
        let glow = now == nil ? 0.85 : 0.76 + 0.24 * sin(phase * 2.8)

        // Base pedestal & pillar
        context.fill(Path(roundedRect: CGRect(x: base.x - 4.4, y: base.y - 2.0, width: 8.8, height: 2.6), cornerRadius: 0.9), with: .color(stoneDark))
        context.fill(Path(roundedRect: CGRect(x: base.x - 1.6, y: base.y - 7.8, width: 3.2, height: 6.0), cornerRadius: 0.6), with: .color(stone))
        // Firebox platform
        context.fill(Path(roundedRect: CGRect(x: base.x - 4.0, y: base.y - 9.0, width: 8.0, height: 1.6), cornerRadius: 0.6), with: .color(stoneDark))
        // Soft warm glowing amber paper window
        let windowCenter = CGPoint(x: base.x, y: base.y - 11.4)
        context.fill(Path(ellipseIn: CGRect(x: windowCenter.x - 6.5, y: windowCenter.y - 6.5, width: 13, height: 13)),
                     with: .radialGradient(Gradient(colors: [starGold.opacity(0.42 * glow), .clear]),
                                           center: windowCenter, startRadius: 1, endRadius: 6.5))
        context.fill(Path(roundedRect: CGRect(x: base.x - 2.8, y: base.y - 13.8, width: 5.6, height: 4.8), cornerRadius: 0.8),
                     with: .color(Color(red: 1.0, green: 0.88, blue: 0.52).opacity(0.95 * glow)))
        context.stroke(Path(roundedRect: CGRect(x: base.x - 2.8, y: base.y - 13.8, width: 5.6, height: 4.8), cornerRadius: 0.8),
                       with: .color(stoneDark.opacity(0.85)), lineWidth: 0.8)
        // Curved Japanese stone roof + finial
        var roof = Path()
        roof.move(to: CGPoint(x: base.x - 6.2, y: base.y - 13.6))
        roof.addQuadCurve(to: CGPoint(x: base.x, y: base.y - 17.6), control: CGPoint(x: base.x - 2.4, y: base.y - 14.8))
        roof.addQuadCurve(to: CGPoint(x: base.x + 6.2, y: base.y - 13.6), control: CGPoint(x: base.x + 2.4, y: base.y - 14.8))
        roof.closeSubpath()
        context.fill(roof, with: .color(stone))
        context.stroke(roof, with: .color(stoneDark.opacity(0.55)), lineWidth: 0.5)
        dot(in: context, x: base.x, y: base.y - 18.2, radius: 1.05, color: stoneDark)
        // Tiny fallen maple leaf perched on lantern roof
        mapleLeaf(in: context, at: CGPoint(x: base.x + 2.6, y: base.y - 15.2), scale: 0.44, angle: 0.4, color: mapleCrimson)
    }

    private func drawAcorn(in context: GraphicsContext, center: CGPoint, angle: Double) {
        var ctx = context
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: .radians(angle))
        // Nut body
        ctx.fill(Path(ellipseIn: CGRect(x: -2.0, y: -1.4, width: 4.0, height: 4.4)),
                 with: .color(Color(red: 0.67, green: 0.42, blue: 0.21)))
        // Textured dark acorn cap + stem
        var cap = Path()
        cap.move(to: CGPoint(x: -2.4, y: -0.6))
        cap.addQuadCurve(to: CGPoint(x: 2.4, y: -0.6), control: CGPoint(x: 0, y: -3.2))
        cap.closeSubpath()
        ctx.fill(cap, with: .color(barkDark))
        var stem = Path()
        stem.move(to: CGPoint(x: 0, y: -2.1))
        stem.addLine(to: CGPoint(x: 0.3, y: -3.5))
        ctx.stroke(stem, with: .color(barkDark), style: StrokeStyle(lineWidth: 0.85, lineCap: .round))
    }

    private func ginkgoLeaf(in context: GraphicsContext, at point: CGPoint, scale: CGFloat, angle: Double, color: Color) {
        var ctx = context
        ctx.translateBy(x: point.x, y: point.y)
        ctx.rotate(by: .radians(angle))
        ctx.scaleBy(x: scale, y: scale)
        var fan = Path()
        fan.move(to: CGPoint(x: 0, y: 2.4))
        fan.addLine(to: CGPoint(x: -4.2, y: -1.6))
        fan.addQuadCurve(to: CGPoint(x: -0.3, y: -3.5), control: CGPoint(x: -2.6, y: -4.2))
        fan.addLine(to: CGPoint(x: 0, y: -2.2))
        fan.addLine(to: CGPoint(x: 0.3, y: -3.5))
        fan.addQuadCurve(to: CGPoint(x: 4.2, y: -1.6), control: CGPoint(x: 2.6, y: -4.2))
        fan.closeSubpath()
        ctx.fill(fan, with: .color(color))
        var petiole = Path()
        petiole.move(to: CGPoint(x: 0, y: 2.3))
        petiole.addLine(to: CGPoint(x: 0, y: 4.5))
        ctx.stroke(petiole, with: .color(barkBrown.opacity(0.75)), lineWidth: 0.65)
    }

    // MARK: - Interactive Opposite-Direction Wind Gust Particles

    private func drawGust(in context: GraphicsContext, width: CGFloat, origin: CGFloat, duration: Double) {
        let count = season == .winter ? 24 : 22
        let p = gustAge / duration
        for i in 0..<count {
            let dir: CGFloat = i.isMultiple(of: 2) ? 1 : -1
            let travel = 8 + (28 + random(i + 11) * 78) * (1 - exp(-gustAge * 2.8))
            let x = origin + dir * travel
            guard x > 2, x < width - 2 else { continue }
            let lift = (12 + random(i + 15) * 34) * sin(p * .pi)
            let y = rimY(at: x, width: width) - 5 - lift
            let opacity = (1 - p) * min(1, gustAge * 14)

            switch season {
            case .winter:
                if i % 4 == 0 {
                    drawSnowflakeCrystal(in: context, center: CGPoint(x: x, y: y), radius: 3.4, angle: p * Double(dir) * 5,
                                         color: snowBlue.opacity(opacity * 0.92))
                } else {
                    dot(in: context, x: x, y: y, radius: 1.2 + random(i + 8) * 1.4, color: Color.white.opacity(opacity * 0.95))
                    dot(in: context, x: x, y: y, radius: 1.9 + random(i + 8) * 1.4, color: snowBlue.opacity(opacity * 0.45))
                }
            case .spring:
                let col = i % 3 == 0 ? sakuraPink : (i % 3 == 1 ? jasmineYellow : daisyWhite)
                ellipse(in: context, at: CGPoint(x: x, y: y), size: CGSize(width: 3.2, height: 5.8),
                        angle: p * Double(dir) * 7 + Double(i), color: col.opacity(opacity * 0.92))
            case .summer:
                if i % 3 == 0 {
                    dot(in: context, x: x, y: y, radius: 2.0, color: starGold.opacity(opacity * 0.85))
                } else {
                    ellipse(in: context, at: CGPoint(x: x, y: y), size: CGSize(width: 3.2, height: 7.0),
                            angle: p * Double(dir) * 6 + Double(i), color: (i.isMultiple(of: 2) ? palmMid : palmBright).opacity(opacity * 0.88))
                }
            case .autumn:
                let col = i % 3 == 0 ? mapleCrimson : (i % 3 == 1 ? mapleOrange : mapleGold)
                mapleLeaf(in: context, at: CGPoint(x: x, y: y), scale: 0.78 + random(i + 29) * 0.32,
                          angle: p * Double(dir) * 7.5 + Double(i), color: col.opacity(opacity * 0.95))
            case .off, .auto:
                break
            }
        }
    }

    // MARK: - Primitives

    private func drift(_ index: Int, cycle: Double) -> CGFloat {
        (phase / cycle + random(index)).truncatingRemainder(dividingBy: 1)
    }

    private func fade(_ fraction: CGFloat) -> Double { sin(fraction * .pi) }

    private func dot(in context: GraphicsContext, x: CGFloat, y: CGFloat, radius: CGFloat, color: Color) {
        let frame = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
        context.fill(Path(ellipseIn: frame), with: .color(color))
    }

    private func ellipse(in context: GraphicsContext, at point: CGPoint, size: CGSize, angle: Double, color: Color) {
        var drawing = context
        drawing.translateBy(x: point.x, y: point.y)
        drawing.rotate(by: .radians(angle))
        drawing.fill(Path(ellipseIn: CGRect(x: -size.width / 2, y: -size.height / 2,
                                           width: size.width, height: size.height)), with: .color(color))
    }

    private static let mapleOutline = Path { path in
        path.addLines([CGPoint(x: 0, y: -5.5), CGPoint(x: 1.5, y: -2.2), CGPoint(x: 4.3, y: -3.2),
                       CGPoint(x: 3.3, y: -0.9), CGPoint(x: 5.5, y: -0.1), CGPoint(x: 2.3, y: 1.9),
                       CGPoint(x: 0.55, y: 2.0), CGPoint(x: 0.65, y: 4.4), CGPoint(x: 0, y: 4.6),
                       CGPoint(x: -0.55, y: 2.0), CGPoint(x: -2.3, y: 1.8), CGPoint(x: -5.4, y: -0.4),
                       CGPoint(x: -3.3, y: -1.0), CGPoint(x: -4.1, y: -3.2), CGPoint(x: -1.4, y: -2.1)])
        path.closeSubpath()
    }

    private func mapleLeaf(in context: GraphicsContext, at point: CGPoint, scale: CGFloat, angle: Double, color: Color) {
        var drawing = context
        drawing.translateBy(x: point.x, y: point.y)
        drawing.rotate(by: .radians(angle))
        drawing.scaleBy(x: scale, y: scale)
        drawing.fill(Self.mapleOutline, with: .color(color))
        var vein = Path()
        vein.move(to: CGPoint(x: 0, y: 3.2))
        vein.addLine(to: CGPoint(x: 0, y: -3.2))
        drawing.stroke(vein, with: .color(.white.opacity(0.42)), lineWidth: 0.55)
    }
}
