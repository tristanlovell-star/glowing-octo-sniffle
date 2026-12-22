import SwiftUI

/// Slow moving line art behind everything: a scrolling grid, turning wireframe
/// solids or drifting waves. Drawn faintly, in the backdrop's own colours, so
/// the note bars and words always stand out in front of it.
struct MotionBackdrop: View {
    enum Scene: Int, CaseIterable { case grid, solids, waves }

    let scene: Scene

    private static let cyan = Color(red: 0.35, green: 0.85, blue: 1.0)
    private static let pink = Color(red: 1.0, green: 0.4, blue: 0.75)
    private static let violet = Color(red: 0.65, green: 0.5, blue: 1.0)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                switch scene {
                case .grid: Self.grid(&context, size, t)
                case .solids: Self.solids(&context, size, t)
                case .waves: Self.waves(&context, size, t)
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// Picks a scene from a song's name, so a song always looks the same.
    static func scene(for key: String) -> Scene {
        let sum = key.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 9973 }
        return Scene.allCases[sum % Scene.allCases.count]
    }

    // MARK: - A floor grid rolling towards the viewer under a low sun

    private static func grid(_ context: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let w = size.width, h = size.height
        let horizon = h * 0.56
        let centre = CGPoint(x: w / 2, y: horizon)

        let sun = CGRect(x: w / 2 - 210, y: horizon - 300, width: 420, height: 420)
        var sky = context
        sky.clip(to: Path(CGRect(x: 0, y: 0, width: w, height: horizon)))
        sky.fill(Path(ellipseIn: sun), with: .linearGradient(
            Gradient(colors: [pink.opacity(0.30), Color.orange.opacity(0.18)]),
            startPoint: CGPoint(x: w / 2, y: sun.minY), endPoint: CGPoint(x: w / 2, y: horizon)))

        var lines = Path()
        for i in -14...14 {
            lines.move(to: centre)
            lines.addLine(to: CGPoint(x: w / 2 + CGFloat(i) * w / 9, y: h))
        }
        let phase = (t * 0.22).truncatingRemainder(dividingBy: 1)
        for k in 0..<12 {
            let depth = (Double(k) + phase) / 12
            let y = horizon + (h - horizon) * CGFloat(pow(depth, 2.4))
            lines.move(to: CGPoint(x: 0, y: y))
            lines.addLine(to: CGPoint(x: w, y: y))
        }
        lines.move(to: CGPoint(x: 0, y: horizon))
        lines.addLine(to: CGPoint(x: w, y: horizon))
        context.stroke(lines, with: .linearGradient(
            Gradient(colors: [violet.opacity(0.10), cyan.opacity(0.30)]),
            startPoint: CGPoint(x: 0, y: horizon), endPoint: CGPoint(x: 0, y: h)), lineWidth: 2)
    }

    // MARK: - Wireframe solids turning slowly in space

    private struct Solid {
        let points: [(x: Double, y: Double, z: Double)]
        let edges: [(Int, Int)]

        /// Joins every pair of corners that are the shortest distance apart.
        init(_ points: [(x: Double, y: Double, z: Double)]) {
            self.points = points
            var pairs: [(Int, Int, Double)] = []
            for a in points.indices {
                for b in points.indices where b > a {
                    let dx = points[a].x - points[b].x, dy = points[a].y - points[b].y, dz = points[a].z - points[b].z
                    pairs.append((a, b, dx * dx + dy * dy + dz * dz))
                }
            }
            let shortest = pairs.map(\.2).min() ?? 0
            edges = pairs.filter { $0.2 < shortest * 1.01 }.map { ($0.0, $0.1) }
        }
    }

    private typealias Corner = (x: Double, y: Double, z: Double)

    private static let cube: Solid = {
        var points: [Corner] = []
        for x in [-1.0, 1.0] {
            for y in [-1.0, 1.0] {
                for z in [-1.0, 1.0] { points.append((x: x, y: y, z: z)) }
            }
        }
        return Solid(points)
    }()

