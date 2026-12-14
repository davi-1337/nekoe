import AppKit

enum Rooftop {
    static let width = 224
    static let height = 88

    private static func sky(_ grid: inout Grid) {
        // A bright morning after rain, with a little warm haze at the horizon.
        var dice = Dice()
        let keys: [(Int, Ink)] = [
            (0, 0x71bfe5), (18, 0x9bdff0), (33, 0xc7eee9),
            (46, 0xffedca), (59, 0xffc9b8), (88, 0xe5a2aa)
        ]
        for (low, high) in zip(keys, keys.dropFirst()) {
            for y in low.0..<high.0 {
                let t = Double(y - low.0) / Double(high.0 - low.0)
                let base = Grid.blend(low.1, high.1, t)
                for x in 0..<width {
                    let r = hypot(Double(x-139), Double(y-20))
                    let sun = r < 11 ? (r < 10.3 ? Ink(0xfffbe2) : Ink(0xffdc93)) :
                        Grid.blend(base, 0xffedb4, exp(-r*r/390))
                    grid.dot(x,y, sun)
                }
            }
        }
        func cloud(_ left: Int, _ y: Int, _ bumps: [(Int,Int)]) {
            let span = bumps.map { $0.0 + $0.1 }.max()!
            for x in 0...span {
                var h = 0.0
                for (center, radius) in bumps {
                    let d = x-center
                    let inside = radius*radius - d*d
                    if inside > 0 { h = max(h, sqrt(Double(inside))) }
                }
                let rise = Int(h * 0.8)
                let shadow = max(0, rise - 3 - dice.pick(2))
                if rise > 0 {
                    grid.rect(left+x, y-rise, 1, rise, 0xfff8e3)
                    grid.rect(left+x, y-shadow, 1, shadow, x%15 < 7 ? 0xffe5d6 : 0xffe9dd)
                    if rise > 7 { grid.rect(left+x, y-2, 1, 2, 0xf9d4dc) }
                }
            }
            for _ in 0...5 {
                grid.rect(left+dice.pick(span)-5, y + dice.pick(6)-3, dice.pick(12)+3, 1, 0xfff9e6)
            }
        }
        cloud(15, 31, [(5,4),(14,7),(25,12),(39,6),(50,4)])
        cloud(101, 36, [(5,4),(11,6),(24,9),(34,6),(42,3)])
        cloud(139, 29, [(4,3),(15,7),(27,10),(34,15),(47,12),(58,5),(70,6)])
        for _ in 0..<15 {
            grid.rect(35 + dice.pick(144), 39 + dice.pick(9), dice.pick(23) + 4, 1, 0xfff2d1)
        }
        // A tiny high-altitude contrail.
        for x in 69..<110 {
            let y = 17 - (x-69)/3
            grid.dot(x,y,0xfffdf1, alpha: Double(x-69)/43)
        }
        grid.rect(109,3,4,1,0xfffcdb)
        grid.dot(110,2,0xfffcdb)
    }

    private static func mountains(_ grid: inout Grid) {
        var dice = Dice()
        for x in 0..<width {
            let d = abs(x-87), t = Double(d)
            let top = 31 + Int(0.71 * t - 0.0046 * t * t) + dice.pick(2)
            if d < 62 {
                let snowLine = 40 + d / 4 + dice.pick(3) + (x % 5 == 1 ? 2 : 0)
                let offset = x - 86
                for y in top...max(63, top) {
                    let f = offset * 2 / max(1, y-29)
                    let shadow = (f < -1 || f == 1) && offset < y - 31
                    let ridge: Ink = shadow ? 0x8095cc : 0x98b8e2
                    let snow: Ink = shadow ? 0xc6daf2 : 0xfffdf5
                    let c: Ink = y <= snowLine ? snow : (y < snowLine + 3 ? 0x92abd7 : ridge)
                    grid.dot(x, y, Grid.blend(c, 0xffc1ba, Double(y - 38) * 0.018))
                }
            }
        }
        grid.rect(81, 32, 12, 4, 0xfffdf5)
        grid.rect(83, 31, 9, 2, 0xfffdf5)
        grid.rect(82, 33, 7, 1, 0xc6daf2)
        grid.line(87, 34, 83, 39, 0xc6daf2)
        for band in 0...1 {
            for x in 0..<width {
                let a = Double(x + 13 * band)
                let y = 50 + 6 * band + Int(sin(a / 12) * 3 + cos(a / 6) * 2 + sin(a / 36)*4)
                let c: Ink = band == 0 ? 0x91bec4 : 0x6aada9
                let dx = dice.pick(2)
                grid.rect(x, y + dx, 1, 25, c)
                if dice.pick(9) == 0 { grid.dot(x, y + dx, 0xd4dfb8) }
            }
        }
    }

