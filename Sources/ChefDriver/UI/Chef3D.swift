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

/// Chef as a solid, furry figure with his own light, in a view with perspective.
@MainActor
final class Chef3D {
    let scene = SCNScene()
    let camera = SCNNode()
    private let turn = SCNNode(), lean = SCNNode(), bank = SCNNode(), figure = SCNNode()
    private var pupils: [SCNNode] = []

    /// `hue` in degrees; the fur takes the agent's colour.
    init(hue: Double) {
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 30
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
        figure.addChildNode(Self.body(hue: hue))
        for x in [-0.33, 0.27] { addEye(x: x) }
        addMouth()
        show(.rest)
    }

    func show(_ p: ChefPose) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        lean.eulerAngles.x = p.pitch * .pi / 180
        turn.eulerAngles.y = p.yaw * .pi / 180
        bank.eulerAngles.z = p.roll * .pi / 180
        figure.scale = SCNVector3(1 + p.squash * 0.55, 1 - p.squash, 1 + p.squash * 0.55)
        for pupil in pupils { pupil.position = SCNVector3(min(max(p.lookX, -1), 1) * 0.06, min(max(p.lookY, -1), 1) * 0.06, 0.1) }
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

    // MARK: Body

    private static let shells = 16
    private static let furLength = 0.15
    private static var bodies: [Double: SCNNode] = [:]

    /// Deep fur reads as a colder colour than the flat accent, so it is made a little warmer.
    private static func furHue(_ hue: Double) -> Double { ((hue - 13) / 360).truncatingRemainder(dividingBy: 1) + (hue < 13 ? 1 : 0) }

    private static func body(hue: Double) -> SCNNode {
        if let made = bodies[hue] { return made.clone() }
        let node = SCNNode()
        let skin = SCNMaterial()
        skin.lightingModel = .lambert
        skin.diffuse.contents = NSColor(hue: furHue(hue), saturation: 0.9, brightness: 0.66, alpha: 1)
        node.addChildNode(layer(mesh(grow: 0), skin, order: 0))
        // Fur: thin layers, each keeping fewer and thinner hairs than the one below it.
        let fur = NSColor(hue: furHue(hue), saturation: 0.82, brightness: 1, alpha: 1).usingColorSpace(.sRGB) ?? .green
        let side = 256
        var random = SplitMix(state: 7)
        let hairs = (0..<side * side).map { _ in (keep: random.next01(), shade: random.next01()) }
        for number in 1...shells {
            let height = Double(number) / Double(shells)
            var pixels = [UInt8](repeating: 0, count: side * side * 4)
            for (i, hair) in hairs.enumerated() where hair.keep >= 0.18 + height * 0.78 {
                let light = (0.62 + 0.42 * height) * (0.86 + 0.28 * hair.shade), alpha = 1 - height * 0.45
                for (c, part) in [fur.redComponent, fur.greenComponent, fur.blueComponent].enumerated() {
                    pixels[i * 4 + c] = UInt8(min(max(Double(part) * light, 0), 1) * alpha * 255)
                }
                pixels[i * 4 + 3] = UInt8(alpha * 255)
            }
            let material = SCNMaterial()
            material.lightingModel = .lambert
            material.diffuse.contents = image(pixels, side: side)
            material.diffuse.wrapS = .repeat
            material.diffuse.wrapT = .repeat
            material.diffuse.mipFilter = .linear
            material.blendMode = .alpha
            material.writesToDepthBuffer = false
            node.addChildNode(layer(mesh(grow: furLength * height), material, order: number))
        }
        bodies[hue] = node
        return node.clone()
    }

    private static func layer(_ geometry: SCNGeometry, _ material: SCNMaterial, order: Int) -> SCNNode {
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.renderingOrder = order // inner layers first
        return node
    }

    private static func image(_ pixels: [UInt8], side: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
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
        let turn = (around + .pi / 3).truncatingRemainder(dividingBy: 2 * .pi / 3)
        let sector = abs((turn < 0 ? turn + 2 * .pi / 3 : turn) - .pi / 3)
        let triangle = 0.62 / cos(.pi / 3 - sector)
        let radius = 1.13 / pow(pow(1 / triangle, 7) + 1, 1.0 / 7)
        let ring = pow(max(0, cos(up)), 0.62) * radius
        return SIMD3(cos(around) * ring + 0.02, sin(around) * ring, (sin(up) < 0 ? -1 : 1) * pow(abs(sin(up)), 0.85) * 0.5)
    }