    private static let octahedron: Solid = {
        let r = 1.4
        let points: [Corner] = [(x: r, y: 0.0, z: 0.0), (x: -r, y: 0.0, z: 0.0), (x: 0.0, y: r, z: 0.0),
                                (x: 0.0, y: -r, z: 0.0), (x: 0.0, y: 0.0, z: r), (x: 0.0, y: 0.0, z: -r)]
        return Solid(points)
    }()

    private static let icosahedron: Solid = {
        let p = 1.618
        var points: [(x: Double, y: Double, z: Double)] = []
        for a in [-1.0, 1.0] {
            for b in [-p, p] {
                points.append((x: 0.0, y: a, z: b))
                points.append((x: a, y: b, z: 0.0))
                points.append((x: b, y: 0.0, z: a))
            }
        }
        return Solid(points.map { (x: $0.x * 0.85, y: $0.y * 0.85, z: $0.z * 0.85) })
    }()

    private static func draw(_ solid: Solid, at centre: CGPoint, scale: Double, turn: Double, tilt: Double,
                             color: Color, in context: inout GraphicsContext) {
        let (st, ct, sl, cl) = (sin(turn), cos(turn), sin(tilt), cos(tilt))
        let flat: [CGPoint] = solid.points.map { p in
            // Turn about the upright axis, then tip towards the viewer.
            let x = p.x * ct + p.z * st
            let z1 = -p.x * st + p.z * ct
            let y = p.y * cl - z1 * sl
            let z = p.y * sl + z1 * cl
            let near = 5 / (5 + z)
            return CGPoint(x: centre.x + CGFloat(x * near * scale), y: centre.y + CGFloat(y * near * scale))
        }
        var path = Path()
        for (a, b) in solid.edges {
            path.move(to: flat[a])
            path.addLine(to: flat[b])
        }
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }

    private static func solids(_ context: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let w = Double(size.width), h = Double(size.height)
        func place(_ x: Double, _ y: Double, _ speed: Double) -> CGPoint {
            CGPoint(x: w * x + sin(t * speed) * 40, y: h * y + cos(t * speed * 0.8) * 30)
        }
        draw(icosahedron, at: place(0.16, 0.30, 0.11), scale: 150, turn: t * 0.21, tilt: 0.5 + sin(t * 0.13) * 0.3,
             color: cyan.opacity(0.30), in: &context)
        draw(cube, at: place(0.86, 0.26, 0.09), scale: 120, turn: -t * 0.17, tilt: 0.6 + cos(t * 0.11) * 0.3,
             color: pink.opacity(0.28), in: &context)
        draw(octahedron, at: place(0.80, 0.78, 0.13), scale: 130, turn: t * 0.25, tilt: 0.3 + sin(t * 0.17) * 0.4,
             color: violet.opacity(0.30), in: &context)
        draw(cube, at: place(0.12, 0.80, 0.10), scale: 90, turn: t * 0.19, tilt: 0.9 + sin(t * 0.09) * 0.3,
             color: cyan.opacity(0.22), in: &context)
    }

    // MARK: - Ribbons of waves, with a few slow rings

    private static func waves(_ context: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let w = Double(size.width), h = Double(size.height)
        let colors = [cyan, violet, pink]
        for j in 0..<6 {
            let base = h * (0.16 + 0.14 * Double(j))
            let swell = 26 + 10 * sin(t * 0.2 + Double(j))
            var path = Path()
            var x = 0.0
            while x <= w + 24 {
                let y = base + sin(x / w * 2 * .pi * (1.2 + 0.25 * Double(j)) + t * (0.25 + 0.04 * Double(j)) + Double(j) * 1.7) * swell
                    + sin(x / w * 2 * .pi * 3.1 - t * 0.18 + Double(j)) * swell * 0.3
                if x == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                x += 24
            }
            context.stroke(path, with: .color(colors[j % 3].opacity(0.20)), lineWidth: 2)
        }
        for k in 0..<3 {
            let grow = (t * 0.05 + Double(k) / 3).truncatingRemainder(dividingBy: 1)
            let radius = 80 + grow * 520
            let centre = CGPoint(x: w * (k == 1 ? 0.84 : 0.14), y: h * (k == 2 ? 0.78 : 0.24))
            let ring = Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
            context.stroke(ring, with: .color(colors[k].opacity(0.22 * (1 - grow))), lineWidth: 2)
        }
    }
}
