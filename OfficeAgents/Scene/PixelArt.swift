import AppKit
import SpriteKit

struct PixelCanvas {
    let width: Int
    let height: Int
    var pixels: [UInt32]
    init(_ width: Int, _ height: Int) {
        self.width = width; self.height = height
        pixels = Array(repeating: 0, count: width * height)
    }
    mutating func dot(_ x: Int, _ y: Int, _ c: UInt32) {
        if x >= 0 && x < width && y >= 0 && y < height { pixels[y * width + x] = c }
    }
    mutating func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: UInt32) {
        guard w > 0, h > 0 else { return }
        for yy in max(0,y)..<max(0,min(height,y+h)) {
            for xx in max(0,x)..<max(0,min(width,x+w)) { dot(xx,yy,c) }
        }
    }
    mutating func line(_ a: CGPoint, _ b: CGPoint, _ c: UInt32) {
        var x = Int(a.x.rounded()), y = Int(a.y.rounded())
        let x2 = Int(b.x.rounded()), y2 = Int(b.y.rounded())
        let dx = abs(x2-x), dy = -abs(y2-y), sx = x < x2 ? 1 : -1, sy = y < y2 ? 1 : -1
        var e = dx + dy
        while true {
            dot(x,y,c)
            if x == x2 && y == y2 { break }
            let e2 = 2 * e
            if e2 >= dy { e += dy; x += sx }
            if e2 <= dx { e += dx; y += sy }
        }
    }
    mutating func poly(_ pts: [CGPoint], _ c: UInt32) {
        guard pts.count >= 3 else { return }
        let low = max(0,Int(pts.map(\.y).min()!.rounded(.down)))
        let high = min(height-1,Int(pts.map(\.y).max()!.rounded(.up)))
        guard low <= high else { return }
        for y in low...high {
            let scan = CGFloat(y) + 0.5
            var cuts: [CGFloat] = []
            for i in pts.indices {
                let a = pts[i], b = pts[(i+1) % pts.count]
                if (a.y <= scan && b.y > scan) || (b.y <= scan && a.y > scan) {
                    cuts.append(a.x + (scan-a.y) * (b.x-a.x) / (b.y-a.y))
                }
            }
            cuts.sort()
            if cuts.count >= 2 {
                for k in stride(from: 0, to: cuts.count-1, by: 2) {
                    let l = max(0,Int(ceil(cuts[k]))), r = min(width-1,Int(floor(cuts[k+1])))
                    if l <= r { for x in l...r { dot(x,y,c) } }
                }
            }
        }
    }
    mutating func ellipse(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: UInt32) {
        guard w > 0 && h > 0 else { return }
        for yy in 0..<h {
            for xx in 0..<w {
                let a = (Double(xx)+0.5-Double(w)/2)/(Double(w)/2)
                let b = (Double(yy)+0.5-Double(h)/2)/(Double(h)/2)
                if a*a+b*b <= 1 { dot(x+xx,y+yy,c) }
            }
        }
    }
    func texture() -> SKTexture {
        var bytes = [UInt8]()
        bytes.reserveCapacity(width*height*4)
        for p in pixels {
            bytes.append(UInt8((p >> 16) & 255)); bytes.append(UInt8((p >> 8) & 255))
            bytes.append(UInt8(p & 255)); let alpha = (p >> 24) & 255
            bytes.append(p == 0 ? 0 : UInt8(alpha == 0 ? 255 : alpha))
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: width*4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let t = SKTexture(cgImage: image)
        t.filteringMode = .nearest
        return t
    }
}

func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255)/255, green: CGFloat((hex >> 8) & 255)/255,
            blue: CGFloat(hex & 255)/255, alpha: 1)
}

