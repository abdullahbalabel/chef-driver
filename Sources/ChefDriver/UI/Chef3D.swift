import AppKit
import SceneKit

/// How Chef stands at one moment. Angles in degrees; `lift` is 0 on the screen's surface and 1 at the top of a jump.
/// The numbers match windows/ChefDriver/Chef3D.cs, so he moves the same on both systems.
struct ChefPose: Equatable {
    var yaw = -20.0, pitch = 7.0, roll = 0.0, lift = 0.0, squash = 0.0, lookX = 0.0, lookY = 0.0
    /// Turned a little to the side, so he never looks like a flat picture.
    static let rest = ChefPose()
}

/// The path and posture of one trip: Chef rises towards the viewer, banks into the turn and comes down on the point.
struct ChefFlight {
    var from: CGPoint
    var to: CGPoint

    /// `t` runs from 0 to 1.
    func at(_ t: Double) -> (point: CGPoint, pose: ChefPose) {
        let t = min(max(t, 0), 1)
        let dx = Double(to.x - from.x), dy = Double(to.y - from.y), distance = hypot(dx, dy)
        guard distance >= 1 else { return (to, .rest) }
        let k = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
        let speed = sin(.pi * t)
        let unitX = dx / distance, unitY = dy / distance
        let arc = sin(.pi * k) * min(distance * 0.1, 70) * (dx >= 0 ? -1 : 1)
        let strength = min(1, distance / 350)
        let pose = ChefPose(
            yaw: ChefPose.rest.yaw * (1 - speed) + unitX * 52 * speed * strength,
            pitch: ChefPose.rest.pitch * (1 - speed) + (unitY * 38 + 10 * cos(.pi * t)) * speed * strength,
            roll: -unitX * 24 * sin(2 * .pi * min(1, t * 1.05)) * strength,
            lift: pow(max(0, speed), 0.8) * (0.35 + 0.65 * strength),
            squash: t < 0.12 ? 0.14 * sin(.pi * t / 0.12) : -0.07 * speed, // a crouch before the jump, a stretch in the air
            lookX: unitX, lookY: -unitY)
        return (CGPoint(x: Double(from.x) + dx * k - unitY * arc, y: Double(from.y) + dy * k + unitX * arc), pose)
    }

    static let pressDuration = 0.51

    /// The press: down onto the button, then a springy way back. `t` in seconds.
    static func press(_ t: Double) -> ChefPose {
        var pose = ChefPose.rest
        if t < 0.09 {
            pose.squash = 0.3 * sin(.pi / 2 * t / 0.09)
            pose.pitch += 16 * t / 0.09
            pose.lookY = -1
            return pose
        }
        let s = (t - 0.09) / 0.42
        guard s < 1 else { return pose }
        let spring = exp(-4.2 * s) * cos(13 * s)
        pose.squash = 0.3 * spring
        pose.pitch += 16 * spring
        pose.lift = max(0, 0.28 * sin(.pi * min(1, s * 1.8)))
        return pose
    }
}

/// Chef as a solid, furry figure with a face, in a view with perspective.
@MainActor
final class Chef3D {
    let scene = SCNScene()
    let camera = SCNNode()
    private(set) var life = ChefLife()
    private let turn = SCNNode(), lean = SCNNode(), bank = SCNNode(), figure = SCNNode()
    private var fur: [(node: SCNNode, material: SCNMaterial, height: Double)] = []
    private var eyes: [Eye] = []
    private var mouths: [(node: SCNNode, weight: KeyPath<ChefFace, Double>)] = []

    /// `hue` in degrees; the fur takes the agent's colour.
    init(hue: Double) {
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 32
        camera.position = SCNVector3(0, 0, 6.4)
        scene.rootNode.addChildNode(camera)
        light(.ambient, NSColor(srgbRed: 0.45, green: 0.47, blue: 0.5, alpha: 1), towards: nil)
        light(.directional, NSColor(srgbRed: 0.95, green: 0.92, blue: 0.86, alpha: 1), towards: SCNVector3(0.55, -0.9, -0.95))
        light(.directional, NSColor(srgbRed: 0.19, green: 0.28, blue: 0.38, alpha: 1), towards: SCNVector3(-1, 0.5, 0.1))
        // Outermost first: lean (pitch), turn (yaw), bank (roll), then the squash.
        scene.rootNode.addChildNode(lean)
        lean.addChildNode(turn)
        turn.addChildNode(bank)
        bank.addChildNode(figure)
        for (i, geometry) in Self.layers(hue: hue).enumerated() {
            guard i > 0, let own = geometry.copy() as? SCNGeometry, let material = geometry.firstMaterial?.copy() as? SCNMaterial else {
                figure.addChildNode(SCNNode(geometry: geometry))
                continue
            }
            own.materials = [material] // the ripples are this figure's own
            let node = SCNNode(geometry: own)
            // The soft outer layers go over the face, from the roots outwards.
            if i > Self.solidShells { node.renderingOrder = 10 + i }
            figure.addChildNode(node)
            fur.append((node, material, Double(i) / Double(Self.shells)))
        }
        let brow = NSColor(hue: Self.furHue(hue), saturation: 0.92, brightness: 0.33, alpha: 1)
        let lid = NSColor(hue: Self.furHue(hue), saturation: 0.84, brightness: 0.76, alpha: 1)
        eyes = [Eye(in: figure, x: -0.33, side: -1, brow: brow, lid: lid), Eye(in: figure, x: 0.27, side: 1, brow: brow, lid: lid)]
        addMouths()
        show(.rest)
    }

