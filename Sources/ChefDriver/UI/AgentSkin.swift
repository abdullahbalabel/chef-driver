import AppKit
import CoreImage

/// An agent's look on screen: the icon on its cursor and its accent colour (name pill, halo, glow, rings, trail).
///
/// Chef, the default agent, keeps the original icon and the light blue accent. Any other name gets the same
/// icon in its own colour (a stable hue worked out from the name), or its own picture: a PNG at
/// `~/Library/Application Support/ChefDriver/skins/<name>.png`, or the file given with `--skin <file.png>`.
enum AgentSkin {
    /// The hue of the original green icon (0...1), the starting point for every other agent's colour.
    private static let baseHue: CGFloat = 0.27

    static func apply(name: String, skinPath: String?) {
        let isDefault = name.caseInsensitiveCompare(AgentIdentity.defaultName) == .orderedSame
        let degrees = isDefault ? 0 : hueDegrees(for: name)
        var image = customImage(name: name, path: skinPath)
        if image == nil {
            image = baseImage()
            if degrees != 0, let base = image, let moved = hueShifted(base, degrees: degrees) { image = moved }
        }
        AgentIdentity.skin = image
        if isDefault {
            AgentIdentity.accent = OverlayPalette.blue
        } else {
            let hue = (baseHue + CGFloat(degrees) / 360).truncatingRemainder(dividingBy: 1)
            AgentIdentity.accent = NSColor(hue: hue, saturation: 0.55, brightness: 1, alpha: 1)
        }
    }

    /// A stable colour turn (40...319 degrees) for a name, so the same agent always looks the same.
    static func hueDegrees(for name: String) -> Double {
        var hash: UInt64 = 1_469_598_103_934_665_603
        for byte in name.lowercased().utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return 40 + Double(hash % 280)
    }

    private static func baseImage() -> CGImage? {
        guard let data = Data(base64Encoded: AgentSkinData.chefPNGBase64, options: .ignoreUnknownCharacters) else { return nil }
        return decode(data)
    }

    private static func customImage(name: String, path: String?) -> CGImage? {
        var candidates: [URL] = []
        if let path, !path.isEmpty { candidates.append(URL(fileURLWithPath: (path as NSString).expandingTildeInPath)) }
        if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let safe = name.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
            candidates.append(support.appendingPathComponent("ChefDriver/skins/\(safe).png"))
        }
        for url in candidates {
            if let data = try? Data(contentsOf: url), let image = decode(data) { return image }
        }
        return nil
    }

    private static func decode(_ data: Data) -> CGImage? {
        NSBitmapImageRep(data: data)?.cgImage
    }

    private static func hueShifted(_ image: CGImage, degrees: Double) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIHueAdjust") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(degrees * .pi / 180, forKey: kCIInputAngleKey)
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: input.extent)
    }
}