enum OfficeArt {
    /// Canvas com folga para a ala sul modular (até y 23.6);
    /// o Fit enquadra só o conteúdo da planta da empresa.
    static let size = CGSize(width: 1040, height: 720)
    static func project(_ x: Double, _ y: Double, _ z: Double = 0) -> CGPoint {
        point(520 + 16*(x-y), 210 + 8*(x+y) - z)
    }
    /// Camada de fundo da cena: pisos, parede externa norte com
    /// janelas e prédios atrás de Marketing/Financeiro, parede
    /// esquerda com quadro e divisórias internas. A divisória de
    /// vidro entre os anexos norte e o escritório fica em
    /// glassOverlay(), desenhada na frente das mesas dos anexos.
    static func floor(rooms: [CompanyRoom] = CompanyRoom.legacyDefault,
                      occupancy: [UUID: Int] = [:], principalCount: Int = 0) -> SKTexture {
        let layout = OfficeLayout(rooms: rooms, occupancy: occupancy, principalCount: principalCount)
        let hasWest = layout.room(atSlot: 0) != nil
        let hasNorthLeft = layout.room(atSlot: 1) != nil
        let hasNorthRight = layout.room(atSlot: 2) != nil
        var c = PixelCanvas(1040,720)
        let p = project
        // Base/laje da planta inteira (anexos norte y -4.6–0,
        // principal 17x12, Enfermaria x -3.9–0, y 8.6–12).
        func slab(_ a: CGPoint, _ b: CGPoint, _ col: UInt32) {
            c.poly([a,b,point(b.x,b.y+8),point(a.x,a.y+8)],col)
        }
        slab(p(21.8,0,0),p(21.8,12,0),0x382F36)         // leste Diretor/CEO
        slab(p(-3.9,12,0),p(21.8,12,0),0x593D37)        // sul
        if hasWest { slab(p(-6.5,-4.6,0),p(-6.5,1.8,0),0x2E3A40) } // oeste módulo
        slab(p(-6.5,1.8,0),p(-6.5,7.2,0),0x2E3A40)     // oeste TI
        slab(p(-6.5,7.2,0),p(0,7.2,0),0x3A3438)         // sul da TI
        slab(p(-3.9,8.6,0),p(-3.9,12,0),0x33413C)       // oeste Enfermaria
        c.line(point(p(-3.9,12,0).x,p(-3.9,12,0).y+3),point(p(17,12,0).x,p(17,12,0).y+3),0xA07050)
        c.line(point(p(17,-4.6,0).x,p(17,-4.6,0).y+3),point(p(17,12,0).x,p(17,12,0).y+3),0x725044)

        // ---- Pisos (antes das paredes) ----
        // Anexos norte ampliados: Marketing x 0–8.5, Financeiro
        // x 8.5–17, profundidade y -4.6–0 para as mesas respirarem.
        func annexFloor(_ x0: Double, _ x1: Double, _ base: UInt32, _ alt: UInt32,
                        y0: Double = -4.6, y1: Double = 0) {
            for xi in Int(x0.rounded(.down))..<Int(x1.rounded(.up)) {
                for yi in Int(y0.rounded(.down))..<Int(y1.rounded(.up)) {
                    let xx = max(Double(xi), x0), yy = max(Double(yi), y0)
                    let xe = min(Double(xi + 1), x1), ye = min(Double(yi + 1), y1)
                    guard xe > xx, ye > yy else { continue }
                    let shade = (xi + yi) % 2 == 0 ? base : alt
                    c.poly([p(xx,yy,0),p(xe,yy,0),p(xe,ye,0),p(xx,ye,0)],shade)
                }
            }
        }
        if let room = layout.room(atSlot: 1) {
            let colors = room.kind.floorColors
            annexFloor(0, 8.5, colors.0, colors.1)
        }
        if let room = layout.room(atSlot: 2) {
            let colors = room.kind.floorColors
            annexFloor(8.5, 17, colors.0, colors.1)
        }
        // Ala oeste: módulo opcional (esquerda do Marketing) e TI abaixo.
        if let room = layout.room(atSlot: 0) {
            let colors = room.kind.floorColors
            annexFloor(-6.5, 0, colors.0, colors.1, y0: -4.6, y1: 1.8)
        }
        // Ala sul modular: corredores e salas das duas fileiras.
        if layout.hasSouthWing {
            annexFloor(-3.9, 21.8, 0x6E6258, 0x7A6E62, y0: 12, y1: 13.2)
            if layout.hasSecondSouthRow {
                annexFloor(-3.9, 21.8, 0x6E6258, 0x7A6E62, y0: 17.8, y1: 19)
            }
            for index in OfficeLayout.slots.indices where index >= 3 {
                guard let room = layout.room(atSlot: index),
                      let slot = layout.slot(for: room) else { continue }
                let colors = room.kind.floorColors
                annexFloor(slot.x0, slot.x1, colors.0, colors.1,
                           y0: slot.y0, y1: slot.y1)
            }
        }
        // Tapete na cor de destaque de cada setor: personalidade
        // da sala antes mesmo dos objetos dela.
        for room in layout.rooms {
            guard let slot = layout.slot(for: room) else { continue }
            let cx = slot.centerX, cy = (slot.y0 + slot.y1) / 2
            let rw = min(2.6, (slot.x1 - slot.x0) / 2 - 0.4)
            c.poly([p(cx-rw,cy-0.8,1),p(cx+rw,cy-0.8,1),p(cx+rw,cy+0.8,1),p(cx-rw,cy+0.8,1)],
                   room.kind.accentColor)
            c.poly([p(cx-rw+0.18,cy-0.62,1),p(cx+rw-0.18,cy-0.62,1),
                    p(cx+rw-0.18,cy+0.62,1),p(cx-rw+0.18,cy+0.62,1)],
                   room.kind.floorColors.1)
        }
        annexFloor(-6.5, 0, 0x4E6274, 0x586E80, y0: 1.8, y1: 7.2)
        // Sala do Diretor: à direita da sala de reuniões (x 17–21.8,
        // y 0–7.6), piso próprio e tapete.
        annexFloor(17, 21.8, 0x6E5A4E, 0x7A6656, y0: 0, y1: 7.6)
        // Sala do CEO: abaixo do Diretor (x 17–21.8, y 7.6–12).
        annexFloor(17, 21.8, 0x4E5E6E, 0x586A7A, y0: 7.6, y1: 12)
        // Piso principal em tábuas.
        for sum in 0...27 {
            for x in 0..<17 {
                let y = sum-x
                guard y >= 0 && y < 12 else { continue }
                let xx = Double(x), yy = Double(y)
                let shade: UInt32 = [0xA77450,0xAE7A54,0xA3704D,0xB17E57][(x*7+y*3+x*y)%4]
                c.poly([p(xx,yy,0),p(xx+1,yy,0),p(xx+1,yy+1,0),p(xx,yy+1,0)],shade)
                c.line(p(xx,yy,0),p(xx+1,yy,0),0x966444)
                if (x+y)%3 == 0 {
                    c.line(p(xx+0.12,yy+0.55,0),p(xx+0.65,yy+0.55,0),0xBB875D)
                }
            }
        }
        func rug(_ x: Double,_ y: Double) -> CGPoint { p(x,y,1) }
        // Tapetes: reuniões, café, descanso e Fiscal.
        c.poly([rug(12.0,1.4),rug(16.6,1.4),rug(16.6,6.8),rug(12.0,6.8)],0x483D48)
        c.poly([rug(12.2,1.6),rug(16.4,1.6),rug(16.4,6.6),rug(12.2,6.6)],0x477B79)
        for k in 0..<8 {
            let x = 12.5+Double(k)*0.55
            c.line(rug(x,1.8),rug(x,6.4),0x64938A)
        }
        c.poly([rug(8.2,8.7),rug(11.4,8.7),rug(11.4,11.6),rug(8.2,11.6)],0x4A3A30)
        c.poly([rug(8.4,8.9),rug(11.2,8.9),rug(11.2,11.4),rug(8.4,11.4)],0x9A7A52)
        for k in 0..<5 {
            let x = 8.7+Double(k)*0.55
            c.line(rug(x,9.1),rug(x,11.2),0xB08D5E)
        }
        c.poly([rug(0.7,8.6),rug(7.6,8.6),rug(7.6,11.6),rug(0.7,11.6)],0x4A3A44)
        c.poly([rug(0.9,8.8),rug(7.4,8.8),rug(7.4,11.4),rug(0.9,11.4)],0x8A6A72)
        for k in 0..<10 {
            let x = 1.2+Double(k)*0.62
            c.line(rug(x,9.0),rug(x,11.2),0xA8848C)
        }
        c.poly([rug(11.9,8.0),rug(16.7,8.0),rug(16.7,11.7),rug(11.9,11.7)],0x3A3040)
        c.poly([rug(12.1,8.2),rug(16.5,8.2),rug(16.5,11.5),rug(12.1,11.5)],0x5A4A6E)
        for k in 0..<8 {
            let x = 12.4+Double(k)*0.55
            c.line(rug(x,8.4),rug(x,11.3),0x7A6590)
        }
        // Piso da Enfermaria (anexo à esquerda do descanso).
        c.poly([rug(-3.9,8.6),rug(0,8.6),rug(0,12),rug(-3.9,12)],0x3E4A44)
        c.poly([rug(-3.7,8.8),rug(-0.2,8.8),rug(-0.2,11.8),rug(-3.7,11.8)],0x9DB8A6)
        for k in 0..<6 {
            let y = 9.1+Double(k)*0.45
            c.line(rug(-3.5,y),rug(-0.4,y),0xB5CCBA)
        }
        c.poly([rug(-2.15,9.7),rug(-1.75,9.7),rug(-1.75,10.9),rug(-2.15,10.9)],0xC65A5A)
        c.poly([rug(-2.5,10.1),rug(-1.4,10.1),rug(-1.4,10.5),rug(-2.5,10.5)],0xC65A5A)

        // ---- Parede externa norte (atrás de Marketing/Financeiro),
        // com janelas grandes e prédios da cidade atrás dos vidros.
        func north(_ x: Double, _ z: Double) -> CGPoint { p(x, -4.6, z) }
        // Parede norte só onde há módulo: encaixe vazio não ganha
        // parede nem janela fantasma.
        var northSegments: [(Double, Double, Double, Double)] = []
        if hasWest { northSegments.append((-6.5, 0, -5.9, -0.6)) }
        if hasNorthLeft { northSegments.append((0, 8.5, 0.6, 8.0)) }
        if hasNorthRight { northSegments.append((8.5, 17, 9.0, 16.4)) }
        for (segX0, segX1, _, _) in northSegments {
            c.poly([north(segX0,0),north(segX1,0),north(segX1,52),north(segX0,52)],0x2E4250)
            c.poly([north(segX0,52),north(segX1,52),north(segX1,48),north(segX0,48)],0x639094)
            c.poly([north(segX0,6),north(segX1,6),north(segX1,0),north(segX0,0)],0x22363F)
        }
        for (_, _, wx0, wx1) in northSegments {
            func panel(_ l: Double, _ r: Double, _ low: Double, _ high: Double) -> [CGPoint] {
                [north(l,low),north(r,low),north(r,high),north(l,high)]
            }
            // Moldura, céu em faixas e prédios distantes (tom claro)
            // atrás de prédios mais próximos (tom mais escuro).
            c.poly(panel(wx0-0.12,wx1+0.12,12,46),0x172D39)
            c.poly(panel(wx0,wx1,34,44),0xBFE3EA)
            c.poly(panel(wx0,wx1,24,34),0x93C6D4)
            c.poly(panel(wx0,wx1,14,24),0x76B6C2)
            var bx = wx0 + 0.15
            var k = 0
            while bx < wx1 - 0.3 {
                let bw = 0.55 + Double((k*3) % 3) * 0.22
                let top = 25 + Double((k*7+5) % 15)
                c.poly(panel(bx,min(wx1,bx+bw),14,top),0x8FB4C2)
                bx += bw + 0.12; k += 1
            }
            bx = wx0 + 0.05; k = 0
            while bx < wx1 - 0.3 {
                let bw = 0.7 + Double((k*5) % 3) * 0.28
                let top = 20 + Double((k*11+3) % 17)
                c.poly(panel(bx,min(wx1,bx+bw),14,top),k % 2 == 0 ? 0x4E7A90 : 0x5E8A9E)
                for row in 0..<4 {
                    let z = 17 + Double(row) * 4.5
                    if z + 1 < top {
                        c.line(north(bx+0.12,z),north(bx+0.24,z),0xF2DFA8)
                        if bx + bw > bx + 0.55 {
                            c.line(north(bx+0.42,z+2),north(bx+0.54,z+2),0xD8E8EA)
                        }
                    }
                }
                bx += bw + 0.18; k += 1
            }
            // Montantes dos vidros.
            var mx = wx0
            while mx <= wx1 + 0.01 {
                c.line(north(mx,14),north(mx,44),0x254651)
                mx += 1.85
            }
            c.line(north(wx0,29),north(wx1,29),0x254651)
            c.line(north(wx0,14),north(wx1,14),0xB6B39A)
            c.line(north(wx0,44),north(wx1,44),0x98A59A)
        }
        // Divisórias entre Design/Marketing (x=0) e Marketing/
        // Financeiro (x=8.5): vidro claro.
        for dividerX in [hasWest || hasNorthLeft ? 0.0 : nil,
                         hasNorthLeft || hasNorthRight ? 8.5 : nil].compactMap({ $0 }) {
            func mwall(_ y: Double, _ z: Double) -> CGPoint { p(dividerX, y, z) }
            c.poly([mwall(-4.6,0),mwall(0,0),mwall(0,38),mwall(-4.6,38)],0x3A4A55)
            c.poly([mwall(-4.6,12),mwall(0,12),mwall(0,34),mwall(-4.6,34)],0xA8C8BC)
            c.poly([mwall(-4.6,12),mwall(0,12),mwall(0,18),mwall(-4.6,18)],0x8AB0A0)
            c.line(mwall(-4.6,38),mwall(0,38),0xC8DCC8)
        }
        // Parede oeste da ala Design/TI e parede leste do Financeiro:
        // base sólida e vidro claro em cima.
        // Oeste: módulo (se houver) e TI obrigatória; leste do
        // encaixe norte-direito só se ele existir.
        var sideWalls: [(Double, Double, Double)] = [(-6.5, 1.8, 7.2)]
        if hasWest { sideWalls.append((-6.5, -4.6, 1.8)) }
        if hasNorthRight { sideWalls.append((17.0, -4.6, 0.0)) }
        for (sideX, sideY0, sideY1) in sideWalls {
            func swall(_ y: Double, _ z: Double) -> CGPoint { p(sideX, y, z) }
            c.poly([swall(sideY0,0),swall(sideY1,0),swall(sideY1,38),swall(sideY0,38)],0x2E4250)
            c.poly([swall(sideY0,14),swall(sideY1,14),swall(sideY1,34),swall(sideY0,34)],0x9FC4CE)
            c.poly([swall(sideY0,14),swall(sideY1,14),swall(sideY1,20),swall(sideY0,20)],0x7FA8B4)
            c.line(swall(sideY0,38),swall(sideY1,38),0x8AA7A0)
        }
        // Divisória Design/TI (y=1.8) e sul da TI (y=7.2): vidro claro.
        for (dividerY, tint) in [(1.8, UInt32(0xA9CBD2)), (7.2, UInt32(0x9FC4CE))] {
            func dwall(_ x: Double, _ z: Double) -> CGPoint { p(x, dividerY, z) }
            c.poly([dwall(-6.5,0),dwall(0,0),dwall(0,38),dwall(-6.5,38)],0x2C4A55)
            c.poly([dwall(-6.5,12),dwall(0,12),dwall(0,34),dwall(-6.5,34)],tint)
            c.poly([dwall(-6.5,12),dwall(0,12),dwall(0,18),dwall(-6.5,18)],0x86AEB8)
            c.line(dwall(-6.5,38),dwall(0,38),0x8AA7A0)
            c.line(dwall(-6.5,12),dwall(0,12),0x223E49)
            c.line(dwall(-6.5,34),dwall(0,34),0x223E49)
        }
        // Divisória leste da ala oeste (x=0): vidro translúcido com
        // porta do Design (y 0.6–1.5) e porta da TI (y 4.2–5.1),
        // ambas para a sala principal; trecho sólido ao sul com o
        // quadro branco apoiado nele.
        func ewall(_ y: Double, _ z: Double) -> CGPoint { p(0, y, z) }
        for (y0, y1) in (hasWest ? [(0.0, 0.6), (1.5, 4.2), (5.1, 6.2)]
                                 : [(0.0, 4.2), (5.1, 6.2)]) {
            c.poly([ewall(y0,0),ewall(y1,0),ewall(y1,38),ewall(y0,38)],0x2C4A55)
            c.poly([ewall(y0,12),ewall(y1,12),ewall(y1,34),ewall(y0,34)],0xA9CBD2)
            c.poly([ewall(y0,12),ewall(y1,12),ewall(y1,18),ewall(y0,18)],0x86AEB8)
            c.line(ewall(y0,38),ewall(y1,38),0x8AA7A0)
            c.line(ewall(y0,12),ewall(y1,12),0x223E49)
            c.line(ewall(y0,34),ewall(y1,34),0x223E49)
        }
        for doorY in (hasWest ? [0.6, 4.2] : [4.2]) {
            c.poly([ewall(doorY,0),ewall(doorY+0.12,0),ewall(doorY+0.12,38),ewall(doorY,38)],0x8A6A50)
            c.poly([ewall(doorY+0.78,0),ewall(doorY+0.9,0),ewall(doorY+0.9,38),ewall(doorY+0.78,38)],0x8A6A50)
            c.poly([ewall(doorY,36),ewall(doorY+0.9,36),ewall(doorY+0.9,38),ewall(doorY,38)],0x8A6A50)
            c.line(ewall(doorY+0.65,17),ewall(doorY+0.65,23),0xE8C15A)
        }
        c.poly([ewall(6.2,0),ewall(8.6,0),ewall(8.6,52),ewall(6.2,52)],0x243F4C)
        c.poly([ewall(6.2,52),ewall(8.6,52),ewall(8.6,48),ewall(6.2,48)],0x426D76)
        c.line(ewall(6.2,52),ewall(8.6,52),0x82A4A0)
        let note: (Double,Double) -> CGPoint = { y,z in p(0,y,z) }
        c.poly([note(6.45,10),note(8.35,10),note(8.35,42),note(6.45,42)],0x122C39)
        c.poly([note(6.6,12),note(8.2,12),note(8.2,40),note(6.6,40)],0xC1C6AE)
        for k in 0..<4 {
            let z = 17 + Double(k)*5
            c.line(note(6.85,z),note(7.6+Double(k%2)*0.3,z),0x668B88)
        }
        c.poly([note(7.55,29),note(8.05,29),note(8.05,35),note(7.55,35)],0xDDA86D)

        // ---- Divisória da sala de reuniões (vidro claro, porta y 3.4–4.6).
        func wall(_ y: Double, _ z: Double) -> CGPoint { p(11.5, y, z) }
        for (y0, y1) in [(0.0, 3.4), (4.6, 7.6)] {
            c.poly([wall(y0,0),wall(y1,0),wall(y1,38),wall(y0,38)],0x2C4A55)
            c.poly([wall(y0,12),wall(y1,12),wall(y1,34),wall(y0,34)],0xA9CBD2)
            c.poly([wall(y0,12),wall(y1,12),wall(y1,18),wall(y0,18)],0x86AEB8)
            c.line(wall(y0,38),wall(y1,38),0x8AA7A0)
            c.line(wall(y0,12),wall(y1,12),0x223E49)
            c.line(wall(y0,34),wall(y1,34),0x223E49)
            var y = y0 + 0.85
            while y < y1 {
                c.line(wall(y,12),wall(y,34),0x2C4A55)
                y += 0.85
            }
        }
        c.poly([wall(3.4,0),wall(3.55,0),wall(3.55,38),wall(3.4,38)],0x8A6A50)
        c.poly([wall(4.45,0),wall(4.6,0),wall(4.6,38),wall(4.45,38)],0x8A6A50)
        c.poly([wall(3.4,36),wall(4.6,36),wall(4.6,38),wall(3.4,38)],0x8A6A50)
        // ---- Sala do Fiscal: divisória oeste com porta y 7.9–8.8 e
        // parede norte separando da sala de reuniões (y=7.6).
        func fwall(_ y: Double, _ z: Double) -> CGPoint { p(11.5, y, z) }
        for (y0, y1) in [(7.6, 7.9), (8.8, 12.0)] {
            c.poly([fwall(y0,0),fwall(y1,0),fwall(y1,38),fwall(y0,38)],0x3A3350)
            c.poly([fwall(y0,12),fwall(y1,12),fwall(y1,34),fwall(y0,34)],0xB4A6CC)
            c.poly([fwall(y0,12),fwall(y1,12),fwall(y1,18),fwall(y0,18)],0x9688B4)
            c.line(fwall(y0,38),fwall(y1,38),0xC9B8E0)
            c.line(fwall(y0,12),fwall(y1,12),0x2C2640)
            c.line(fwall(y0,34),fwall(y1,34),0x2C2640)
            var y = y0 + 0.85
            while y < y1 {
                c.line(fwall(y,12),fwall(y,34),0x3A3350)
                y += 0.85
            }
        }
        c.poly([fwall(7.9,0),fwall(8.05,0),fwall(8.05,38),fwall(7.9,38)],0x8A6A50)
        c.poly([fwall(8.65,0),fwall(8.8,0),fwall(8.8,38),fwall(8.65,38)],0x8A6A50)
        c.poly([fwall(7.9,36),fwall(8.8,36),fwall(8.8,38),fwall(7.9,38)],0x8A6A50)
        func hwall(_ x: Double, _ z: Double) -> CGPoint { p(x, 7.6, z) }
        c.poly([hwall(11.5,0),hwall(17,0),hwall(17,38),hwall(11.5,38)],0x3A3350)
        c.poly([hwall(11.5,12),hwall(17,12),hwall(17,34),hwall(11.5,34)],0xB4A6CC)
        c.poly([hwall(11.5,12),hwall(17,12),hwall(17,18),hwall(11.5,18)],0x9688B4)
        c.line(hwall(11.5,38),hwall(17,38),0xC9B8E0)
        c.line(hwall(11.5,12),hwall(17,12),0x2C2640)
        var hx = 12.35
        while hx < 17 {
            c.line(hwall(hx,12),hwall(hx,34),0x3A3350)
            hx += 0.85
        }
        // ---- Enfermaria: divisória leste com porta y 9.8–10.7,
        // norte em vidro verde, oeste FECHADA, sul com mureta baixa.
        func iwall(_ y: Double, _ z: Double) -> CGPoint { p(0, y, z) }
        for (y0, y1) in [(8.6, 9.8), (10.7, 12.0)] {
            c.poly([iwall(y0,0),iwall(y1,0),iwall(y1,38),iwall(y0,38)],0x33524A)
            c.poly([iwall(y0,12),iwall(y1,12),iwall(y1,34),iwall(y0,34)],0xB9D8C2)
            c.poly([iwall(y0,12),iwall(y1,12),iwall(y1,18),iwall(y0,18)],0x97BCA4)
            c.line(iwall(y0,38),iwall(y1,38),0xC8DCC8)
            c.line(iwall(y0,12),iwall(y1,12),0x243E36)
            c.line(iwall(y0,34),iwall(y1,34),0x243E36)
        }
        c.poly([iwall(9.8,0),iwall(9.92,0),iwall(9.92,38),iwall(9.8,38)],0x8A6A50)
        c.poly([iwall(10.58,0),iwall(10.7,0),iwall(10.7,38),iwall(10.58,38)],0x8A6A50)
        c.poly([iwall(9.8,36),iwall(10.7,36),iwall(10.7,38),iwall(9.8,38)],0x8A6A50)
        func inorth(_ x: Double, _ z: Double) -> CGPoint { p(x, 8.6, z) }
        c.poly([inorth(-3.9,0),inorth(0,0),inorth(0,38),inorth(-3.9,38)],0x33524A)
        c.poly([inorth(-3.9,12),inorth(0,12),inorth(0,34),inorth(-3.9,34)],0xB9D8C2)
        c.poly([inorth(-3.9,12),inorth(0,12),inorth(0,18),inorth(-3.9,18)],0x97BCA4)
        c.line(inorth(-3.9,38),inorth(0,38),0xC8DCC8)
        func iwest(_ y: Double, _ z: Double) -> CGPoint { p(-3.9, y, z) }
        c.poly([iwest(8.6,0),iwest(12,0),iwest(12,38),iwest(8.6,38)],0x33524A)
        c.poly([iwest(8.6,12),iwest(12,12),iwest(12,34),iwest(8.6,34)],0xB9D8C2)
        c.poly([iwest(8.6,12),iwest(12,12),iwest(12,18),iwest(8.6,18)],0x97BCA4)
        c.line(iwest(8.6,38),iwest(12,38),0xC8DCC8)
        c.line(iwest(8.6,12),iwest(12,12),0x243E36)
        c.line(iwest(8.6,34),iwest(12,34),0x243E36)
        func isouth(_ x: Double, _ z: Double) -> CGPoint { p(x, 12, z) }
        c.poly([isouth(-3.9,0),isouth(0,0),isouth(0,9),isouth(-3.9,9)],0x33524A)
        c.line(isouth(-3.9,9),isouth(0,9),0xC8DCC8)
        // ---- Sala do Diretor (x 17–21.8, y 0–7.6): divisória oeste
        // de vidro com porta para a sala de reuniões (y 3.4–4.6),
        // parede norte com janela, leste sólida com vidro e sul baixa.
        func dwallW(_ y: Double, _ z: Double) -> CGPoint { p(17, y, z) }
        for (y0, y1) in [(0.0, 3.4), (4.6, 7.6)] {
            c.poly([dwallW(y0,0),dwallW(y1,0),dwallW(y1,38),dwallW(y0,38)],0x3A3350)
            c.poly([dwallW(y0,12),dwallW(y1,12),dwallW(y1,34),dwallW(y0,34)],0xC4B49A)
            c.poly([dwallW(y0,12),dwallW(y1,12),dwallW(y1,18),dwallW(y0,18)],0xA89478)
            c.line(dwallW(y0,38),dwallW(y1,38),0xD8C8A8)
            c.line(dwallW(y0,12),dwallW(y1,12),0x2C2640)
        }
        c.poly([dwallW(3.4,0),dwallW(3.55,0),dwallW(3.55,38),dwallW(3.4,38)],0x8A6A50)
        c.poly([dwallW(4.45,0),dwallW(4.6,0),dwallW(4.6,38),dwallW(4.45,38)],0x8A6A50)
        c.poly([dwallW(3.4,36),dwallW(4.6,36),dwallW(4.6,38),dwallW(3.4,38)],0x8A6A50)
        func dnorth(_ x: Double, _ z: Double) -> CGPoint { p(x, 0, z) }
        c.poly([dnorth(17,0),dnorth(21.8,0),dnorth(21.8,44),dnorth(17,44)],0x2E4250)
        c.poly([dnorth(17.5,14),dnorth(21.3,14),dnorth(21.3,38),dnorth(17.5,38)],0x93C6D4)
        c.poly([dnorth(17.5,14),dnorth(19.2,14),dnorth(19.2,30),dnorth(17.5,30)],0x5E8A9E)
        c.poly([dnorth(19.8,14),dnorth(21.3,14),dnorth(21.3,34),dnorth(19.8,34)],0x4E7A90)
        c.line(dnorth(19.4,14),dnorth(19.4,38),0x254651)
        c.line(dnorth(17,44),dnorth(21.8,44),0x8AA7A0)
        func deast(_ y: Double, _ z: Double) -> CGPoint { p(21.8, y, z) }
        c.poly([deast(0,0),deast(7.6,0),deast(7.6,38),deast(0,38)],0x2E4250)
        c.poly([deast(0,14),deast(7.6,14),deast(7.6,34),deast(0,34)],0x9FC4CE)
        c.line(deast(0,38),deast(7.6,38),0x8AA7A0)
        // Divisória Diretor/CEO (y=7.6): vidro, sem porta — o CEO
        // entra pela porta oeste, vindo do lado do Fiscal.
        func dsouth(_ x: Double, _ z: Double) -> CGPoint { p(x, 7.6, z) }
        c.poly([dsouth(17,0),dsouth(21.8,0),dsouth(21.8,38),dsouth(17,38)],0x33424E)
        c.poly([dsouth(17,12),dsouth(21.8,12),dsouth(21.8,34),dsouth(17,34)],0xA9C4CE)
        c.poly([dsouth(17,12),dsouth(21.8,12),dsouth(21.8,18),dsouth(17,18)],0x86A8B4)
        c.line(dsouth(17,38),dsouth(21.8,38),0x8AA7A0)
        c.line(dsouth(17,12),dsouth(21.8,12),0x223E49)
        // ---- Sala do CEO: divisória oeste com porta y 9.6–10.5,
        // leste sólida com vidro e sul com mureta baixa.
        func cwest(_ y: Double, _ z: Double) -> CGPoint { p(17, y, z) }
        for (y0, y1) in [(7.6, 9.6), (10.5, 12.0)] {
            c.poly([cwest(y0,0),cwest(y1,0),cwest(y1,38),cwest(y0,38)],0x33424E)
            c.poly([cwest(y0,12),cwest(y1,12),cwest(y1,34),cwest(y0,34)],0xA9C4CE)
            c.poly([cwest(y0,12),cwest(y1,12),cwest(y1,18),cwest(y0,18)],0x86A8B4)
            c.line(cwest(y0,38),cwest(y1,38),0x8AA7A0)
            c.line(cwest(y0,12),cwest(y1,12),0x223E49)
        }
        c.poly([cwest(9.6,0),cwest(9.72,0),cwest(9.72,38),cwest(9.6,38)],0x8A6A50)
        c.poly([cwest(10.38,0),cwest(10.5,0),cwest(10.5,38),cwest(10.38,38)],0x8A6A50)
        c.poly([cwest(9.6,36),cwest(10.5,36),cwest(10.5,38),cwest(9.6,38)],0x8A6A50)
        c.line(cwest(10.25,17),cwest(10.25,23),0xE8C15A)
        func ceast(_ y: Double, _ z: Double) -> CGPoint { p(21.8, y, z) }
        c.poly([ceast(7.6,0),ceast(12,0),ceast(12,38),ceast(7.6,38)],0x2E4250)
        c.poly([ceast(7.6,14),ceast(12,14),ceast(12,34),ceast(7.6,34)],0x9FC4CE)
        c.line(ceast(7.6,38),ceast(12,38),0x8AA7A0)
        func csouth(_ x: Double, _ z: Double) -> CGPoint { p(x, 12, z) }
        c.poly([csouth(17,0),csouth(21.8,0),csouth(21.8,9),csouth(17,9)],0x33424E)
        c.line(csouth(17,9),csouth(21.8,9),0x8AA7A0)
        // Tapete do CEO.
        c.poly([rug(17.7,8.2),rug(21.1,8.2),rug(21.1,11.6),rug(17.7,11.6)],0x2E3A44)
        c.poly([rug(17.9,8.4),rug(20.9,8.4),rug(20.9,11.4),rug(17.9,11.4)],0x4E6E7E)
        // Tapete do Diretor.
        c.poly([rug(17.7,1.2),rug(21.1,1.2),rug(21.1,6.6),rug(17.7,6.6)],0x4A3A30)
        c.poly([rug(17.9,1.4),rug(20.9,1.4),rug(20.9,6.4),rug(17.9,6.4)],0x8A6A52)
        // Ala sul modular: parede norte de cada sala com porta no
        // centro para o corredor, laterais de vidro e sul baixa.
        if layout.hasSouthWing {
            slab(p(-3.9,23.6,0),p(21.8,23.6,0),0x593D37)
            slab(p(21.8,12,0),p(21.8,23.6,0),0x382F36)
            for index in OfficeLayout.slots.indices where index >= 3 {
                guard let room = layout.room(atSlot: index),
                      let slot = layout.slot(for: room) else { continue }
                func nwall(_ x: Double, _ z: Double) -> CGPoint { p(x, slot.y0, z) }
                let door0 = slot.centerX - 0.45, door1 = slot.centerX + 0.45
                for (x0, x1) in [(slot.x0, door0), (door1, slot.x1)] {
                    c.poly([nwall(x0,0),nwall(x1,0),nwall(x1,38),nwall(x0,38)],0x2C4A55)
                    c.poly([nwall(x0,12),nwall(x1,12),nwall(x1,34),nwall(x0,34)],0xA9CBD2)
                    c.poly([nwall(x0,12),nwall(x1,12),nwall(x1,18),nwall(x0,18)],0x86AEB8)
                    c.line(nwall(x0,38),nwall(x1,38),0x8AA7A0)
                    c.line(nwall(x0,12),nwall(x1,12),0x223E49)
                }
                c.poly([nwall(door0,0),nwall(door0+0.12,0),nwall(door0+0.12,38),nwall(door0,38)],0x8A6A50)
                c.poly([nwall(door1-0.12,0),nwall(door1,0),nwall(door1,38),nwall(door1-0.12,38)],0x8A6A50)
                c.poly([nwall(door0,36),nwall(door1,36),nwall(door1,38),nwall(door0,38)],0x8A6A50)
                c.line(nwall(door1-0.25,17),nwall(door1-0.25,23),0xE8C15A)
                for sideX in [slot.x0, slot.x1] {
                    func swall2(_ y: Double, _ z: Double) -> CGPoint { p(sideX, y, z) }
                    c.poly([swall2(slot.y0,0),swall2(slot.y1,0),swall2(slot.y1,38),swall2(slot.y0,38)],0x2C4A55)
                    c.poly([swall2(slot.y0,12),swall2(slot.y1,12),swall2(slot.y1,34),swall2(slot.y0,34)],0xA9CBD2)
                    c.line(swall2(slot.y0,38),swall2(slot.y1,38),0x8AA7A0)
                }
                func swallS(_ x: Double, _ z: Double) -> CGPoint { p(x, slot.y1, z) }
                c.poly([swallS(slot.x0,0),swallS(slot.x1,0),swallS(slot.x1,9),swallS(slot.x0,9)],0x2C4A55)
                c.line(swallS(slot.x0,9),swallS(slot.x1,9),0x8AA7A0)
            }
        }
        return c.texture()
    }

