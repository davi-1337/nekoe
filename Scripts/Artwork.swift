import AppKit

@main struct Artwork {
    static func surface(_ width: Int, _ height: Int) -> CGContext {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .none
        return ctx
    }

    static func color(_ value: Ink) -> CGColor {
        CGColor(srgbRed: CGFloat(value >> 16 & 255)/255, green: CGFloat(value >> 8 & 255)/255,
                blue: CGFloat(value & 255)/255, alpha: 1)
    }

    static func icon(_ size: Int) -> CGImage {
        let context = surface(size, size)
        let unit = CGFloat(size) / 1024
        context.scaleBy(x: unit, y: unit)
        let rect = CGRect(x: 92, y: 92, width: 840, height: 840)
        let outline = CGPath(roundedRect: rect, cornerWidth: 192, cornerHeight: 192, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -9*unit), blur: 18*unit, color: color(0xe6a59a))
        context.addPath(outline)
        context.setFillColor(color(0xf9a780))
        context.fillPath()
        context.restoreGState()
        context.addPath(outline)
        context.clip()
        let colors = [color(0xffc3b6), color(0xffe1b2), color(0xfff5ce)]
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                  colors: colors as CFArray, locations: [0,0.62,1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 932), end: CGPoint(x: 0,y: 92), options: [])

        var mark = Grid(29, 29)
        Mascot.draw(&mark, at: 4, 5, dark: false, mood: .resting, frame: 2, justHead: true)
        let palette: [Character: Ink] = ["#": 0x593042, "t": 0x358980, "T": 0x7ce0c2, "y": 0xffb847, "w": 0xfffae1]
        mark.sprite([
            "....#TTTTTTyyyTTTTTT#....", "....#ttttt#ywy#ttttt#....",
            "...#Tt#####yyy#######....", "..#Tt#.....###...........", "..###...................."
        ], palette, x: 2, y: 20)
        mark.star(14, 4, 0xfffcf0, 2)
        mark.star(4, 8, 0xfffef2, 1)
        mark.star(24, 7, 0xfffef2, 1)
        context.draw(mark.image(), in: rect)
        context.addPath(outline)
        context.setStrokeColor(color(0xffedde))
        context.setLineWidth(16)
        context.strokePath()
        return context.makeImage()!
    }

    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func png(_ image: CGImage, name: String) throws {
            let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
            try data.write(to: folder.appendingPathComponent(name))
        }
        if CommandLine.arguments.contains("--frames") {
            for i in 0..<72 {
                let ctx = surface(896, 316)
                let full = CGRect(x: 0, y: -36, width: 896, height: 352)
                ctx.draw(Rooftop.base, in: full)
                ctx.draw(Rooftop.actors(i, (43..<59).contains(i) ? .happy : .resting, comet: i-29), in: full)
                try png(ctx.makeImage()!, name: String(format: "%03d.png", i))
            }
        } else {
            for size in [16,32,128,256,512] {
                let name = "icon_\(size)x\(size)"
                try png(icon(size), name: name + ".png")
                try png(icon(size * 2), name: name + "@2x.png")
            }
        }
    }
}
