import SwiftUI

/// Pocket-sized badges, drawn on the same grid as Maru and Sora.
struct Stamp: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Pixel(Self.paint(name), 1.5).accessibilityHidden(true) }

    private static let colors: [Character: Ink] = [
        "#": 0x634060, "V": 0x9c81bd, "v": 0xd8b8eb, "T": 0x328580, "t": 0x85d6bd,
        "a": 0x6bbbcf, "b": 0xb2edeb, "s": 0xfff7e6, "Y": 0xe08045, "y": 0xffcb63,
        "P": 0xbf5777, "p": 0xff9faa, "w": 0xfffefe
    ]
    static func paint(_ name: String) -> CGImage {
        var canvas = Grid(14, 14)
        let rows: [String]
        switch name {
        case "globe":
            rows = [
                ".....####.....", "...##abba##...", "..#tttaabbb#..", ".#tttTbbawwb#.",
                ".#tTTbbbbaab#.", "#btTabbbtttab#", "#baattbttTTTa#", "#aaaattbtTaba#",
                "#aabbtTbbbaaT#", ".#abbtTabbaT#.", ".#aaaTTabaaT#.", "..#aaaaaaaT#..",
                "...##aaaa##...", ".....####....."
            ]
        case "wand.and.stars":
            rows = [
                ".........Y....", "..P.....YyY...", ".PpP...YysyY..", "..P..YYyysyyYY",
                "......YyyyyyY.", ".......YyyYY..", "......##YyY...", ".....#vp#Y..P.",
                "....#vsV#..PpP", "...#vvV#....P.", "..#vvV#.......", ".#vvV#........",
                ".#VV#.........", "..##.........."
            ]
        case "keyboard":
            rows = [
                "..............", "..............", ".############.", "#ssssssssssss#",
                "#svvsvvsvvsvv#", "#sVVsvVsVVsvV#", "#ssssssssssss#", "#sVVsvVsVVsvV#",
                "#ssssssssssss#", "#sVsvvvvvvsVV#", "#vvvvvvvvvvvv#", ".############."
            ]
        case "mic":
            rows = [
                ".....####.....", "....#sppp#....", "....#sppP#....", "....#sppp#....",
                "....#pppP#....", "..#.#pppp#.#..", "..#.#pppP#.#..", "..#..#PP#..#..",
                "...#..##..#...", "....##..##....", "......##......", "......##......",
                "....######...."
            ]
        case "text.cursor":
            rows = [
                "...##....##...", ".....####.....", "......##......", ".####.##.####.",
                ".#tt#.##.#tt#.", ".#bb#.##.#bb#.", ".#bb#.##.#bb#.", ".#bb#.##.#bb#.",
                ".#bb#.##.#bb#.", ".####.##.####.", "......##......", ".....####.....",
                "...##....##..."
            ]
        case "sparkles":
            rows = [
                "......Y.......", ".....YyY....P.", ".....YyY...PpP", "....YysyY...P.",
                "..YYyysyyYY...", ".YyysysyyyyY..", "..YYyysyyYY...", "....YysyY.....",
                ".....YyY...V..", "..P..YyY..VvV.", ".PpP..Y..VvvvV", "..P.......VvV.",
                "...........V.."
            ]
        default:
            rows = [
                "..............", "..##########..", ".#ssssssssss#.", ".#ssbttbbbbb#.",
                ".#sbbbbbbbbb#.", ".#sb##bb##bb#.", ".#sbbbbbbbbb#.", ".#sbttbbttbb#.",
                ".#bbbbbbbbbb#.", ".#tttttttttt#.", "..##ttt#####..", "....#t#.......",
                "....##........"
            ]
        }
        canvas.sprite(rows, colors, x: 0, y: 0)
        return canvas.image()
    }
}