    /// Divisória translúcida entre Marketing/Financeiro e o
    /// escritório principal (y=0): só vidro com montantes e as
    /// portas dos dois anexos. Desenhada na frente das mesas dos
    /// anexos, com alfa, para as salas aparecerem através do vidro.
    /// Faixa [from, to] da divisória, para cada trecho ter a
    /// profundidade (z) da sua posição no piso.
    static func glassOverlay(from: Double, to: Double,
                             rooms: [CompanyRoom] = CompanyRoom.legacyDefault,
                             occupancy: [UUID: Int] = [:], principalCount: Int = 0) -> SKTexture {
        let layout = OfficeLayout(rooms: rooms, occupancy: occupancy, principalCount: principalCount)
        let hasLeft = layout.room(atSlot: 1) != nil
        let hasRight = layout.room(atSlot: 2) != nil
        var c = PixelCanvas(1040,720)
        let p = project
        func g(_ x: Double, _ z: Double) -> CGPoint { p(x, 0, z) }
        let glass: UInt32 = 0x59BFE0DC
        let glassLow: UInt32 = 0x739FC8CC
        // Portas: Marketing x 4.7–5.6 e Financeiro x 9.55–10.45,
        // esta última dando para o escritório principal (x < 11.5),
        // nunca para a sala de reuniões.
        var glassSegments: [(Double, Double)] = []
        if hasLeft { glassSegments += [(0.0,4.7),(5.6,8.5)] }
        if hasRight { glassSegments += [(8.5,9.55),(10.45,17.0)] }
        for (sx0, sx1) in glassSegments {
            let x0 = max(sx0, from), x1 = min(sx1, to)
            guard x1 > x0 else { continue }
            // Peitoril baixo sólido, vidro translúcido e travessa.
            c.poly([g(x0,0),g(x1,0),g(x1,10),g(x0,10)],0x30525B)
            c.poly([g(x0,10),g(x1,10),g(x1,36),g(x0,36)],glass)
            c.poly([g(x0,10),g(x1,10),g(x1,17),g(x0,17)],glassLow)
            c.poly([g(x0,36),g(x1,36),g(x1,40),g(x0,40)],0x30525B)
            c.line(g(x0,40),g(x1,40),0x8AA7A0)
            c.line(g(x0,10),g(x1,10),0x223E49)
            var mx = x0 + 1.7
            while mx < x1 {
                c.line(g(mx,10),g(mx,36),0x30525B)
                mx += 1.7
            }
            // Brilho diagonal do vidro.
            var sx = x0 + 0.7
            while sx < x1 - 0.4 {
                c.line(g(sx,34),g(sx+0.45,14),0x40E8F4F2)
                sx += 2.6
            }
        }
        // Portas de vidro dos anexos, com batentes e maçaneta.
        for doorX in [hasLeft ? 4.7 : nil, hasRight ? 9.55 : nil].compactMap({ $0 })
        where doorX >= from && doorX < to {
            c.poly([g(doorX,0),g(doorX+0.9,0),g(doorX+0.9,36),g(doorX,36)],0x33D8ECE4)
            c.poly([g(doorX,36),g(doorX+0.9,36),g(doorX+0.9,40),g(doorX,40)],0x30525B)
            c.poly([g(doorX,0),g(doorX+0.1,0),g(doorX+0.1,40),g(doorX,40)],0x8A6A50)
            c.poly([g(doorX+0.8,0),g(doorX+0.9,0),g(doorX+0.9,40),g(doorX+0.8,40)],0x8A6A50)
            c.line(g(doorX+0.68,17),g(doorX+0.68,23),0xE8C15A)
        }
        // Relógio no montante central, sem cobrir janela nenhuma.
        guard hasLeft || hasRight, from <= 8.5 && 8.5 < to else { return c.texture() }
        let clock = g(8.5, 33)
        c.ellipse(Int(clock.x)-7,Int(clock.y)-8,15,15,0x182D37)
        c.ellipse(Int(clock.x)-5,Int(clock.y)-6,11,11,0xE6D7AD)
        c.line(clock,point(clock.x,clock.y-4),0x34515A)
        c.line(clock,point(clock.x+3,clock.y+1),0x34515A)
        return c.texture()
    }


