import AppKit

// Draw in integer coordinates so the same little actors can live in the
// menu bar, the meter and the rooftop. The only asset is this source file.
typealias Ink = UInt32

struct Grid {
    let width, height: Int
    var pixels: [Ink]

    init(_ width: Int, _ height: Int) {
        self.width = width
        self.height = height
        pixels = .init(repeating: 0, count: width * height)
    }

    static func blend(_ a: Ink, _ b: Ink, _ mix: Double) -> Ink {
        let f = max(0, min(256, Int(mix * 256)))
        func channel(_ shift: Int) -> Ink {
            let start = Int(a >> shift & 255), end = Int(b >> shift & 255)
            return Ink((start * (256 - f) + end * f) / 256) << shift
        }
        return channel(16) | channel(8) | channel(0)
    }

    mutating func dot(_ x: Int, _ y: Int, _ color: Ink, alpha: Double = 1) {
        guard x >= 0, y >= 0, x < width, y < height else { return }
        let i = y * width + x
        let tint = alpha >= 1 ? color : Self.blend(pixels[i], color, alpha)
        pixels[i] = 0xff000000 | tint
    }

    mutating func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: Ink) {
        guard w > 0, h > 0 else { return }
        for j in y..<(y+h) {
            for i in x..<(x+w) { dot(i, j, color) }
        }
    }

    mutating func line(_ x: Int, _ y: Int, _ endX: Int, _ endY: Int, _ color: Ink) {
        let distance = max(abs(x - endX), abs(y - endY), 1)
        for i in 0...distance {
            dot(x + (endX - x) * i / distance, y + (endY - y) * i / distance, color)
        }
    }

    mutating func sprite(_ rows: [String], _ palette: [Character: Ink],
                         x: Int, y: Int, mirror: Bool = false) {
        for (dy, row) in rows.enumerated() {
            for (dx, code) in row.enumerated() {
                if let color = palette[code] {
                    dot(x + (mirror ? row.count - 1 - dx : dx), y + dy, color)
                }
            }
        }
    }

    mutating func star(_ x: Int, _ y: Int, _ color: Ink, _ size: Int = 1) {
        rect(x, y - size, 1, 2 * size + 1, color)
        rect(x - size, y, 2 * size + 1, 1, color)
        if size >= 3 { rect(x - 1, y - 1, 3, 3, color) }
    }

    func image() -> CGImage {
        let data = pixels.withUnsafeBytes { Data($0) }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: info),
                       provider: CGDataProvider(data: data as CFData)!, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)!
    }
}

struct Dice {
    private var seed: UInt64 = 112049
    mutating func pick(_ n: Int) -> Int {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Int((seed >> 32) % UInt64(n))
    }
}

enum Mascot {
    enum Mood { case resting, speaking, thinking, happy }

    // Maru, an orange tabby in a teal scarf. Sora wears a little red bell.
    static let tabby: [Character: Ink] = [
        "#": 0x593042, ">": 0xb65132, "+": 0xe5783c, "o": 0xffad53,
        "^": 0xffd68d, "i": 0xff8280, "a": 0x592f38, "w": 0xfff5dc,
        "c": 0xffb7a2, "s": 0xefd0b2, "b": 0x1a374f, "k": 0xfff5dc,
        "t": 0x1b978b, "T": 0x63ebc7, "y": 0xffcd57, "m": 0xf98a87
    ]
    static let tuxedo: [Character: Ink] = [
        "#": 0x432f54, ">": 0x55416c, "+": 0x5a507e, "o": 0x746797,
        "^": 0xa195c4, "i": 0xd77688, "a": 0x44213f, "w": 0xf9f3ed,
        "c": 0xe9909b, "s": 0xd9ced4, "b": 0x0a0e1f, "k": 0xffd477,
        "t": 0xb52e44, "T": 0xfd5b60, "y": 0xffd360, "m": 0xffb0ac
    ]
    static let head = [
        "...##...........##...",
        "..#^o#.........#o^#..",
        "..#oi^#..###..#^io#..",
        "..#oii^##^o^##^iio#..",
        "..#oi^^o>o>o>o^^io#..",
        "..#o^ooo+o+o+ooo^o#..",
        ".#^ooooooooooooooo^#.",
        ".#o+ooooooooooooo+o#.",
        "#^oooo##ooooo##oooo^#",
        "#o+ooo#kooooo#kooo+o#",
        "#+ooow##wwwww##wooo+#",
        "#owccwwwwwawwwwwccwo#",
        ".#wwwwwwawawawwwwww#.",
        "..#+wwwwwawawwwwws#..",
        "...##sswwwwwwwss##...",
        ".....###########....."
    ]
    static let body = [
        "..#oTTTTTTTTTTTTT+#..",
        "..#+ttttTTyyttTtt>#..",
        "..#TTTTTTyyyyTTTT+#..",
        "..#tttttttyyttttt>#..",
        "#oo>oowwwwwwwwwo+oo+#",
        "#o+ooowwwwwwwwwo>oo+#",
        "#ooooowwwwwwwwwwooo+#",
        "#+ooo#owwwwwwww#oo+>#",
        "#+oow#owwwwwwww#wwo>#",
        ".#wwww#sss##sss#www#.",
        "..####.###..###.###.."
    ]

    static func draw(_ grid: inout Grid, at x: Int, _ y: Int, dark: Bool,
                     mood: Mood, frame: Int, justHead: Bool = false) {
        let palette = dark ? tuxedo : tabby
        let time = frame + (dark ? 27 : 0)
        let lift = time % 26 == 22 || time % 26 == 23 || time % 26 == 24
        let top = y - (lift && !justHead ? 1 : 0)
        if !justHead {
            let tip = (time / 6) % 4
            let tail = [
                "............................",
                "............................",
                ".......................###..",
                "......................#^oo#.",
                "......................#wo+#.",
                ".....................#ooo+#.",
                "....................#o+>o+#.",
                "...................#ooo+o#..",
                ".................##o>ooo#...",
                ".................#ooo###....",
                "..................###......."
            ]
            grid.sprite(tail, palette, x: x - (dark ? 7 : 0), y: y + 14, mirror: dark)
            if tip == 1 || tip == 2 {
                let pos = dark ? x - 4 : x + 24
                grid.rect(pos - 1, y + 15, 3, 1, palette["#"]!)
                grid.rect(pos - 1, y + 16, 3, 1, palette["^"]!)
                grid.dot(pos, y + 17, palette["w"]!)
            }
            grid.sprite(body, palette, x: x, y: y + 14)
        }
        grid.sprite(head, palette, x: x, y: top)
        let closed = mood == .happy || (time % 47 == 45 || time % 47 == 46)
        if closed {
            for i in [6,13] {
                grid.rect(x+i, top+8, 2, 2, palette["o"]!)
                grid.rect(x+i, top+10, 2, 1, palette["w"]!)
                grid.rect(x+i-1, top+9, 4, 1, palette["#"]!)
                if mood == .happy { grid.rect(x+i, top+8, 2, 1, palette["#"]!) }
            }
        }
        if mood == .speaking && time % 4 < 2 {
            grid.rect(x + 9, top + 12, 3, 2, palette["a"]!)
            grid.rect(x + 10, top + 13, 1, 1, palette["m"]!)
        }
    }

    static func face(_ mood: Mood, _ frame: Int) -> CGImage {
        var grid = Grid(21, 16)
        draw(&grid, at: 0, 0, dark: false, mood: mood, frame: frame, justHead: true)
        return grid.image()
    }
}
