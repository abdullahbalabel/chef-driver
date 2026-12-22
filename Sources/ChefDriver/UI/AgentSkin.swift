import AppKit
import CoreImage

/// An agent's look on screen: the icon on its cursor and its accent colour (name pill, halo, glow, rings, trail).
///
/// The icon and the accent always match. Chef, the default agent, keeps the original green icon with a green
/// accent. Every other agent gets the same icon in its own colour from `palette`: the colour its name hashes to,
/// or the next free one when another agent that is running already has it, so agents on screen at the same time
/// never share a colour. An own picture is a PNG at `~/Library/Application Support/ChefDriver/skins/<name>.png`
/// or the file given with `--skin <file.png>`.
enum AgentSkin {
    /// Hue (degrees) of the original green icon and of Chef's accent.
    static let chefHue: Double = 97
    /// Hues for the other agents, well apart from each other and from green: coral, blue, purple, orange,
    /// magenta, cyan, gold, teal.
    static let palette: [Double] = [8, 212, 272, 30, 320, 185, 50, 160]

    @MainActor
    static func apply(name: String, skinPath: String?) {
        let isDefault = name.caseInsensitiveCompare(AgentIdentity.defaultName) == .orderedSame
        var paletteIndex = -1
        var hue = chefHue
        if !isDefault {
            let index = AgentRegistry.claimSlot(preferred: Int(stableHash(name) % UInt64(palette.count)), count: palette.count)
            paletteIndex = index
            hue = palette[index]
        }
        var image = customImage(name: name, path: skinPath)
        let isOwnPicture = image != nil
        if image == nil {
            image = baseImage()
            if hue != chefHue, let base = image, let moved = hueShifted(base, degrees: hue - chefHue) { image = moved }
        }
        AgentIdentity.skin = image
        AgentIdentity.figureHue = isOwnPicture || ProcessInfo.processInfo.environment["CHEF_CURSOR"] != nil ? nil : hue
        AgentIdentity.paletteIndex = paletteIndex
        AgentIdentity.hue = hue
        applyLook()
    }

    /// The agent's colour in the look the user chose.
    @MainActor
    static func applyLook() {
        let hue = AgentIdentity.hue
        AgentIdentity.accent = CalmLook.isOn ? CalmLook.accent(hue: hue, dark: CalmLook.isDark) : NSColor(hue: CGFloat(hue / 360), saturation: 0.62, brightness: 0.97, alpha: 1)
    }

    /// The colour an agent with this name most likely gets (the bar shows it before the agent runs).
    static func hue(for name: String, taken: [Double]) -> Double {
        let first = Int(stableHash(name) % UInt64(palette.count))
        return (0..<palette.count).map { palette[(first + $0) % palette.count] }.first { !taken.contains($0) } ?? palette[first]
    }

    private static func stableHash(_ name: String) -> UInt64 {
        var hash: UInt64 = 1_469_598_103_934_665_603
        for byte in name.lowercased().utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return hash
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