    /// Paredes/divisórias da direita (e da frente) em camada
    /// própria, fatiadas em trechos de 0,5: cada trecho entra
    /// na profundidade isométrica da sua posição
    /// (z = 20 + x + y + 0,65), sempre acima dos objetos da área
    /// à esquerda/atrás dela — que aparecem através da parede,
    /// sem sumir — e abaixo de quem está na frente dela. É a
    /// MESMA parede normal do escritório (mesmo desenho, cor e
    /// acabamento da parede assada no piso), só com
    /// transparência uniforme aplicada: onde não há nada
    /// atrás, a cor final é a da parede normal; onde há móvel
    /// ou agente atrás, ele aparece através dela.
    static func rightWallOverlays(rooms: [CompanyRoom] = CompanyRoom.legacyDefault,
                                  occupancy: [UUID: Int] = [:], principalCount: Int = 0)
        -> [(texture: SKTexture, position: CGPoint, z: CGFloat)] {
        let layout = OfficeLayout(rooms: rooms)
        let hasWest = layout.room(atSlot: 0) != nil
        let hasNorthLeft = layout.room(atSlot: 1) != nil
        let hasNorthRight = layout.room(atSlot: 2) != nil
        var result: [(texture: SKTexture, position: CGPoint, z: CGFloat)] = []
        func alpha(_ a: UInt32, _ rgb: UInt32) -> UInt32 { (a << 24) | rgb }

        // Uma divisória reta (x constante ou y constante), com
        // vãos de porta em distância desde o início do trecho.
        // Transparência única da parede inteira (moldura, painel,
        // faixa inferior, linhas e batentes): 50%.
        let wallAlpha: UInt32 = 0x80
        func divider(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double,
                     frame: UInt32, panel: UInt32,
                     panelLow: UInt32 = 0x86AEB8,
                     trim: UInt32 = 0x8AA7A0,
                     edge: UInt32? = 0x223E49,
                     panelBottom: Double = 12, lowTop: Double = 18,
                     topEdge: Bool = true, mullions: Bool = false,
                     handle: Bool = false,
                     height: Double = 38,
                     solid: Bool = false, gaps: [(Double, Double)] = []) {
            let length = abs(x1 - x0) + abs(y1 - y0)
            guard length > 0 else { return }
            func at(_ d: Double, _ z: Double) -> CGPoint {
                project(x0 + (x1 - x0) * d / length,
                        y0 + (y1 - y0) * d / length, z)
            }
            func chunk(_ d0: Double, _ d1: Double) {
                // Recorta os vãos de porta do trecho.
                var pieces: [(Double, Double)] = [(d0, d1)]
                for gap in gaps {
                    pieces = pieces.flatMap { piece -> [(Double, Double)] in
                        if gap.1 <= piece.0 || gap.0 >= piece.1 { return [piece] }
                        var out: [(Double, Double)] = []
                        if gap.0 > piece.0 { out.append((piece.0, gap.0)) }
                        if gap.1 < piece.1 { out.append((gap.1, piece.1)) }
                        return out
                    }
                }
                let corners = [at(d0, 0), at(d1, 0), at(d0, height), at(d1, height)]
                let minX = corners.map(\.x).min()! - 1
                let minY = corners.map(\.y).min()! - 1
                let w = Int(corners.map(\.x).max()! - minX) + 3
                let h = Int(corners.map(\.y).max()! - minY) + 3
                var c = PixelCanvas(w, h)
                func q(_ d: Double, _ z: Double) -> CGPoint {
                    let p = at(d, z)
                    return point(p.x - minX, p.y - minY)
                }
                for (a, b) in pieces where b > a {
                    // Desenho idêntico ao da parede normal no piso:
                    // base, painel, faixa inferior mais escura,
                    // linhas do painel e arremate do topo — tudo
                    // com a mesma transparência.
                    c.poly([q(a,0),q(b,0),q(b,height),q(a,height)],
                           alpha(wallAlpha, frame))
                    if !solid && height > 12 {
                        c.poly([q(a,panelBottom),q(b,panelBottom),
                                q(b,34),q(a,34)],
                               alpha(wallAlpha, panel))
                        if lowTop > panelBottom {
                            c.poly([q(a,panelBottom),q(b,panelBottom),
                                    q(b,lowTop),q(a,lowTop)],
                                   alpha(wallAlpha, panelLow))
                        }
                        if let edge {
                            c.line(q(a,panelBottom),q(b,panelBottom),
                                   alpha(wallAlpha, edge))
                            if topEdge {
                                c.line(q(a,34),q(b,34),
                                       alpha(wallAlpha, edge))
                            }
                        }
                        if mullions {
                            var md = ((a / 0.85).rounded(.down) + 1) * 0.85
                            while md < b {
                                if md > a {
                                    c.line(q(md,panelBottom),q(md,34),
                                           alpha(wallAlpha, frame))
                                }
                                md += 0.85
                            }
                        }
                    }
                    c.line(q(a,height),q(b,height),
                           alpha(wallAlpha, trim))
                }
                // Batentes e travessa das portas que caem no trecho.
                for gap in gaps where gap.0 < d1 && gap.1 > d0 {
                    for edge in [gap.0, gap.1 - 0.12] where edge >= d0 && edge < d1 {
                        c.poly([q(edge,0),q(edge+0.12,0),q(edge+0.12,height),q(edge,height)],
                               alpha(wallAlpha, 0x8A6A50))
                    }
                    let beam0 = max(gap.0, d0), beam1 = min(gap.1, d1)
                    if beam1 > beam0 && height > 12 {
                        c.poly([q(beam0,height-2),q(beam1,height-2),
                                q(beam1,height),q(beam0,height)],
                               alpha(wallAlpha, 0x8A6A50))
                    }
                    if handle && gap.1 - 0.25 >= d0 && gap.1 - 0.25 < d1 {
                        c.line(q(gap.1 - 0.25,17),q(gap.1 - 0.25,23),
                               alpha(wallAlpha, 0xE8C15A))
                    }
                }
                let mid = (d0 + d1) / 2
                let s = (x0 + (x1 - x0) * mid / length)
                      + (y0 + (y1 - y0) * mid / length)
                result.append((texture: c.texture(),
                               position: point(minX, size.height - (minY + Double(h))),
                               z: CGFloat(20 + s + 0.65)))
            }
            var d = 0.0
            while d < length {
                chunk(d, min(length, d + 0.5))
                d += 0.5
            }
        }

        let stdFrame: UInt32 = 0x2C4A55, stdPanel: UInt32 = 0xA9CBD2
        // Anexos norte: divisórias verticais entre os módulos e
        // parede leste do módulo norte-direito.
        if hasWest || hasNorthLeft {
            divider(0, -4.6, 0, 0, frame: 0x3A4A55, panel: 0xA8C8BC,
                    panelLow: 0x8AB0A0, trim: 0xC8DCC8, edge: nil)
        }
        if hasNorthLeft || hasNorthRight {
            divider(8.5, -4.6, 8.5, 0, frame: 0x3A4A55, panel: 0xA8C8BC,
                    panelLow: 0x8AB0A0, trim: 0xC8DCC8, edge: nil)
        }
        if hasNorthRight {
            divider(17, -4.6, 17, 0, frame: 0x2E4250, panel: 0x9FC4CE,
                    panelLow: 0x7FA8B4, edge: nil,
                    panelBottom: 14, lowTop: 20)
        }
        // Ala oeste: frente do módulo/TI, sul da TI e divisória
        // leste para a sala principal (com o quadro ao sul).
        divider(-6.5, 1.8, 0, 1.8, frame: stdFrame, panel: stdPanel)
        divider(-6.5, 7.2, 0, 7.2, frame: stdFrame, panel: 0x9FC4CE)
        divider(0, 0, 0, 6.2, frame: stdFrame, panel: stdPanel,
                handle: true,
                gaps: hasWest ? [(0.6, 1.5), (4.2, 5.1)] : [(4.2, 5.1)])
        divider(0, 6.2, 0, 8.6, frame: 0x243F4C, panel: stdPanel,
                trim: 0x82A4A0, height: 52, solid: true)
        // Reuniões e Fiscal: divisória à direita da sala
        // principal e parede entre reuniões e Fiscal.
        divider(11.5, 0, 11.5, 7.6, frame: stdFrame, panel: stdPanel,
                mullions: true, gaps: [(3.4, 4.6)])
        divider(11.5, 7.6, 11.5, 12, frame: 0x3A3350, panel: 0xB4A6CC,
                panelLow: 0x9688B4, trim: 0xC9B8E0, edge: 0x2C2640,
                mullions: true, gaps: [(0.3, 1.2)])
        divider(11.5, 7.6, 17, 7.6, frame: 0x3A3350, panel: 0xB4A6CC,
                panelLow: 0x9688B4, trim: 0xC9B8E0, edge: 0x2C2640,
                topEdge: false, mullions: true)
        // Enfermaria: divisória leste e frente norte.
        divider(0, 8.6, 0, 12, frame: 0x33524A, panel: 0xB9D8C2,
                panelLow: 0x97BCA4, trim: 0xC8DCC8, edge: 0x243E36,
                gaps: [(1.2, 2.1)])
        divider(-3.9, 8.6, 0, 8.6, frame: 0x33524A, panel: 0xB9D8C2,
                panelLow: 0x97BCA4, trim: 0xC8DCC8, edge: nil)
        divider(-3.9, 12, 0, 12, frame: 0x33524A, panel: 0xB9D8C2,
                trim: 0xC8DCC8, height: 9)
        // Diretor e CEO: divisória oeste, entre os dois, leste
        // externa e mureta sul do CEO.
        divider(17, 0, 17, 7.6, frame: 0x3A3350, panel: 0xC4B49A,
                panelLow: 0xA89478, trim: 0xD8C8A8, edge: 0x2C2640,
                topEdge: false, gaps: [(3.4, 4.6)])
        divider(17, 7.6, 21.8, 7.6, frame: 0x33424E, panel: 0xA9C4CE,
                panelLow: 0x86A8B4, topEdge: false)
        divider(17, 7.6, 17, 12, frame: 0x33424E, panel: 0xA9C4CE,
                panelLow: 0x86A8B4, topEdge: false, handle: true,
                gaps: [(2.0, 2.9)])
        divider(21.8, 0, 21.8, 12, frame: 0x2E4250, panel: 0x9FC4CE,
                edge: nil, panelBottom: 14, lowTop: 14)
        divider(17, 12, 21.8, 12, frame: 0x33424E, panel: 0xA9C4CE,
                height: 9)
        // Ala sul modular: frente norte com porta, lateral
        // direita e mureta sul de cada sala.
        if layout.hasSouthWing {
            for index in OfficeLayout.slots.indices where index >= 3 {
                guard let room = layout.room(atSlot: index),
                      let slot = layout.slot(for: room) else { continue }
                let door = slot.centerX - slot.x0
                divider(slot.x0, slot.y0, slot.x1, slot.y0,
                        frame: stdFrame, panel: stdPanel,
                        topEdge: false, handle: true,
                        gaps: [(door - 0.45, door + 0.45)])
                divider(slot.x1, slot.y0, slot.x1, slot.y1,
                        frame: stdFrame, panel: stdPanel,
                        edge: nil, lowTop: 12)
                divider(slot.x0, slot.y1, slot.x1, slot.y1,
                        frame: stdFrame, panel: stdPanel, height: 9)
            }
        }
        return result
    }