    func advance(_ dt: Double, pose: ChefPose, mood: ChefMood, speed: CGVector = .zero) { life.advance(dt, pose: pose, mood: mood, speed: speed) }
    func skip(_ dt: Double) { life.skip(dt) }

    func show(_ p: ChefPose) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        lean.eulerAngles.x = p.pitch * .pi / 180
        turn.eulerAngles.y = p.yaw * .pi / 180
        bank.eulerAngles.z = p.roll * .pi / 180
        let wide = life.jelly.at.y, stretch = 1 - p.squash - wide
        figure.scale = SCNVector3(1 + p.squash * 0.55 + wide * 0.5, stretch, 1 + p.squash * 0.55 + wide * 0.5)
        bank.eulerAngles.z += life.jelly.at.x * 1.1
        // The wind is on the screen; turn it into his own directions.
        let back = simd_quatd(angle: -p.yaw * .pi / 180, axis: SIMD3(0, 1, 0)) * simd_quatd(angle: -p.pitch * .pi / 180, axis: SIMD3(1, 0, 0))
        let middle = back.act(life.middle.at), tips = back.act(life.tips.at)
        for (_, material, height) in fur {
            // Roots stay on the skin; further out a hair follows its middle, and then its late tip.
            let near = height * (1 - 0.45 * height), far = height * height * 0.75
            let move = middle * near + tips * far
            let turn = (life.middleTwist.at * near + life.tipTwist.at * far) * .pi / 180
            material.setValue(NSValue(scnVector3: SCNVector3(move.x, move.y, move.z)), forKey: "chefMove")
            material.setValue(NSValue(scnVector3: SCNVector3(turn.x, turn.y, turn.z)), forKey: "chefTurn")
            material.setValue(NSNumber(value: life.clock.truncatingRemainder(dividingBy: 1000)), forKey: "chefTime")
            material.setValue(NSNumber(value: (0.006 + 0.05 * life.ruffle) * height * height), forKey: "chefRipple")
        }
        let face = life.face
        let look = SIMD2(min(max(p.lookX + face.lookX, -1), 1), min(max(p.lookY + face.lookY, -1), 1))
        for eye in eyes { eye.show(face, blink: life.blink, look: look) }
        for (node, weight) in mouths {
            let w = min(max(face[keyPath: weight] * 1.25 - 0.25, 0), 1)
            node.isHidden = w < 0.02
            node.scale = SCNVector3(0.5 + 0.5 * w, max(w, 0.02), max(w, 0.02))
        }
        SCNTransaction.commit()
    }

    private func light(_ type: SCNLight.LightType, _ color: NSColor, towards: SCNVector3?) {
        let node = SCNNode()
        node.light = SCNLight()
        node.light?.type = type
        node.light?.color = color
        if let towards { node.look(at: towards) }
        scene.rootNode.addChildNode(node)
    }

    // MARK: Fur

    private static let shells = 36
    /// The dense layers near the skin are cut out; the ones above are see-through, so the edge is soft.
    private static let solidShells = 12
    private static let furLength = 0.42
    /// The fur swings by its length: short hair around the face hardly moves. Where it would be pushed into the body it
    /// lies down along the skin instead, so the skin never shows. Small waves run through it on top of that.
    private static let ripples = """
        #pragma arguments
        float chefTime;
        float chefRipple;
        float3 chefMove;
        float3 chefTurn;
        #pragma body
        float3 p = _geometry.position.xyz;
        float around = clamp((length(float2((p.x + 0.08) / 1.2, (p.y - 0.22) / 1.05)) - 0.36) / 0.36, 0.0, 1.0);
        float longHair = 0.16 + 0.84 * mix(1.0, around * around * (3.0 - 2.0 * around), smoothstep(0.0, 0.2, p.z));
        float3 swing = (chefMove + cross(chefTurn, p)) * longHair;
        float inward = min(dot(swing, _geometry.normal), 0.0);
        swing -= _geometry.normal * inward * 0.85;
        float a = chefTime * 7.0 - p.x * 4.5 + p.y * 3.0;
        float b = chefTime * 5.3 + p.y * 5.0 + p.z * 4.0;
        _geometry.position.xyz += swing + chefRipple * longHair * float3(sin(a) + 0.5 * sin(b * 1.7), 0.7 * sin(b), 0.8 * sin(a * 0.8 + b));
        """
    /// Skin first, then the fur from the roots to the tips. Shared by every figure of a colour.
    private static var made: [Double: [SCNGeometry]] = [:]

    /// Deep fur reads as a colder colour than the flat accent, so it is made a little warmer.
    private static func furHue(_ hue: Double) -> Double { ((hue - 13) / 360).truncatingRemainder(dividingBy: 1) + (hue < 13 ? 1 : 0) }

    private static func layers(hue: Double) -> [SCNGeometry] {
        if let ready = made[hue] { return ready }
        let skin = SCNMaterial()
        skin.lightingModel = .lambert
        skin.diffuse.contents = NSColor(hue: furHue(hue), saturation: 0.9, brightness: 0.68, alpha: 1)
        let body = mesh(height: 0)
        body.materials = [skin]
        var all = [body]
        for (i, coat) in coats.enumerated() {
            let height = Double(i + 1) / Double(shells)
            let material = coat.firstMaterial?.copy() as? SCNMaterial ?? SCNMaterial()
            material.multiply.contents = NSColor(hue: furHue(hue), saturation: 0.88 - 0.22 * height, brightness: 1, alpha: 1)
            let layer = coat.copy() as? SCNGeometry ?? coat
            layer.materials = [material]
            all.append(layer)
        }
        made[hue] = all
        return all
    }

    /// The fur without its colour: thin layers. A hair is a soft round dot that gets thinner and paler on every layer up
    /// to its end. Drawing them takes a moment, so it is done once, on all cores.
    private static let coats: [SCNGeometry] = {
        let hairs = 104, dot = 4, side = hairs * dot
        var random = SplitMix(state: 7)
        // Gentle patches of light and length, without edges between them.
        func patches(_ cells: Int) -> [Double] {
            let grid = (0..<cells * cells).map { _ in random.next01() }
            return (0..<hairs * hairs).map { (at: Int) -> Double in
                let x: Double = Double(at % hairs) * Double(cells) / Double(hairs)
                let y: Double = Double(at / hairs) * Double(cells) / Double(hairs)
                let fx: Double = x - x.rounded(.down), fy: Double = y - y.rounded(.down)
                let sx: Double = fx * fx * (3 - 2 * fx), sy: Double = fy * fy * (3 - 2 * fy)
                func g(_ i: Int, _ j: Int) -> Double { grid[(Int(y) + j) % cells * cells + (Int(x) + i) % cells] }
                let above: Double = g(0, 0) * (1 - sx) + g(1, 0) * sx
                let below: Double = g(0, 1) * (1 - sx) + g(1, 1) * sx
                return above * (1 - sy) + below * sy
            }
        }
        let longer = patches(9), lighter = patches(13)
        struct Hair { var x = 0.0, y = 0.0, end = 0.0, light = 0.0 }
        // Step by step with written-out types: older compilers give up on one long expression.
        let coat = (0..<hairs * hairs).map { (at: Int) -> Hair in
            var hair = Hair()
            hair.x = 0.3 + 0.4 * random.next01()
            hair.y = 0.3 + 0.4 * random.next01()
            let length: Double = 0.72 + 0.28 * longer[at]
            hair.end = length * (0.7 + 0.32 * random.next01())
            let light: Double = 0.88 + 0.2 * lighter[at]
            hair.light = light * (0.93 + 0.14 * random.next01())
            return hair
        }
        let shells = Chef3D.shells, solidShells = Chef3D.solidShells, bytes = side * side * 4
        let pictures = UnsafeMutablePointer<UInt8>.allocate(capacity: shells * bytes)
        pictures.initialize(repeating: 0, count: shells * bytes)
        defer { pictures.deallocate() }
        nonisolated(unsafe) let canvas = pictures
        coat.withUnsafeBufferPointer { hairsOnSkin in
            nonisolated(unsafe) let coat = hairsOnSkin
            DispatchQueue.concurrentPerform(iterations: shells) { layer in
                let height = Double(layer + 1) / Double(shells), solid = layer < solidShells
                let pixels = canvas + layer * bytes
                for y in 0..<side {
                    for x in 0..<side {
                        let hair = coat[y / dot * hairs + x / dot]
                        let left: Double = (hair.end - height) / hair.end
                        if left <= 0 { continue }
                        let dx: Double = (Double(x % dot) + 0.5) / Double(dot) - hair.x
                        let dy: Double = (Double(y % dot) + 0.5) / Double(dot) - hair.y
                        let radius: Double = 0.2 + 0.36 * left.squareRoot()
                        let away: Double = (dx * dx + dy * dy).squareRoot()
                        let dense: Double = solid ? 1 : 0.4 + 0.6 * min(1, left * 2)
                        let alpha: Double = min(max((radius - away) * 5, 0), 1) * dense
                        if alpha <= 0 { continue }
                        let bright: Double = (0.46 + 0.62 * height) * hair.light, at = (y * side + x) * 4
                        let gray = UInt8(min(max(bright, 0), 1) * alpha * 255)
                        pixels[at] = gray
                        pixels[at + 1] = gray
                        pixels[at + 2] = gray
                        pixels[at + 3] = UInt8(alpha * 255)
                    }
                }
            }
        }
        return (1...shells).map { number in
            let height = Double(number) / Double(shells), solid = number <= solidShells
            let material = SCNMaterial()
            material.lightingModel = .lambert
            material.diffuse.contents = image(Data(bytes: pictures + (number - 1) * bytes, count: bytes), side: side)
            material.diffuse.wrapS = .repeat
            material.diffuse.wrapT = .repeat
            material.diffuse.mipFilter = .linear
            material.diffuse.maxAnisotropy = 8
            material.shaderModifiers = [.geometry: ripples]
            if solid {
                material.shaderModifiers?[.fragment] = "if (_output.color.a < 0.4) { discard_fragment(); } _output.color.rgb /= _output.color.a; _output.color.a = 1.0;"
            } else {
                material.blendMode = .alpha
                material.writesToDepthBuffer = false
            }
            let layer = mesh(height: height)
            layer.materials = [material]
            return layer
        }
    }()

    private static func image(_ pixels: Data, side: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private struct SplitMix {
        var state: UInt64
        mutating func next01() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
    }

    /// A plump rounded triangle, wide on the left and coming to a soft point on the right.
    private static func surface(_ u: Double, _ v: Double) -> SIMD3<Double> {
        let around = u * 2 * .pi, up = (v - 0.5) * .pi
        // Radius of a triangle with corners at 0°, 120° and 240°, softened towards a circle.
        let turn = (around + .pi / 3 + 2 * .pi).truncatingRemainder(dividingBy: 2 * .pi / 3)
        let triangle = 0.62 / cos(.pi / 3 - abs(turn - .pi / 3))
        let radius = 1.02 / pow(pow(1 / triangle, 7) + 1, 1.0 / 7)
        let ring = pow(max(0, cos(up)), 0.62) * radius
        return SIMD3(cos(around) * ring + 0.02, sin(around) * ring, (sin(up) < 0 ? -1 : 1) * pow(abs(sin(up)), 0.85) * 0.5)
    }

    /// How long the fur is at a point: short around the face, with a tuft at the top corner.
    private static func length(at p: SIMD3<Double>) -> Double {
        var face = 1.0
        if p.z > 0 {
            let t = min(max((hypot((p.x + 0.08) / 1.2, (p.y - 0.22) / 1.05) - 0.36) / 0.36, 0), 1)
            face = t * t * (3 - 2 * t)
        }
        let tuft = exp(-(pow(p.x + 0.45, 2) + pow(p.y - 0.85, 2)) / 0.09)
        return 0.16 + 0.84 * face + 0.55 * tuft
    }

    private static func mesh(height: Double) -> SCNGeometry {
        let columns = 60, rows = 26, e = 0.004
        var points: [SCNVector3] = [], normals: [SCNVector3] = [], places: [CGPoint] = [], corners: [Int32] = []
        for j in 0...rows {
            for i in 0...columns {
                let u = Double(i) / Double(columns), v = min(max(Double(j) / Double(rows), 0.00001), 0.99999)
                let along = surface(u + e, v) - surface(u - e, v)
                let across = surface(u, min(0.999, v + e)) - surface(u, max(0.001, v - e))
                var n = SIMD3(along.y * across.z - along.z * across.y, along.z * across.x - along.x * across.z, along.x * across.y - along.y * across.x)
                n = abs(v - 0.5) > 0.45 ? SIMD3(0, 0, v > 0.5 ? 1 : -1) : n / ChefLife.length(n)
                let root = surface(u, v), length = length(at: root)
                // Hair hangs towards its tip and lies in locks that wave a little.
                let hang = SIMD3(0.05, -0.42, 0.05) * (furLength * length * height * height)
                let wave = SIMD3(sin(root.y * 5 + root.z * 3), 0.6 * sin(root.x * 5 - root.z * 4), sin(root.x * 4 + root.y * 4)) * (0.022 * length * height * height)
                let p = root + n * (furLength * length * height) + hang + wave
                points.append(SCNVector3(p.x, p.y, p.z))
                normals.append(SCNVector3(n.x, n.y, n.z))
                places.append(CGPoint(x: root.x * 0.75 + (n.z > 0 ? 0 : 0.37), y: root.y * 0.75))
            }
        }
        for j in 0..<rows { for i in 0..<columns { corners += quad(j, i, columns) } }
        return geometry(points, normals, corners, places)
    }

    private static func quad(_ row: Int, _ column: Int, _ columns: Int) -> [Int32] {
        let a = Int32(row * (columns + 1) + column), c = a + Int32(columns) + 1
        return [a, a + 1, c + 1, a, c + 1, c]
    }

    private static func geometry(_ points: [SCNVector3], _ normals: [SCNVector3], _ corners: [Int32], _ places: [CGPoint] = []) -> SCNGeometry {
        var sources = [SCNGeometrySource(vertices: points), SCNGeometrySource(normals: normals)]
        if !places.isEmpty { sources.append(SCNGeometrySource(textureCoordinates: places)) }
        return SCNGeometry(sources: sources, elements: [SCNGeometryElement(indices: corners, primitiveType: .triangles)])
    }

    // MARK: Face

    private enum Half { case none, lower, upper }

    private static func ball(_ rx: Double, _ ry: Double, _ rz: Double, _ color: NSColor, half: Half = .none, glossy: Bool = false) -> SCNNode {
        let columns = 24, rows = 14
        var points: [SCNVector3] = [], normals: [SCNVector3] = [], corners: [Int32] = []
        for j in 0...rows {
            for i in 0...columns {
                let a = Double(i) * 2 * .pi / Double(columns), b = (Double(j) / Double(rows) - 0.5) * .pi
                var n = SIMD3(cos(a) * cos(b), sin(b), -sin(a) * cos(b))
                let cut = half == .lower && n.y > 0 || half == .upper && n.y < 0 // closed with a flat side
                points.append(SCNVector3(n.x * rx, cut ? 0 : n.y * ry, n.z * rz))
                n = cut ? SIMD3(0, half == .lower ? 1 : -1, 0) : n / SIMD3(rx, ry, rz)
                n /= ChefLife.length(n)
                normals.append(SCNVector3(n.x, n.y, n.z))
                if i < columns, j < rows { corners += quad(j, i, columns) }
            }
        }
        return part(geometry(points, normals, corners), color, glossy: glossy)
    }

    /// A round stroke along a flat curve: `bow` above 0 arches up, below 0 hangs down.
    private static func stroke(_ width: Double, bow: Double, thick: Double, _ color: NSColor) -> SCNNode {
        let steps = 18, around = 10
        var points: [SCNVector3] = [], normals: [SCNVector3] = [], corners: [Int32] = []
        for i in 0...steps {
            let t = Double(i) / Double(steps) * 2 - 1, long = hypot(width / 2, 2 * bow * t)
            let side = SIMD2(2 * bow * t, width / 2) / long, radius = thick * max(0, 1 - pow(t, 6)).squareRoot()
            for j in 0...around {
                let a = Double(j) * 2 * .pi / Double(around)
                let n = SIMD3(side.x * cos(a), side.y * cos(a), sin(a))
                points.append(SCNVector3(t * width / 2 + n.x * radius, bow * (1 - t * t) + n.y * radius, n.z * radius))
                normals.append(SCNVector3(n.x, n.y, n.z))
                if i < steps, j < around { corners += quad(i, j, around).reversed() }
            }
        }
        return part(geometry(points, normals, corners), color)
    }

    private static func part(_ geometry: SCNGeometry, _ color: NSColor, glossy: Bool = false) -> SCNNode {
        let material = SCNMaterial()
        material.lightingModel = glossy ? .blinn : .lambert
        material.diffuse.contents = color
        material.isDoubleSided = true
        if glossy {
            material.specular.contents = NSColor.white
            material.shininess = 0.7
        }
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }

    private static let dark = NSColor(srgbRed: 0.13, green: 0.06, blue: 0.06, alpha: 1)
    private static let tongue = NSColor(srgbRed: 0.93, green: 0.36, blue: 0.4, alpha: 1)
    private static let white = NSColor(srgbRed: 0.965, green: 0.965, blue: 0.95, alpha: 1)

    @MainActor
    private final class Eye {
        private let side: Double // -1 left, 1 right
        private let ball = SCNNode(), pupil = SCNNode(), arc: SCNNode, brow: SCNNode
        private let lids = SCNNode(), upper: SCNNode, lower: SCNNode
        private let browHome: SCNVector3

        init(in figure: SCNNode, x: Double, side: Double, brow browColor: NSColor, lid: NSColor) {
            self.side = side
            ball.position = SCNVector3(x, 0.27, 0.63)
            ball.addChildNode(Chef3D.ball(0.195, 0.195, 0.125, Chef3D.white, glossy: true))
            pupil.addChildNode(Chef3D.ball(0.1, 0.1, 0.05, NSColor(srgbRed: 0.06, green: 0.06, blue: 0.07, alpha: 1), glossy: true))
            let shine = Chef3D.ball(0.026, 0.026, 0.02, .white)
            shine.position = SCNVector3(0.035, 0.04, 0.042)
            pupil.addChildNode(shine)
            ball.addChildNode(pupil)
            upper = Chef3D.ball(0.212, 0.212, 0.212, lid, half: .upper)
            lower = Chef3D.ball(0.212, 0.212, 0.212, lid, half: .lower)
            let flat = SCNNode()
            flat.scale = SCNVector3(1, 1, 0.8)
            flat.addChildNode(upper)
            flat.addChildNode(lower)
            lids.addChildNode(flat)
            ball.addChildNode(lids)
            figure.addChildNode(ball)
            arc = Chef3D.stroke(0.34, bow: 0.15, thick: 0.042, Chef3D.dark)
            arc.position = SCNVector3(x, 0.2, 0.72)
            figure.addChildNode(arc)
            brow = Chef3D.stroke(0.33, bow: 0.045, thick: 0.045, browColor)
            browHome = SCNVector3(x * 0.94, 0.56, 0.72)
            figure.addChildNode(brow)
        }

        func show(_ f: ChefFace, blink: Double, look: SIMD2<Double>) {
            let shown = min(max(1 - f.arcs * 1.6, 0), 1), smiling = min(max(f.arcs * 1.6 - 0.6, 0), 1)
            ball.isHidden = shown < 0.05
            let size = f.eyes * (0.6 + 0.4 * shown)
            ball.scale = SCNVector3(size, size, size)
            arc.isHidden = smiling < 0.05
            arc.scale = SCNVector3(max(smiling, 0.05), max(smiling, 0.05), max(smiling, 0.05))
            pupil.scale = SCNVector3(f.pupils, f.pupils, 1)
            pupil.position = SCNVector3(look.x * 0.075, look.y * 0.075, 0.095 - 0.05 * blink)
            // Turned back, a lid hides inside the head; at 0 it covers its half of the eye.
            upper.eulerAngles.x = -88 * f.upperLid * (1 - blink) * .pi / 180
            lower.eulerAngles.x = 88 * f.lowerLid * (1 - blink) * .pi / 180
            lids.eulerAngles.z = side * f.lidTilt * (1 - blink) * .pi / 180
            brow.eulerAngles.z = side * f.browTilt * .pi / 180
            brow.position = SCNVector3(browHome.x, browHome.y + f.browLift + side * f.browSkew * 0.6 - blink * 0.02, browHome.z)
        }
    }

    private func addMouths() {
        func add(_ x: Double, _ y: Double, _ weight: KeyPath<ChefFace, Double>, _ parts: (node: SCNNode, at: SCNVector3)...) {
            let mouth = SCNNode()
            mouth.position = SCNVector3(x, y, 0.62)
            for part in parts {
                part.node.position = part.at
                mouth.addChildNode(part.node)
            }
            figure.addChildNode(mouth)
            mouths.append((mouth, weight))
        }
        let here = SCNVector3Zero
        add(-0.03, -0.04, \.smile, (Self.ball(0.21, 0.19, 0.09, Self.dark, half: .lower), here),
            (Self.ball(0.12, 0.07, 0.05, Self.tongue, half: .lower), SCNVector3(0, -0.1, 0.05)))
        add(-0.03, -0.02, \.grin, (Self.ball(0.29, 0.31, 0.1, Self.dark, half: .lower), here),
            (Self.ball(0.25, 0.06, 0.06, Self.white, half: .lower), SCNVector3(0, -0.005, 0.055)),
            (Self.ball(0.16, 0.1, 0.05, Self.tongue, half: .lower), SCNVector3(0, -0.17, 0.055)))
        let smirk = Self.stroke(0.2, bow: -0.035, thick: 0.036, Self.dark)
        smirk.eulerAngles.z = 14 * .pi / 180
        add(0.07, -0.13, \.smirk, (smirk, here))
        add(-0.03, -0.13, \.line, (Self.stroke(0.25, bow: -0.03, thick: 0.036, Self.dark), here))
        add(-0.03, -0.14, \.round, (Self.ball(0.1, 0.125, 0.08, Self.dark), here), (Self.ball(0.06, 0.045, 0.04, Self.tongue), SCNVector3(0, -0.06, 0.05)))
        add(-0.03, -0.2, \.frown, (Self.stroke(0.29, bow: 0.09, thick: 0.038, Self.dark), here))
    }
}