    private static func mesh(grow: Double) -> SCNGeometry {
        let columns = 72, rows = 28, e = 0.004
        var points: [SCNVector3] = [], normals: [SCNVector3] = [], places: [CGPoint] = [], corners: [Int32] = []
        for j in 0...rows {
            for i in 0...columns {
                let u = Double(i) / Double(columns), v = min(max(Double(j) / Double(rows), 0.004), 0.996)
                let along = surface(u + e, v) - surface(u - e, v)
                let across = surface(u, min(0.999, v + e)) - surface(u, max(0.001, v - e))
                var n = SIMD3(along.y * across.z - along.z * across.y, along.z * across.x - along.x * across.z, along.x * across.y - along.y * across.x)
                let length = (n * n).sum().squareRoot()
                n = abs(v - 0.5) > 0.45 ? SIMD3(0, 0, v > 0.5 ? 1 : -1) : n / length
                // Hair droops a little: gravity pulls the tips.
                let p = surface(u, v) + n * grow + SIMD3(0.1, -0.35, 0) * (grow * grow * 3)
                points.append(SCNVector3(p.x, p.y, p.z))
                normals.append(SCNVector3(n.x, n.y, n.z))
                places.append(CGPoint(x: p.x * 0.75 + (n.z > 0 ? 0 : 0.37), y: p.y * 0.75))
                if i < columns, j < rows {
                    let a = Int32(j * (columns + 1) + i), c = a + Int32(columns) + 1
                    corners += [a, a + 1, c + 1, a, c + 1, c]
                }
            }
        }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: points), SCNGeometrySource(normals: normals), SCNGeometrySource(textureCoordinates: places)],
                           elements: [SCNGeometryElement(indices: corners, primitiveType: .triangles)])
    }

    // MARK: Face

    private static func ball(_ size: SCNVector3, _ color: NSColor, glossy: Bool = true) -> SCNNode {
        let sphere = SCNSphere(radius: 1)
        sphere.segmentCount = 28
        let material = SCNMaterial()
        material.lightingModel = glossy ? .blinn : .lambert
        material.diffuse.contents = color
        if glossy {
            material.specular.contents = NSColor.white
            material.shininess = 0.7
        }
        sphere.materials = [material]
        let node = SCNNode(geometry: sphere)
        node.scale = size
        node.renderingOrder = 100 // in front of the fur
        return node
    }

    private func addEye(x: Double) {
        let eye = SCNNode()
        eye.position = SCNVector3(x, 0.27, 0.62)
        eye.addChildNode(Self.ball(SCNVector3(0.19, 0.19, 0.12), NSColor(srgbRed: 0.96, green: 0.96, blue: 0.94, alpha: 1)))
        let pupil = SCNNode()
        pupil.addChildNode(Self.ball(SCNVector3(0.095, 0.095, 0.05), NSColor(srgbRed: 0.06, green: 0.06, blue: 0.07, alpha: 1)))
        eye.addChildNode(pupil)
        pupils.append(pupil)
        figure.addChildNode(eye)
    }

    /// An open smile: the lower half of a dark ball with a flat top, and a tongue in it.
    private func addMouth() {
        let mouth = SCNNode()
        mouth.position = SCNVector3(-0.03, -0.03, 0.6)
        mouth.addChildNode(Self.halfBall(SCNVector3(0.22, 0.21, 0.09), NSColor(srgbRed: 0.13, green: 0.06, blue: 0.06, alpha: 1)))
        let tongue = Self.halfBall(SCNVector3(0.12, 0.08, 0.05), NSColor(srgbRed: 0.93, green: 0.36, blue: 0.4, alpha: 1))
        tongue.position = SCNVector3(0, -0.1, 0.05)
        mouth.addChildNode(tongue)
        figure.addChildNode(mouth)
    }

    private static func halfBall(_ size: SCNVector3, _ color: NSColor) -> SCNNode {
        let columns = 28, rows = 16
        var points: [SCNVector3] = [], normals: [SCNVector3] = [], corners: [Int32] = []
        for j in 0...rows {
            for i in 0...columns {
                let a = Double(i) * 2 * .pi / Double(columns), b = (Double(j) / Double(rows) - 0.5) * .pi
                let n = SCNVector3(cos(a) * cos(b), sin(b), -sin(a) * cos(b))
                points.append(SCNVector3(n.x, min(0, n.y), n.z))
                normals.append(n.y > 0 ? SCNVector3(0, 1, 0) : n)
                if i < columns, j < rows {
                    let p = Int32(j * (columns + 1) + i), q = p + Int32(columns) + 1
                    corners += [p, p + 1, q + 1, p, q + 1, q]
                }
            }
        }
        let shape = SCNGeometry(sources: [SCNGeometrySource(vertices: points), SCNGeometrySource(normals: normals)],
                                elements: [SCNGeometryElement(indices: corners, primitiveType: .triangles)])
        let material = SCNMaterial()
        material.lightingModel = .lambert
        material.diffuse.contents = color
        shape.materials = [material]
        let node = SCNNode(geometry: shape)
        node.scale = size
        node.renderingOrder = 100
        return node
    }
}