    struct ObjectPainter {
        var c = PixelCanvas(110,90)
        func p(_ x: Double,_ y: Double,_ z: Double) -> CGPoint {
            point(55+16*(x-y),72+8*(x+y)-z)
        }
        mutating func box(_ x: Double,_ y: Double,_ w: Double,_ d: Double,_ z: Double,_ h: Double,
                          top: UInt32, left: UInt32, right: UInt32) {
            c.poly([p(x,y+d,z),p(x+w,y+d,z),p(x+w,y+d,z+h),p(x,y+d,z+h)],left)
            c.poly([p(x+w,y,z),p(x+w,y+d,z),p(x+w,y+d,z+h),p(x+w,y,z+h)],right)
            c.poly([p(x,y,z+h),p(x+w,y,z+h),p(x+w,y+d,z+h),p(x,y+d,z+h)],top)
        }
    }
    static func object(_ kind: String) -> SKTexture {
        var a = ObjectPainter()
        switch kind {
        case "desk":
            for (x,y) in [(-0.75,-0.35),(0.62,-0.35),(-0.75,0.3),(0.62,0.3)] {
                a.box(x,y,0.10,0.10,0,11,top: 0xB39470,left: 0x59463C,right: 0x362F33)
            }
            a.box(-0.85,-0.45,1.7,0.9,10,3,top: 0xD5A570,left: 0x875B42,right: 0x684638)
            a.box(-0.22,-0.22,0.43,0.27,13,1,top: 0x455A63,left: 0x273841,right: 0x1A2A34)
            a.box(-0.05,-0.16,0.10,0.10,14,4,top: 0x465C66,left: 0x35454C,right: 0x22313A)
            // Display faces the front of the desk.
            a.box(-0.52,-0.27,1.02,0.12,18,11,top: 0x52626A,left: 0x273641,right: 0x182830)
            let q = a.p
            a.c.poly([q(-0.46,-0.14,19),q(0.44,-0.14,19),q(0.44,-0.14,28),q(-0.46,-0.14,28)],0x418FA2)
            for k in 0..<3 {
                a.c.line(q(-0.36,-0.13,21+Double(k)*2),q(0.10+Double(k%2)*0.2,-0.13,21+Double(k)*2),0x91D2C4)
            }
            a.box(-0.43,0.15,0.75,0.18,13,1,top: 0x53656B,left: 0x35444A,right: 0x28383E)
            a.box(0.57,0.07,0.16,0.18,13,3,top: 0xF4D7A2,left: 0xCB9969,right: 0x986A4D)
        case "chair", "chairS", "chairE", "chairW":
            // Cadeira voltada para a mesa: "chair" olha para o norte
            // (encosto ao sul, mesas de trabalho), chairS para o sul,
            // chairE para o leste e chairW para o oeste — encosto
            // sempre para fora, assento de frente para a mesa.
            func rbox(_ x: Double,_ y: Double,_ w: Double,_ d: Double,_ z: Double,_ h: Double,
                      top: UInt32, left: UInt32, right: UInt32) {
                switch kind {
                case "chairS": a.box(-x-w,-y-d,w,d,z,h,top: top,left: left,right: right)
                case "chairE": a.box(-y-d,x,d,w,z,h,top: top,left: left,right: right)
                case "chairW": a.box(y,-x-w,d,w,z,h,top: top,left: left,right: right)
                default: a.box(x,y,w,d,z,h,top: top,left: left,right: right)
                }
            }
            rbox(-0.35,-0.30,0.7,0.6,1,2,top: 0x405762,left: 0x283E4A,right: 0x1E303A)
            rbox(-0.10,-0.1,0.2,0.2,3,4,top: 0x667D81,left: 0x3A5058,right: 0x263D49)
            rbox(-0.38,-0.34,0.76,0.68,7,3,top: 0x4B8890,left: 0x285562,right: 0x213F50)
            rbox(-0.38,0.20,0.76,0.14,9,9,top: 0x67A4A1,left: 0x356B77,right: 0x254B5B)
        case "plant":
            a.box(-0.36,-0.36,0.72,0.72,0,7,top: 0xD5A171,left: 0x9E654B,right: 0x774D40)
            a.c.rect(54,50,3,16,0x685340)
            let leaves: [(Int,Int,Int,Int,UInt32)] = [(27,34,15,15,0x397557),(39,29,14,17,0x478866),(24,25,14,17,0x519E69),(34,17,15,20,0x62AD74),(43,22,13,16,0x77BB79),(31,27,12,17,0x83C383)]
            for (x,y,w,h,col) in leaves { a.c.ellipse(x+15,y+14,w,h,col) }
        case "coffee":
            a.box(-0.85,-0.43,1.7,0.86,0,13,top: 0xB6A289,left: 0x687779,right: 0x43565E)
            a.box(-0.93,-0.48,1.86,0.96,13,2,top: 0xDBBE8C,left: 0x8E7259,right: 0x725440)
            a.box(-0.58,-0.27,0.67,0.46,15,10,top: 0x778C91,left: 0x374B55,right: 0x273C48)
            a.box(0.25,-0.18,0.22,0.24,15,4,top: 0xEDD8AD,left: 0xAE8964,right: 0x775A46)
        case "meetingTable":
            for (x,y) in [(-1.7,-0.8),(1.55,-0.8),(-1.7,0.65),(1.55,0.65)] {
                a.box(x,y,0.14,0.14,0,11,top: 0x8A6A50,left: 0x59463C,right: 0x362F33)
            }
            a.box(-1.9,-0.95,3.8,1.9,10,3,top: 0xC99A68,left: 0x875B42,right: 0x684638)
            a.box(-1.75,-0.8,3.5,1.6,13,1,top: 0xDDB27C,left: 0xA9764E,right: 0x875B42)
            // Papéis e laptops sobre a mesa de reuniões.
            a.box(-1.3,-0.45,0.55,0.4,14,1,top: 0xEFE3C2,left: 0xC9B489,right: 0xA98F63)
            a.box(0.15,0.15,0.55,0.4,14,1,top: 0xEFE3C2,left: 0xC9B489,right: 0xA98F63)
            a.box(0.95,-0.55,0.62,0.42,14,1,top: 0x455A63,left: 0x273841,right: 0x1A2A34)
            a.box(-0.35,-0.1,0.3,0.3,14,3,top: 0x7CD6BD,left: 0x4E8A7C,right: 0x38685C)
        case "documentStack":
            // Pilha de Atas / notebook sobre a mesa de reuniões: capas e
            // folhas empilhadas, a de cima com linhas de texto e selo.
            a.box(-0.42,-0.30,0.84,0.60,0,2,top: 0x7A4A3A,left: 0x5A3628,right: 0x452A20)
            a.box(-0.40,-0.28,0.80,0.56,2,2,top: 0xE8DCC0,left: 0xC9B489,right: 0xA98F63)
            a.box(-0.38,-0.30,0.78,0.55,4,2,top: 0x2E5A6E,left: 0x22434F,right: 0x1A333D)
            a.box(-0.36,-0.27,0.74,0.52,6,2,top: 0xF2E8CE,left: 0xD8C69A,right: 0xB8A276)
            a.box(-0.34,-0.29,0.72,0.50,8,2,top: 0xEFE3C2,left: 0xC9B489,right: 0xA98F63)
            let q = a.p
            for k in 0..<3 {
                let y = -0.18 + Double(k) * 0.15
                a.c.line(q(-0.26,y,10), q(0.18 - Double(k % 2) * 0.12, y, 10), 0x8A9A92)
            }
            // Selo dourado da Ata de cima.
            a.box(0.16,0.08,0.14,0.12,10,1,top: 0xE8C15A,left: 0xB8923E,right: 0x96762E)
            // Lombada do notebook por baixo da pilha.
            a.box(-0.46,-0.32,0.10,0.64,0,3,top: 0x38685C,left: 0x2A5046,right: 0x1E3D35)
        case "bed":
            // Maca da Enfermaria: estrado, colchão claro, travesseiro e cobertor.
            for (x,y) in [(-0.62,-0.26),(0.52,-0.26),(-0.62,0.24),(0.52,0.24)] {
                a.box(x,y,0.09,0.09,0,6,top: 0x9AA8AD,left: 0x68787E,right: 0x4C5A60)
            }
            a.box(-0.72,-0.36,1.44,0.72,5,3,top: 0xE8EDE6,left: 0xB9C4BC,right: 0x96A69C)
            a.box(-0.68,-0.31,0.38,0.62,8,2,top: 0xF4F6F0,left: 0xCCD6CC,right: 0xAEBBAE)
            a.box(-0.24,-0.33,0.90,0.66,8,2,top: 0x7FB3A3,left: 0x5A8A7A,right: 0x476E60)
            a.box(0.28,-0.33,0.38,0.66,10,1,top: 0xC65A5A,left: 0x9E4646,right: 0x7E3838)
            // Cabeceira.
            a.box(-0.78,-0.36,0.09,0.72,5,10,top: 0xB9C4BC,left: 0x8FA298,right: 0x72857A)
        case "roundTable":
            a.box(-0.08,-0.08,0.16,0.16,0,10,top: 0x8A6A50,left: 0x59463C,right: 0x362F33)
            a.box(-0.55,-0.55,1.1,1.1,10,2,top: 0xDDB27C,left: 0xA9764E,right: 0x875B42)
            a.box(-0.18,-0.18,0.22,0.22,12,3,top: 0xF4D7A2,left: 0xCB9969,right: 0x986A4D)
            a.box(0.22,0.18,0.18,0.18,12,2,top: 0xEDD8AD,left: 0xAE8964,right: 0x775A46)
        case "sofa":
            a.box(-0.92,-0.43,1.84,0.86,1,5,top: 0x567C81,left: 0x35555E,right: 0x263E4D)
            a.box(-0.84,-0.38,1.68,0.69,6,3,top: 0x78A39B,left: 0x426E72,right: 0x34545D)
            a.box(-0.92,-0.43,1.84,0.17,8,9,top: 0x6A9B94,left: 0x406C71,right: 0x31525D)
            a.box(-0.92,-0.26,0.15,0.69,7,6,top: 0x76A299,left: 0x476F72,right: 0x36575D)
            a.box(0.77,-0.26,0.15,0.69,7,6,top: 0x76A299,left: 0x476F72,right: 0x36575D)
        case "laptop":
            // Notebook aberto sobre a mesa do Diretor (clicável).
            a.box(-0.42,-0.28,0.84,0.56,0,2,top: 0x455A63,left: 0x273841,right: 0x1A2A34)
            a.box(-0.36,-0.22,0.72,0.44,2,1,top: 0x6E8894,left: 0x3A5058,right: 0x2A3E46)
            a.box(-0.42,-0.34,0.84,0.10,2,13,top: 0x52626A,left: 0x273641,right: 0x182830)
            let q = a.p
            a.c.poly([q(-0.36,-0.23,4),q(0.36,-0.23,4),q(0.36,-0.23,14),q(-0.36,-0.23,14)],0x7CD6BD)
            for k in 0..<3 {
                a.c.line(q(-0.28,-0.22,6+Double(k)*3),q(0.18,-0.22,6+Double(k)*3),0x2E5A6E)
            }
            a.c.rect(Int(q(-0.08,-0.22,10).x),Int(q(-0.08,-0.22,10).y),5,4,0xE8C15A)
        case "server":
            // Rack de servidor da sala de TI: corpo alto escuro,
            // frentes de unidades e luzes de atividade.
            a.box(-0.42,-0.34,0.84,0.68,0,34,top: 0x3A4A55,left: 0x24303E,right: 0x1A242E)
            let q = a.p
            for row in 0..<6 {
                let z = 4 + Double(row) * 5
                a.c.poly([q(-0.36,0.35,z),q(0.36,0.35,z),q(0.36,0.35,z+3.4),q(-0.36,0.35,z+3.4)],0x2E3E4A)
                a.c.line(q(-0.28,0.36,z+1.6),q(0.05,0.36,z+1.6),0x5E97A3)
                a.c.rect(Int(q(0.16,0.36,z+1.2).x),Int(q(0.16,0.36,z+1.2).y),2,2,
                         row % 2 == 0 ? 0x7CD6BD : 0xE8C15A)
                a.c.rect(Int(q(0.26,0.36,z+1.2).x),Int(q(0.26,0.36,z+1.2).y),2,2,0x57C6B2)
            }
            a.box(-0.46,-0.38,0.92,0.76,34,2,top: 0x4E6274,left: 0x2E3E4A,right: 0x22303A)

        case let kind where kind.hasPrefix("decor-"):
            // Objeto de personalidade do setor.
            let sector = String(kind.dropFirst(6))
            let accent: UInt32 = AgentRoom.allCases.first {
                String(describing: $0) == sector }?.accentColor ?? 0x8AA7A0
            a.box(-0.45,-0.30,0.9,0.6,0,4,top: 0x6E5A4E,left: 0x4E3E34,right: 0x3A2E28)
            switch sector {
            case "marketing": // cavalete com cartaz
                a.box(-0.08,-0.08,0.16,0.16,4,22,top: accent,left: 0x8A5A2A,right: 0x6E4520)
                a.box(-0.55,-0.12,1.1,0.12,14,16,top: 0xF2E8CE,left: accent,right: 0x8A5A2A)
                a.c.rect(38,34,34,5,accent); a.c.rect(38,43,22,4,0x4A5A66)
            case "financeiro": // cofre com moeda
                a.box(-0.5,-0.4,1.0,0.8,4,20,top: 0x3E5A4E,left: 0x2A4238,right: 0x1E322A)
                a.c.ellipse(44,38,22,22,0xE8C15A); a.c.ellipse(50,44,10,10,0xB8923E)
            case "design": // paleta e pincéis
                a.c.ellipse(30,40,46,30,0xD8B98A)
                for (x,y,col) in [(40,48,UInt32(0xE86AA8)),(54,44,UInt32(0x4AA8D8)),(64,52,UInt32(0xE8C15A)),(48,58,UInt32(0x3FA66A))] {
                    a.c.ellipse(x,y,9,9,col)
                }
                a.c.line(point(66,66),point(84,30),0x8A5A2A)
            case "pesquisa": // frasco de laboratório
                a.box(-0.18,-0.18,0.36,0.36,16,12,top: 0xBFE3EE,left: 0x7FB3C6,right: 0x5A8A9E)
                a.c.poly([point(38,72),point(72,72),point(60,44),point(50,44)],0x4AA8D8)
                a.c.ellipse(48,58,7,7,0xDFF4FA); a.c.ellipse(58,64,5,5,0xDFF4FA)
            case "rh": // quadro de pessoas / coração
                a.box(-0.55,-0.12,1.1,0.12,8,20,top: 0xF2E8CE,left: accent,right: 0x8A5A3A)
                a.c.ellipse(42,34,12,12,accent); a.c.ellipse(58,34,12,12,0x4AA8D8)
                a.c.poly([point(48,58),point(64,58),point(56,70)],0xE86A7A)
            case "vendas": // troféu grande
                a.c.poly([point(38,30),point(72,30),point(66,52),point(44,52)],0xE8C15A)
                a.box(-0.1,-0.1,0.2,0.2,4,10,top: 0xB8923E,left: 0x96762E,right: 0x7A5E24)
                a.c.ellipse(30,34,12,14,0xE8C15A); a.c.ellipse(68,34,12,14,0xE8C15A)
            case "suporte": // fone sobre suporte
                a.c.ellipse(32,28,46,40,0x2E3E4A); a.c.ellipse(40,36,30,26,0xF2E8CE)
                a.box(-0.62,-0.2,0.24,0.4,14,16,top: accent,left: 0x2A7A72,right: 0x1E5E58)
                a.box(0.38,-0.2,0.24,0.4,14,16,top: accent,left: 0x2A7A72,right: 0x1E5E58)
            case "juridico": // balança / livros
                a.box(-0.06,-0.06,0.12,0.12,4,26,top: 0xE8C15A,left: 0xB8923E,right: 0x96762E)
                a.c.line(point(28,34),point(82,34),0xE8C15A)
                a.c.poly([point(28,34),point(18,50),point(38,50)],accent)
                a.c.poly([point(82,34),point(72,50),point(92,50)],accent)
            case "producao": // caixa e engrenagem
                a.box(-0.55,-0.45,1.1,0.9,4,16,top: 0xC99A68,left: 0x9E7648,right: 0x7A5A36)
                a.c.ellipse(44,26,24,24,accent); a.c.ellipse(52,34,8,8,0x2E3E4A)
            case "atendimento": // sino de balcão
                a.c.ellipse(34,36,42,30,0xE8C15A); a.c.ellipse(50,30,10,10,0xB8923E)
                a.box(-0.6,-0.2,1.2,0.4,4,4,top: 0x8A5A3A,left: 0x6E4528,right: 0x54341E)
            case "engenharia": // prancheta / projeto
                a.box(-0.55,-0.4,1.1,0.8,4,3,top: 0x3A5A7A,left: 0x2A425A,right: 0x1E3042)
                a.c.line(point(34,58),point(76,58),0xBFE3EE)
                a.c.line(point(34,66),point(64,66),0xBFE3EE)
                a.c.ellipse(62,40,16,16,accent)
            case "dados": // gráfico de barras
                for (i,h) in [14,24,18,32].enumerated() {
                    a.box(-0.55 + Double(i) * 0.3, -0.15, 0.22, 0.3, 4, Double(h),
                          top: accent, left: 0x3A5A8A, right: 0x2A425E)
                }
            default:
                a.c.ellipse(38,36,34,34,accent)
            }
        case let kind where kind.hasPrefix("deskobj-"):
            // Objeto decorativo escolhido pelo modelo para a mesa dele.
            let item = DeskObject(rawValue: String(kind.dropFirst(8))) ?? .planta
            switch item {
            case .planta:
                a.box(-0.22,-0.22,0.44,0.44,0,6,top: 0xD5A171,left: 0x9E654B,right: 0x774D40)
                a.c.ellipse(38,34,16,20,0x478866); a.c.ellipse(52,30,16,22,0x62AD74)
                a.c.ellipse(45,22,16,20,0x83C383)
            case .cafe:
                a.box(-0.28,-0.28,0.56,0.56,0,8,top: 0xF4F0E6,left: 0xC9C2B2,right: 0xA39A88)
                a.c.ellipse(42,52,26,10,0x5A3A28); a.c.line(point(74,56),point(82,62),0xC9C2B2)
                a.c.line(point(50,44),point(48,34),0xBFE3EE); a.c.line(point(60,44),point(62,34),0xBFE3EE)
            case .livro:
                a.box(-0.42,-0.32,0.84,0.64,0,5,top: 0x7A4A8A,left: 0x5A3466,right: 0x45284E)
                a.box(-0.38,-0.28,0.76,0.56,5,2,top: 0xF2E8CE,left: 0xD8C69A,right: 0xB8A276)
                a.c.line(point(55,52),point(55,68),0x8A9A92)
            case .globo:
                a.box(-0.08,-0.08,0.16,0.16,0,8,top: 0x8A6A50,left: 0x6E5238,right: 0x543E2A)
                a.c.ellipse(34,26,42,42,0x4AA8D8); a.c.ellipse(42,36,16,12,0x3FA66A)
                a.c.ellipse(58,50,14,10,0x3FA66A)
            case .trofeu:
                a.c.poly([point(40,34),point(70,34),point(64,54),point(46,54)],0xE8C15A)
                a.box(-0.08,-0.08,0.16,0.16,0,8,top: 0xB8923E,left: 0x96762E,right: 0x7A5E24)
                a.box(-0.3,-0.2,0.6,0.4,0,3,top: 0x6E5A4E,left: 0x4E3E34,right: 0x3A2E28)
            case .xadrez:
                a.box(-0.3,-0.3,0.6,0.6,0,4,top: 0x3A3A44,left: 0x2A2A32,right: 0x1E1E24)
                a.c.poly([point(44,64),point(66,64),point(60,40),point(72,30),point(58,28),point(52,38),point(42,34)],0xE8E4DA)
                a.c.ellipse(56,44,5,5,0x2A2A32)
            case .foguete:
                a.c.poly([point(55,18),point(68,44),point(68,66),point(42,66),point(42,44)],0xE8E4DA)
                a.c.ellipse(49,38,12,12,0x4AA8D8)
                a.c.poly([point(42,56),point(32,72),point(42,72)],0xE86A4A)
                a.c.poly([point(68,56),point(78,72),point(68,72)],0xE86A4A)
                a.c.poly([point(50,72),point(60,72),point(55,84)],0xE8A13A)
            case .guitarra:
                a.c.ellipse(36,48,34,30,0xC65A3A); a.c.ellipse(48,56,12,12,0x5A2E1E)
                a.c.line(point(64,52),point(86,24),0x8A5A3A); a.c.rect(82,18,8,10,0x6E4528)
            case .camera:
                a.box(-0.5,-0.3,1.0,0.6,0,14,top: 0x3A3A44,left: 0x2A2A32,right: 0x1E1E24)
                a.c.ellipse(42,40,26,26,0x5A6A7A); a.c.ellipse(49,47,12,12,0xBFE3EE)
                a.c.rect(70,36,7,6,0xE8C15A)
            case .fone:
                a.c.ellipse(34,28,42,38,0x2E3E4A); a.c.ellipse(42,36,26,24,0xF2E8CE)
                a.box(-0.58,-0.18,0.22,0.36,8,15,top: 0xE86AA8,left: 0xB84A82,right: 0x8A3462)
                a.box(0.36,-0.18,0.22,0.36,8,15,top: 0xE86AA8,left: 0xB84A82,right: 0x8A3462)
            case .relogio:
                a.c.ellipse(34,28,42,42,0xF4F0E6); a.c.ellipse(38,32,34,34,0xD8E4E2)
                a.c.line(point(55,49),point(55,38),0x2E3E4A); a.c.line(point(55,49),point(64,54),0x2E3E4A)
                a.box(-0.3,-0.15,0.6,0.3,0,4,top: 0x6E5A4E,left: 0x4E3E34,right: 0x3A2E28)
            case .cristal:
                a.c.poly([point(55,20),point(70,52),point(62,74),point(48,74),point(40,52)],0xB88AE8)
                a.c.poly([point(55,20),point(62,74),point(48,74)],0x9A6AD8)
                a.c.poly([point(38,48),point(48,74),point(34,74)],0x8AC6E8)
            case .gato:
                a.c.ellipse(36,44,38,28,0xE8A13A); a.c.ellipse(62,34,24,22,0xF0B45A)
                a.c.poly([point(64,36),point(66,26),point(72,34)],0xE8A13A)
                a.c.poly([point(76,36),point(80,27),point(84,36)],0xE8A13A)
                a.c.ellipse(70,44,4,5,0x2A2A32); a.c.line(point(36,56),point(24,44),0xE8A13A)
            case .cachorro:
                a.c.ellipse(34,46,40,26,0xB88A5A); a.c.ellipse(62,36,24,22,0xC99A68)
                a.c.ellipse(62,36,10,18,0x8A5A3A); a.c.ellipse(74,46,4,5,0x2A2A32)
                a.c.line(point(34,54),point(24,42),0xB88A5A)
            case .skate:
                a.box(-0.65,-0.18,1.3,0.36,4,3,top: 0xE86AA8,left: 0xB84A82,right: 0x8A3462)
                a.c.ellipse(36,66,10,10,0xF4F0E6); a.c.ellipse(66,66,10,10,0xF4F0E6)
            case .lampada:
                a.box(-0.3,-0.2,0.6,0.4,0,4,top: 0x3A3A44,left: 0x2A2A32,right: 0x1E1E24)
                a.c.line(point(55,68),point(55,44),0x8A9A92)
                a.c.poly([point(38,44),point(72,44),point(62,24),point(48,24)],0xE8C15A)
                a.c.ellipse(48,40,14,10,0xFFF0B8)
            case .calculadora:
                a.box(-0.38,-0.5,0.76,1.0,0,4,top: 0x3A4A55,left: 0x2A363E,right: 0x1E282E)
                a.c.rect(42,40,26,10,0xBFE3C6)
                for r in 0..<3 { for c in 0..<3 { a.c.rect(42+c*9,56+r*8,6,5,0x8AA7A0) } }
            case .mapa:
                a.box(-0.55,-0.4,1.1,0.8,0,2,top: 0xE8DCC0,left: 0xC9B489,right: 0xA98F63)
                a.c.line(point(34,66),point(52,52),0xE86A4A); a.c.line(point(52,52),point(72,60),0xE86A4A)
                a.c.ellipse(68,54,9,9,0xC65A5A); a.c.ellipse(40,40,12,9,0x8AC68A)
            case .pincel:
                a.box(-0.3,-0.3,0.6,0.6,0,12,top: 0x4AA8D8,left: 0x347A9E,right: 0x265A76)
                a.c.line(point(48,52),point(40,26),0x8A5A3A); a.c.line(point(56,52),point(56,22),0xE86AA8)
                a.c.line(point(64,52),point(72,28),0xE8C15A)
            case .bola:
                a.c.ellipse(34,30,42,42,0xF4F0E6)
                a.c.ellipse(48,44,14,14,0x2A2A32); a.c.ellipse(38,34,10,10,0x2A2A32)
                a.c.ellipse(64,58,10,10,0x2A2A32)
            case .coruja:
                a.c.ellipse(38,30,34,42,0x8A6A4A); a.c.ellipse(42,36,12,12,0xF4F0E6)
                a.c.ellipse(56,36,12,12,0xF4F0E6); a.c.ellipse(46,40,5,5,0x2A2A32)
                a.c.ellipse(60,40,5,5,0x2A2A32); a.c.poly([point(51,50),point(59,50),point(55,56)],0xE8A13A)
            case .vela:
                a.box(-0.25,-0.25,0.5,0.5,0,16,top: 0xF4E8D8,left: 0xD8C6AE,right: 0xB8A288)
                a.c.ellipse(49,24,12,18,0xE8A13A); a.c.ellipse(52,30,6,10,0xFFF0B8)
            case .miniatura:
                a.box(-0.55,-0.3,1.1,0.6,4,8,top: 0xC65A5A,left: 0x9E4646,right: 0x7E3838)
                a.box(-0.3,-0.25,0.6,0.5,12,7,top: 0xBFE3EE,left: 0x7FB3C6,right: 0x5A8A9E)
                a.c.ellipse(34,62,12,12,0x2A2A32); a.c.ellipse(64,62,12,12,0x2A2A32)
            case .aquario:
                a.box(-0.55,-0.4,1.1,0.8,0,18,top: 0x9AD8E8,left: 0x5AA8BE,right: 0x42849A)
                a.c.ellipse(42,48,20,12,0xE88A3A); a.c.poly([point(42,54),point(34,46),point(34,62)],0xE86A2A)
                a.c.ellipse(66,40,6,6,0xDFF4FA); a.c.ellipse(72,48,4,4,0xDFF4FA)
            }
        default: break
        }
        return a.c.texture()
    }