/// Draws a `Chef3D` into a layer, one frame at a time: nothing runs while he stands still.
@MainActor
final class ChefCanvas {
    let layer = CAMetalLayer()
    let chef: Chef3D
    private let renderer: SCNRenderer
    private let queue: MTLCommandQueue
    private let finish: MTLRenderPipelineState
    private var smooth: MTLTexture?, depth: MTLTexture?, scene: MTLTexture?
    private static let samples = 4

    /// SceneKit blends in linear light, the window server in display values. Without this step every soft edge
    /// would get a bright rim.
    private static let finishing = """
        #include <metal_stdlib>
        using namespace metal;
        vertex float4 corner(uint i [[vertex_id]]) { return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); }
        fragment float4 finish(float4 at [[position]], texture2d<float> scene [[texture(0)]]) {
            float4 c = scene.read(uint2(at.xy));
            float3 light = clamp(c.rgb / max(c.a, 0.001), 0.0, 1.0);
            float3 shown = select(1.055 * pow(light, 1.0 / 2.4) - 0.055, light * 12.92, light <= 0.0031308);
            return float4(shown * c.a, c.a);
        }
        """

    /// Nil on a Mac without Metal. `resolution` is in pixels per point; draw larger than needed when he comes closer.
    init?(side: CGFloat, resolution: CGFloat, hue: Double) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.finishing, options: nil) else { return nil }
        let pipeline = MTLRenderPipelineDescriptor()
        pipeline.vertexFunction = library.makeFunction(name: "corner")
        pipeline.fragmentFunction = library.makeFunction(name: "finish")
        pipeline.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let finish = try? device.makeRenderPipelineState(descriptor: pipeline) else { return nil }
        self.queue = queue
        self.finish = finish
        chef = Chef3D(hue: hue)
        renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = chef.scene
        renderer.pointOfView = chef.camera
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        layer.backgroundColor = nil
        layer.framebufferOnly = true
        layer.presentsWithTransaction = false
        layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        layer.contentsScale = resolution
        layer.drawableSize = CGSize(width: side * resolution, height: side * resolution)
        layer.actions = ["position": NSNull(), "transform": NSNull(), "bounds": NSNull(), "contents": NSNull()]
    }

    private func texture(_ format: MTLPixelFormat, side: Int, samples: Int = 1, usage: MTLTextureUsage = .renderTarget) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: side, height: side, mipmapped: false)
        if samples > 1 {
            d.textureType = .type2DMultisample
            d.sampleCount = samples
        }
        d.usage = usage
        d.storageMode = .private
        return layer.device?.makeTexture(descriptor: d)
    }

    private func encode(_ commands: MTLCommandBuffer, into target: MTLTexture) {
        let side = target.width
        if scene?.width != side {
            smooth = texture(.rgba16Float, side: side, samples: Self.samples)
            depth = texture(.depth32Float, side: side, samples: Self.samples)
            scene = texture(.rgba16Float, side: side, usage: [.renderTarget, .shaderRead])
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = smooth
        pass.colorAttachments[0].resolveTexture = scene
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        renderer.render(atTime: CACurrentMediaTime(), viewport: CGRect(x: 0, y: 0, width: side, height: side), commandBuffer: commands, passDescriptor: pass)
        let last = MTLRenderPassDescriptor()
        last.colorAttachments[0].texture = target
        last.colorAttachments[0].loadAction = .dontCare
        last.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: last) else { return }
        encoder.setRenderPipelineState(finish)
        encoder.setFragmentTexture(scene, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    func draw(_ pose: ChefPose) {
        chef.show(pose)
        guard let drawable = layer.nextDrawable(), let commands = queue.makeCommandBuffer() else { return }
        encode(commands, into: drawable.texture)
        commands.present(drawable)
        commands.commit()
    }

    /// The same picture as on screen, for checks.
    func picture(_ pose: ChefPose) -> CGImage? {
        chef.show(pose)
        let side = Int(layer.drawableSize.width)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .shared
        guard let target = layer.device?.makeTexture(descriptor: d), let commands = queue.makeCommandBuffer() else { return nil }
        encode(commands, into: target)
        commands.commit()
        commands.waitUntilCompleted()
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        target.getBytes(&pixels, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        return CGDataProvider(data: Data(pixels) as CFData).flatMap {
            CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGBitmapInfo(rawValue: info), provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }
}

/// Calls back on every screen refresh while running.
@MainActor
final class FrameClock: NSObject {
    private var link: CADisplayLink?
    private let tick: @MainActor () -> Void

    init(_ tick: @escaping @MainActor () -> Void) { self.tick = tick }

    func run(on screen: NSScreen?) {
        guard link == nil, let screen = screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let link = screen.displayLink(target: self, selector: #selector(step))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate() // the link keeps its target alive until then
        link = nil
    }

    @objc private func step() { tick() }
}

/// Chef over the screen's surface: figure, shadow and the exact point. The higher he flies, the bigger he gets
/// and the further and softer his shadow falls.
@MainActor
final class ChefOnScreen {
    let root = CALayer()
    private let canvas: ChefCanvas
    private let shadow = CAGradientLayer()
    private static let side: CGFloat = 156
    private static let center = CGPoint(x: 46, y: 44)

    init?(hue: Double, scale: CGFloat) {
        guard let canvas = ChefCanvas(side: Self.side, resolution: scale * 1.5, hue: hue) else { return nil }
        self.canvas = canvas
        shadow.type = .radial
        shadow.bounds = CGRect(x: 0, y: 0, width: 84, height: 38)
        shadow.colors = [0.6, 0.28, 0].map { NSColor.black.withAlphaComponent($0).cgColor }
        shadow.locations = [0, 0.55, 1]
        shadow.startPoint = CGPoint(x: 0.5, y: 0.5)
        shadow.endPoint = CGPoint(x: 1, y: 1)
        root.addSublayer(shadow)
        root.addSublayer(canvas.layer)
        show(.rest)
    }

    func advance(_ dt: Double, pose: ChefPose, speed: CGVector) {
        canvas.chef.advance(dt, pose: pose, mood: ChefFeelings.mood, speed: speed)
    }

    func show(_ p: ChefPose) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let lift = CGFloat(p.lift)
        canvas.draw(p)
        canvas.layer.position = CGPoint(x: Self.center.x, y: Self.center.y - lift * 34)
        canvas.layer.transform = CATransform3DMakeScale(1 + lift * 0.5, 1 + lift * 0.5, 1)
        let spread = 1 + lift * 0.45 + CGFloat(p.squash) * 0.5
        shadow.position = CGPoint(x: Self.center.x + 1 + lift * 26, y: Self.center.y + 36 + lift * 34)
        shadow.transform = CATransform3DMakeScale(spread, spread, 1)
        shadow.opacity = Float(1 - lift * 0.6)
        CATransaction.commit()
    }
}

/// `--chef-sheet <folder>`: every face, and a flight frame by frame, as pictures. No screen needed.
@MainActor
enum ChefSheet {
    static func write(to folder: URL) -> Bool {
        func sheet(_ name: String, _ images: [NSImage], columns: Int, side: Int) -> Bool {
            let rows = (images.count + columns - 1) / columns
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: columns * side, pixelsHigh: rows * side, bitsPerSample: 8, samplesPerPixel: 4,
                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return false }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            NSColor(srgbRed: 0.91, green: 0.93, blue: 0.96, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: columns * side, height: rows * side).fill()
            for (i, image) in images.enumerated() {
                image.draw(in: NSRect(x: i % columns * side, y: (rows - 1 - i / columns) * side, width: side, height: side))
            }
            NSGraphicsContext.restoreGraphicsState()
            guard let data = bitmap.representation(using: .png, properties: [:]) else { return false }
            return (try? data.write(to: folder.appendingPathComponent(name))) != nil
        }
        var faces: [NSImage] = []
        func add(_ canvas: ChefCanvas, _ pose: ChefPose, _ side: Int, to list: inout [NSImage]) {
            if let image = canvas.picture(pose) { list.append(NSImage(cgImage: image, size: NSSize(width: side, height: side))) }
        }
        for mood in ChefMood.allCases {
            guard let canvas = ChefCanvas(side: 420, resolution: 1, hue: AgentSkin.chefHue) else { return false }
            for _ in 0..<60 { canvas.chef.advance(0.02, pose: .rest, mood: mood) }
            var pose = ChefPose.rest
            pose.yaw = -8
            add(canvas, pose, 420, to: &faces)
        }
        guard let canvas = ChefCanvas(side: 260, resolution: 1, hue: AgentSkin.chefHue) else { return false }
        let flight = ChefFlight(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 900, y: 120))
        var frames: [NSImage] = [], before = CGPoint.zero, drawing = 0.0
        for i in 0..<120 {
            let t = Double(i) / 60, (point, pose) = flight.at(t / 0.32)
            canvas.chef.advance(1.0 / 60, pose: pose, mood: .focused, speed: CGVector(dx: (point.x - before.x) * 60, dy: (point.y - before.y) * 60))
            before = point
            let started = CACurrentMediaTime()
            if i % 5 == 0 { add(canvas, pose, 260, to: &frames) }
            drawing += CACurrentMediaTime() - started
        }
        print("a frame takes \(String(format: "%.1f", drawing / 24 * 1000)) ms with reading it back")
        return sheet("faces.png", faces, columns: 3, side: 420) && sheet("flight.png", frames, columns: 6, side: 260)
    }
}