    private static func town(_ grid: inout Grid) {
        var dice = Dice()
        // Copper roofs and apartment windows. One train crosses in the distance.
        for i in 0..<68 {
            let x = dice.pick(width), w = dice.pick(8)+4, y = 52 + dice.pick(14)
            let color: Ink = [0xb18ba1, 0x847f9f, 0xe6acac, 0xefa797][i%4]
            grid.rect(x, y, w, 21, color)
            grid.rect(x, y, w, 1, 0xffe0c1)
            if dice.pick(3) == 0 { grid.rect(x+1, y-2, 2, 2, color) }
            for row in stride(from: y+2, to: 75, by: 3) {
                for col in stride(from: x+1, to: x+w-1, by: 3) {
                    guard dice.pick(3) != 0 else { continue }
                    grid.rect(col, row, 2, 1, [0xfffee8, 0xffd392, 0xaee4e6, 0x746288][dice.pick(4)])
                }
            }
        }
        let ink: Ink = 0x594165
        for i in 0...2 {
            let y = 40 + 8*i, w = 7 + 3*i
            grid.rect(43-w/2, y, w+1, 10, ink)
            grid.rect(44-w/2, y+3, w-1, 3, 0xf18556)
            for dx in stride(from: 1, to: w, by: 3) {
                grid.rect(43-w/2+dx, y+3, 1, 3, ink)
                grid.dot(44-w/2+dx, y+3, 0xffd578)
            }
            for j in 0...w {
                let shift = min(4, j * 4 / w)
                for sign in [-1, 1] {
                    grid.rect(43 + j*sign, y-3+shift, 1, 2, ink)
                    grid.dot(43 + j*sign, y-4+shift, 0xa96879)
                }
            }
            grid.line(42-w, y, 44+w, y, ink)
        }
        grid.line(43, 26, 43, 38, ink)
        for y in [29,31,33,35] { grid.rect(42, y, 3, 1, ink) }
        grid.dot(43, 26, 0xffbaa2)
        for x in 8...220 {
            let a = Double(x - 126)
            let y = 41 - Int(a*a / 545)
            if x > 109 { grid.dot(x, y, ink); grid.dot(x, y + 3, 0x786382) }
        }
        for x in [109,190] {
            let y = x == 109 ? 41 : 33
            grid.rect(x, y-3, 2, 45, ink)
            grid.rect(x-5, y, 12, 1, ink)
            grid.rect(x-4, y+3, 10, 1, ink)
            for n in [-4,-2,3,5] { grid.rect(x+n, y-1, 1, 2, ink) }
        }
        for x in stride(from: -4, to: 238, by: 22) {
            let y = 65 + dice.pick(6)
            grid.rect(x, y, 22, 15, ink)
            for i in 0...4 { grid.rect(x-i, y+i, 22+2*i, 1, 0x916677) }
            if dice.pick(3) == 0 { grid.rect(x+4, y+5, 7, 4, 0xffd187) }
        }
    }