    static func person(role: AgentRole, frame: Int, seated: Bool) -> SKTexture {
        person(appearance: AgentAppearanceStyle.defaultIndex(for: role), frame: frame, seated: seated)
    }

    /// Bonequinho por estilo da grade (10 estilos, 5 masc. e 5 fem.).
    static func person(appearance: Int, frame: Int, seated: Bool,
                       identityColor: UInt32? = nil) -> SKTexture {
        let style = AgentAppearanceStyle.style(appearance)
        var c = PixelCanvas(24,32)
        // Roupa na cor de identidade do agente, quando definida.
        let shirt = identityColor ?? style.shirt
        let hair = style.hair
        let skin = style.skin
        let pants = style.pants
        if seated {
            c.rect(8,23,4,6,pants); c.rect(13,23,4,6,pants)
            c.rect(7,28,5,2,0x24303E); c.rect(13,28,5,2,0x24303E)
            c.rect(7,17,11,9,0x304253)
            c.rect(8,17,9,7,shirt)
            c.rect(9,18,2,5,0xA7BBA7)
            c.rect(5,17 + (frame % 2),3,5,shirt)
            c.rect(5,16 + (frame % 2),3,2,skin)
            c.rect(17,17 + ((frame+1) % 2),3,5,shirt)
            c.rect(17,16 + ((frame+1) % 2),3,2,skin)
            c.rect(10,14,5,4,skin)
            c.rect(7,6,11,9,hair)
            c.rect(8,4,9,3,hair)
            c.rect(6,7,12,5,hair)
            switch style.hairStyle {
            case 1: c.rect(9,2,2,3,hair); c.rect(13,2,2,3,hair)
            case 2: c.rect(7,12,10,6,hair)
            case 3: c.ellipse(10,1,5,5,hair)
            case 4: c.rect(5,5,14,6,hair); c.rect(6,3,12,3,hair)
            default: break
            }
            if style.accessory == 2 { c.rect(6,8,2,5,0x374B57); c.rect(17,8,2,5,0x374B57) }
            return c.texture()
        }
        let bob = frame == 1 || frame == 3 ? 1 : 0
        func r(_ x: Int,_ y: Int,_ w: Int,_ h: Int,_ col: UInt32) {
            c.rect(x,y+bob,w,h,col)
        }
        let step = frame == 1 ? 2 : frame == 3 ? -2 : 0
        r(8,23,4,6+max(0,step),pants)
        r(13,23,4,6+max(0,-step),pants)
        r(7,28+max(0,step),5,2,0x24303E)
        r(13,28+max(0,-step),5,2,0x24303E)
        if style.female {
            // Saia/vestido sobre as pernas.
            r(6,20,13,5,shirt); r(7,24,11,2,shirt)
        }
        r(7,15,11,10,0x304253)
        r(8,15,9,8,shirt)
        r(9,16,2,5,0xD0D3B1)
        r(6,16,2,7,shirt); r(6,22,2,3,skin)
        r(17,16,2,7,shirt); r(17,22,2,3,skin)
        r(10,13,5,3,skin)
        r(7,5,11,9,hair)
        r(8,7,10,7,skin)
        r(7,4,10,3,hair); r(6,6,12,3,hair)
        r(7,8,2,4,hair); r(15,6,3,3,hair)
        r(10,9,2,1,0xE8C19C)
        r(11,10,1,2,0x302D38); r(15,10,1,2,0x302D38)
        switch style.hairStyle {
        case 1: r(9,2,2,3,hair); r(13,2,2,3,hair)
        case 2: r(6,8,2,9,hair); r(17,8,2,8,hair)
        case 3: c.ellipse(10,1+bob,5,5,hair)
        case 4: r(5,4,14,5,hair); r(6,8,2,5,hair); r(17,8,2,5,hair)
        default: break
        }
        switch style.accessory {
        case 1: r(9,9,8,1,0x394552); r(10,10,3,2,0x48535A); r(14,10,3,2,0x48535A)
        case 2: r(6,8,2,5,0x374B57); r(17,8,2,5,0x374B57)
        case 3: r(11,15,2,7,0xA83E3E)
        case 4: r(6,11,1,2,0xE8C15A); r(18,11,1,2,0xE8C15A); r(10,3,5,2,0xE57C7C)
        default: break
        }
        return c.texture()
    }