/// Draws a `Chef3D` into a layer, one frame at a time: nothing runs while he stands still.
@MainActor
final class ChefCanvas {
    let layer = CAMetalLayer()
    let chef: Chef3D
    private let renderer: SCNRenderer
    private let queue: MTLCommandQueue
    private var smooth: MTLTexture?, depth: MTLTexture?
    private static let samples = 4

    /// Nil on a Mac without Metal. `resolution` is in pixels per point; draw larger than needed when he comes closer.
    init?(side: CGFloat, resolution: CGFloat, hue: Double) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.queue = queue
        chef = Chef3D(hue: hue)
        renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = chef.scene
        renderer.pointOfView = chef.camera
        layer.device = device
        layer.pixelFormat = .bgra8Unorm_srgb
        layer.isOpaque = false
        layer.backgroundColor = nil
        layer.framebufferOnly = true
        layer.presentsWithTransaction = false
        layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        layer.contentsScale = resolution
        layer.drawableSize = CGSize(width: side * resolution, height: side * resolution)
        layer.actions = ["position": NSNull(), "transform": NSNull(), "bounds": NSNull(), "contents": NSNull()]
    }

    private func texture(_ format: MTLPixelFormat, side: Int) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: side, height: side, mipmapped: false)
        d.textureType = .type2DMultisample
        d.sampleCount = Self.samples
        d.usage = .renderTarget
        d.storageMode = .private
        return layer.device?.makeTexture(descriptor: d)
    }

    func draw(_ pose: ChefPose) {
        chef.show(pose)
        let side = Int(layer.drawableSize.width)
        if smooth == nil { (smooth, depth) = (texture(layer.pixelFormat, side: side), texture(.depth32Float, side: side)) }
        guard let smooth, let depth, let drawable = layer.nextDrawable(), let commands = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = smooth
        pass.colorAttachments[0].resolveTexture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        renderer.render(atTime: CACurrentMediaTime(), viewport: CGRect(x: 0, y: 0, width: side, height: side), commandBuffer: commands, passDescriptor: pass)
        commands.present(drawable)
        commands.commit()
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
    private static let side: CGFloat = 120
    private static let center = CGPoint(x: 42, y: 40)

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

    func show(_ p: ChefPose) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let lift = CGFloat(p.lift)
        canvas.draw(p)
        canvas.layer.position = CGPoint(x: Self.center.x, y: Self.center.y - lift * 34)
        canvas.layer.transform = CATransform3DMakeScale(1 + lift * 0.5, 1 + lift * 0.5, 1)
        let spread = 1 + lift * 0.45 + CGFloat(p.squash) * 0.5
        shadow.position = CGPoint(x: Self.center.x + 1 + lift * 26, y: Self.center.y + 31 + lift * 34)
        shadow.transform = CATransform3DMakeScale(spread, spread, 1)
        shadow.opacity = Float(1 - lift * 0.6)
        CATransaction.commit()
    }
}