    private static func tree(_ grid: inout Grid) {
        var dice = Dice()
        let bark: Ink = 0x723c57
        for i in 0...8 {
            grid.line(i-4, 78, i+3, 32, bark)
            grid.line(i+3, 32, i+34, 8, bark)
            grid.line(i+3, 32, i-11, 6, bark)
        }
        grid.line(17, 28, 42, 22, bark)
        grid.line(26, 26, 37, 19, bark)
        for corner in 0...1 {
            for _ in 0..<(corner == 0 ? 200 : 105) {
                let x = dice.pick(corner == 0 ? 72 : 46)
                let y = dice.pick(35) - x / 3 - 3
                let left = corner == 0 ? x-5 : width-x
                let palette: [Ink] = [0xb54168, 0xd65b7f, 0xe56d8c, 0xfa90a4, 0xffb9b4, 0xffdccf]
                let tint = min(4, max(0, dice.pick(4) + y/11))
                grid.rect(left, y, 6, 3, palette[tint])
                for _ in 0..<5 {
                    grid.rect(left+dice.pick(10)-3, y+dice.pick(5)-1, 2, 1, palette[tint+dice.pick(2)])
                }
            }
        }
        for i in [0,1] {
            let x = i == 0 ? 22 : 10, y = i == 0 ? 28 : 37
            grid.line(x, y-10, x, y+2, bark)
            for dy in -10...10 {
                for dx in -10...10 {
                    grid.dot(x+dx, y+dy+6, 0xff9259, alpha: exp(-Double(dx*dx + dy*dy) / 60) * 0.24)
                }
            }
            grid.sprite([
                "..#####..", ".#ooooo#.", "#roaoaor#", "#roaaaoo#", "#roaaaoo#",
                "#roaaaoo#", "#roaoaor#", ".#rooor#.", "..#####..", "....o....",
                "...rrr..."
            ], ["#": bark, "o":0xff934a, "r":0xe34340, "a":0xffdb7c], x: x-4, y: y+1)
        }
    }

    static let base: CGImage = {
        var grid = Grid(width, height)
        sky(&grid)
        mountains(&grid)
        town(&grid)
        tree(&grid)
        grid.rect(0, 74, width, 14, 0xfff8ed)
        grid.rect(0, 74, width, 1, 0xffce93)
        grid.rect(0, 75, width, 2, 0xf99b73)
        grid.rect(0, 77, width, 1, 0xc26b6f)
        grid.rect(0, 78, width, 1, 0x8e495c)
        for x in stride(from: -3, to: width, by: 12) {
            grid.line(x, 75, x+3, 77, 0xac5c61)
        }
        return grid.image()
    }()

    static func actors(_ frame: Int, _ mood: Mascot.Mood, comet: Int = -1) -> CGImage {
        var grid = Grid(width, height)
        for (i, shift) in [0, 8, 16].enumerated() {
            let x = 123 - shift
            let y = 13 + abs(i-1) * 3
            let dy = (frame/3+i)%6 < 2 ? 0 : 1
            grid.line(x-2,y-dy,x,y+1,0x7c6685)
            grid.line(x,y+1,x+2,y-dy,0x7c6685)
        }
        for (i, pos) in [(61,16),(104,9),(116,31),(153,13),(177,26),(79,20),(158,34)].enumerated() {
            let phase = (frame + i*7) % 32
            grid.star(pos.0, pos.1, i%3 == 1 ? 0xfffcec : 0xfffdf9, phase < 2 ? 2 : phase < 8 ? 1 : 0)
        }
        if comet >= 0 && comet < 23 {
            for dx in 0..<17 {
                let x = 172 - comet * 5 + dx
                let y = 3 + comet * 2 - dx * 2 / 5
                grid.dot(x, y, Grid.blend(0xfff2b1, 0xffc262, Double(dx)/17))
            }
            grid.star(172 - comet * 5, 3 + comet * 2, 0xfff6cc, 2)
        }
        var dice = Dice()
        for i in 0...13 {
            let f = (frame + dice.pick(144)) % 144
            let angle = Double(f+i) / 7
            let y = f / 2 + 4
            let x = (dice.pick(width) + Int(4*sin(angle)) + f/3) % width
            grid.dot(x, y, i % 2 == 0 ? 0xfa7291 : 0xea6582)
            grid.dot(x+1, y+Int(sin(angle)*1.5), 0xffafbc)
        }
        grid.rect(124, 74, 61, 1, 0xb46061)
        Mascot.draw(&grid, at: 132, 50, dark: true, mood: mood, frame: frame)
        Mascot.draw(&grid, at: 155, 50, dark: false, mood: mood, frame: frame)
        if mood == .happy {
            grid.sprite([".##.##.","#######","#######",".#####.","..###..","...#..."],
                        ["#":0xf44068], x: 151, y: 43-frame%8/3)
        } else if mood == .speaking {
            for i in 0...3 {
                let h = [1,3,7,5,2][(frame+i)%5]
                grid.rect(179+i*3, 53-h/2, 2, h, 0x55bdab)
            }
        } else if mood == .thinking {
            for i in 0..<3 where frame%12 >= i*3 {
                grid.rect(150+i*4, 46, 2, 2, 0xffdc8c)
            }
        }
        return grid.image()
    }
}