    /// O Fiscal: terno escuro, gravata dourada e prancheta — distinto dos agentes.
    static func fiscalPerson(frame: Int, seated: Bool) -> SKTexture {
        var c = PixelCanvas(24,32)
        let suit: UInt32 = 0x2E2A4A
        let gold: UInt32 = 0xE8C15A
        let hair: UInt32 = 0x2A2A33
        let skin: UInt32 = 0xDDA97E
        if seated {
            c.rect(8,23,4,6,0x232038); c.rect(13,23,4,6,0x2E2A4A)
            c.rect(7,28,5,2,0x1A1828); c.rect(13,28,5,2,0x1A1828)
            c.rect(7,17,11,9,0x232038)
            c.rect(8,17,9,7,suit)
            c.rect(11,17,2,6,gold)
            c.rect(5,17 + (frame % 2),3,5,suit)
            c.rect(5,16 + (frame % 2),3,2,skin)
            c.rect(17,17 + ((frame+1) % 2),3,5,suit)
            c.rect(17,16 + ((frame+1) % 2),3,2,skin)
            c.rect(10,14,5,4,skin)
            c.rect(7,6,11,9,hair)
            c.rect(8,4,9,3,hair)
            c.rect(6,7,12,5,hair)
            c.rect(8,6,6,2,0x4A4A5E)
            return c.texture()
        }
        let bob = frame == 1 || frame == 3 ? 1 : 0
        func r(_ x: Int,_ y: Int,_ w: Int,_ h: Int,_ col: UInt32) {
            c.rect(x,y+bob,w,h,col)
        }
        let step = frame == 1 ? 2 : frame == 3 ? -2 : 0
        r(8,23,4,6+max(0,step),0x232038)
        r(13,23,4,6+max(0,-step),0x2E2A4A)
        r(7,28+max(0,step),5,2,0x1A1828)
        r(13,28+max(0,-step),5,2,0x1A1828)
        r(7,15,11,10,0x232038)
        r(8,15,9,8,suit)
        r(11,15,2,7,gold)
        r(6,16,2,7,suit); r(6,22,2,3,skin)
        r(17,16,2,7,suit); r(17,22,2,3,skin)
        // Prancheta na mão.
        r(17,20,5,7,0x8A6A50); r(18,21,3,5,0xEFE3C2)
        r(10,13,5,3,skin)
        r(7,5,11,9,hair)
        r(8,7,10,7,skin)
        r(7,4,10,3,hair); r(6,6,12,3,hair)
        r(7,8,2,4,hair); r(15,6,3,3,hair)
        r(11,10,1,2,0x302D38); r(15,10,1,2,0x302D38)
        // Óculos do Fiscal.
        r(9,9,8,1,0x394552); r(10,10,3,2,0x48535A); r(14,10,3,2,0x48535A)
        return c.texture()
    }

    /// O agente de TI (sistema): camiseta azul-petróleo e fone de
    /// ouvido. Sentado mexe no computador; em pé anda pela sala,
    /// mexe no servidor e ajeita a planta (vida de NPC).
    static func tiPerson(frame: Int = 0, seated: Bool) -> SKTexture {
        var c = PixelCanvas(24,32)
        let shirt: UInt32 = 0x1E5A6E
        let hair: UInt32 = 0x1A1A22
        let skin: UInt32 = 0xC98A5E
        if seated {
            c.rect(8,23,4,6,0x24303E); c.rect(13,23,4,6,0x2E3E4A)
            c.rect(7,28,5,2,0x141C24); c.rect(13,28,5,2,0x141C24)
            c.rect(7,17,11,9,0x173E4A)
            c.rect(8,17,9,7,shirt)
            c.rect(11,18,3,3,0x7CD6BD)
            c.rect(5,17 + (frame % 2),3,5,shirt)
            c.rect(5,16 + (frame % 2),3,2,skin)
            c.rect(17,17 + ((frame+1) % 2),3,5,shirt)
            c.rect(17,16 + ((frame+1) % 2),3,2,skin)
            c.rect(10,14,5,4,skin)
            c.rect(7,6,11,9,hair)
            c.rect(8,4,9,3,hair)
            c.rect(6,7,12,5,hair)
            // Fone de ouvido do TI.
            c.rect(5,8,3,6,0xE8C15A); c.rect(17,8,3,6,0xE8C15A)
            c.rect(6,5,13,2,0xE8C15A)
            return c.texture()
        }
        let bob = frame == 1 || frame == 3 ? 1 : 0
        func r(_ x: Int,_ y: Int,_ w: Int,_ h: Int,_ col: UInt32) {
            c.rect(x,y+bob,w,h,col)
        }
        let step = frame == 1 ? 2 : frame == 3 ? -2 : 0
        r(8,23,4,6+max(0,step),0x24303E)
        r(13,23,4,6+max(0,-step),0x2E3E4A)
        r(7,28+max(0,step),5,2,0x141C24)
        r(13,28+max(0,-step),5,2,0x141C24)
        r(7,15,11,10,0x173E4A)
        r(8,15,9,8,shirt)
        r(11,16,3,3,0x7CD6BD)
        r(6,16,2,7,shirt); r(6,22,2,3,skin)
        r(17,16,2,7,shirt); r(17,22,2,3,skin)
        r(10,13,5,3,skin)
        r(7,5,11,9,hair)
        r(8,7,10,7,skin)
        r(7,4,10,3,hair); r(6,6,12,3,hair)
        r(7,8,2,4,hair); r(15,6,3,3,hair)
        r(11,10,1,2,0x302D38); r(15,10,1,2,0x302D38)
        // Fone de ouvido do TI.
        r(5,8,3,6,0xE8C15A); r(17,8,3,6,0xE8C15A)
        r(6,5,13,2,0xE8C15A)
        return c.texture()
    }
}
