import UIKit
import SpriteKit
import SwiftUI

final class OfficeScene: SKScene {
    private let world = SKNode()
    private var people: [UUID: PersonNode] = [:]
    private var fiscalNode: PersonNode?
    private var fiscalSnapshot: FiscalState?
    var onFiscalSelect: (() -> Void)?
    var onTISelect: (() -> Void)?
    var onDirectorSelect: (() -> Void)?
    private var tiNode: PersonNode?
    private var tiSnapshot: TIState?
    private var hoverTI = false
    /// Clique na pilha de Atas sobre a mesa de reuniões.
    var onAtasSelect: (() -> Void)?
    var onInfirmarySelect: (() -> Void)?
    private var textures: [String: SKTexture] = [:]
    private var snapshots: [ActorState] = []
    var onSelect: ((UUID?) -> Void)?
    /// Bonequinho sob o mouse (nome no balão, sem duplicar balão).
    private var hoveredID: UUID?
    private var hoverFiscal = false
    private var lastSelected: UUID?
    private var lastFiscalHasModel = false
    var zoom: CGFloat = 1 { didSet { layoutWorld() } }
    var pan = CGPoint.zero { didSet { layoutWorld() } }
    func resetView() { pan = .zero; zoom = 1 }

    override func didMove(to view: SKView) {
        backgroundColor = color(0x182A34)
        if world.parent == nil {
            addChild(world)
            let floor = SKSpriteNode(texture: OfficeArt.floor())
            floor.anchorPoint = .zero
            floor.position = .zero
            floor.zPosition = 0
            world.addChild(floor)
            // Vidro translúcido dos anexos norte, em faixas de 0.5
            // para cada trecho ter a profundidade da sua posição:
            // na frente de quem está dentro de Marketing/Financeiro
            // e atrás de quem está no escritório principal.
            for step in 0..<34 {
                let from = Double(step) * 0.5
                let glass = SKSpriteNode(texture: OfficeArt.glassOverlay(from: from, to: from + 0.5))
                glass.anchorPoint = .zero
                glass.position = .zero
                glass.zPosition = 20 + from + 0.25 + 0.35
                world.addChild(glass)
            }
            // Profundidade isométrica única: z = 20 + x + y para
            // móveis e agentes (quem tem x+y maior está na frente).
            func place(_ kind: String, _ x: Double, _ y: Double, z: Double? = nil) {
                let t = textures[kind] ?? OfficeArt.object(kind)
                textures[kind] = t
                let node = SKSpriteNode(texture: t)
                node.anchorPoint = CGPoint(x: 0.5, y: 18.0/t.size().height)
                let p = OfficeArt.project(x,y)
                node.position = CGPoint(x: p.x, y: OfficeArt.size.height-p.y)
                node.zPosition = z ?? (20+x+y)
                world.addChild(node)
            }
            // Mesas de trabalho (esquerda).
            for (x,y) in [(2.5,2.0),(5.5,2),(8.5,2),(2.5,5),(5.5,5),(8.5,5)] {
                place("desk",x,y)
                place("chair",x,y+1)
            }
            // Anexos norte ampliados (y -4.6–0): Marketing
            // (x 0–8.5) e Financeiro (x 8.5–17), mesas afastadas da
            // janela do fundo e da divisória, circulação até a porta.
            for (x,y) in [(1.6,-3.2),(3.9,-3.2),(6.0,-3.2),
                          (10.0,-3.2),(12.3,-3.2),(14.6,-3.2)] {
                place("desk",x,y)
                place("chair",x,y+1)
            }
            // Ala oeste: Design à esquerda do Marketing (x -6.5–0,
            // y -4.6–1.8) com 3 mesas; TI abaixo (y 1.8–7.2) com
            // dois servidores na parede oeste e 1 mesa/cadeira.
            for (x,y) in [(-5.0,-3.1),(-2.7,-3.1),(-3.85,-0.2)] {
                place("desk",x,y)
                place("chair",x,y+1)
            }
            // Servidores inteiros dentro da TI, sem invadir a parede oeste.
            place("server",-5.55,3.5)
            place("server",-5.55,5.5)
            place("desk",-3.4,4.2)
            place("chair",-3.4,5.2)
            place("plant",-0.65,6.55)
            place("plant",0.65,-0.65)
            place("plant",16.35,-0.65)
            // Placas discretas: pequenas, neutras e translúcidas,
            // sem cobrir mesas nem janelas.
            func roomSign(_ text: String, _ x: Double, _ y: Double) {
                let width = CGFloat(text.count) * 4.4 + 10
                let backing = SKShapeNode(rectOf: CGSize(width: width, height: 10), cornerRadius: 3)
                backing.fillColor = color(0x1E2E38).withAlphaComponent(0.55)
                backing.strokeColor = color(0x8AA7A0).withAlphaComponent(0.5)
                backing.lineWidth = 0.7
                let point = OfficeArt.project(x, y)
                backing.position = CGPoint(x: point.x, y: OfficeArt.size.height - point.y + 30)
                backing.zPosition = 60
                world.addChild(backing)
                let label = SKLabelNode(fontNamed: "Menlo")
                label.text = text
                label.fontSize = 6
                label.fontColor = color(0xD8E4E2).withAlphaComponent(0.9)
                label.verticalAlignmentMode = .center
                label.horizontalAlignmentMode = .center
                label.position = backing.position
                label.zPosition = 61
                world.addChild(label)
            }
            roomSign("DESIGN", -3.25, 0.2)
            roomSign("MARKETING", 4.25, 0)
            roomSign("FINANCEIRO", 12.75, 0)
            roomSign("TI", -3.25, 1.8)
            roomSign("DIRETOR", 19.4, 0.4)
            // Sala de reuniões (sala ao lado, à direita da divisória).
            place("meetingTable",14.25,3.9)
            // Pilha de Atas (notebook/documentos) sobre a mesa, clicável.
            place("documentStack",14.7,4.1)
            // Cadeiras em volta da mesa, cada uma de frente para
            // ela (encosto para fora), nos lugares dos agentes.
            place("chairS",13.2,2.4); place("chairS",15.3,2.4)
            place("chair",13.2,5.5); place("chair",15.3,5.5)
            place("chairE",11.95,3.9); place("chairW",16.55,3.9)
            place("plant",16.35,7.0)
            // Sala do Diretor (à direita das reuniões): mesa, cadeira,
            // notebook clicável e planta no canto.
            place("desk",19.4,3.4)
            place("chair",19.4,4.4)
            place("laptop",19.4,3.35, z: 20 + 19.4 + 3.35 + 2)
            place("plant",21.0,6.7)
            place("sofa",19.4,6.2)
            // Área de descanso (frente): sofás e plantas.
            place("sofa",2.4,9.9)
            place("sofa",5.4,9.9)
            place("plant",0.7,8.9)
            place("plant",7.3,8.9)
            // Área de café: bancada inteira a oeste da divisória do
            // Fiscal (x 11.5), mesinha e cadeiras sem sobrepor.
            place("coffee",9.65,8.95)
            place("roundTable",8.75,10.7)
            place("chairE",7.9,10.7)
            place("chairW",9.6,10.7)
            // Enfermaria: anexo fora da sala principal, colado ao lado
            // esquerdo da área de descanso (x -3.9–0, y 8.6–12).
            place("bed",-2.95,9.45)
            place("bed",-1.35,9.45)
            place("bed",-2.95,10.85)
            place("bed",-1.35,10.85)
            let infBacking = SKShapeNode(rectOf: CGSize(width: 58, height: 10), cornerRadius: 3)
            infBacking.fillColor = color(0x1E2E38).withAlphaComponent(0.55)
            infBacking.strokeColor = color(0xC65A5A).withAlphaComponent(0.6)
            infBacking.lineWidth = 0.7
            let infPoint = OfficeArt.project(-1.95, 8.7)
            infBacking.position = CGPoint(x: infPoint.x, y: OfficeArt.size.height - infPoint.y + 38)
            infBacking.zPosition = 60
            world.addChild(infBacking)
            let infSign = SKLabelNode(fontNamed: "Menlo-Bold")
            infSign.text = "+ ENFERMARIA"
            infSign.fontSize = 6
            infSign.fontColor = color(0xE8B4B4).withAlphaComponent(0.95)
            infSign.verticalAlignmentMode = .center
            infSign.horizontalAlignmentMode = .center
            infSign.position = infBacking.position
            infSign.zPosition = 61
            world.addChild(infSign)
            place("plant",1.35,0.7)
            place("plant",9.0,0.7)
            // Sala do Fiscal (canto inferior direito): mesa, cadeira e planta.
            place("desk",14.5,9.2)
            place("chair",14.2,10.1)
            place("plant",16.35,11.2)
            // Placa da sala na divisória.
            let signBacking = SKShapeNode(rectOf: CGSize(width: 60, height: 10), cornerRadius: 3)
            signBacking.fillColor = color(0x1E2E38).withAlphaComponent(0.55)
            signBacking.strokeColor = color(0xE8C15A).withAlphaComponent(0.55)
            signBacking.lineWidth = 0.7
            let signPoint = OfficeArt.project(12.7, 7.6)
            signBacking.position = CGPoint(x: signPoint.x, y: OfficeArt.size.height - signPoint.y + 27)
            signBacking.zPosition = 60
            world.addChild(signBacking)
            let sign = SKLabelNode(fontNamed: "Menlo-Bold")
            sign.text = "FISCAL · SISTEMA"
            sign.fontSize = 5.5
            sign.fontColor = color(0xE8D8A8).withAlphaComponent(0.95)
            sign.verticalAlignmentMode = .center
            sign.horizontalAlignmentMode = .center
            sign.position = signBacking.position
            sign.zPosition = 61
            world.addChild(sign)
        }
        layoutWorld()
    }

    override func didChangeSize(_ oldSize: CGSize) { layoutWorld() }

    private func layoutWorld() {
        guard size.width > 0, size.height > 0 else { return }
        // Zoom 1 = Fit: planta inteira visível, ocupando 20% a mais
        // de área que antes (escala x raiz de 1,2), centrada no
        // conteúdo real da planta (não no canvas com folgas). Em
        // janela pequena, o Fit de verdade manda: nunca corta sala.
        let content = CGRect(x: 120, y: 55, width: 645, height: 365)
        let fit = min(size.width / content.width, size.height / content.height) * 0.985
        let legacy = min(size.width / OfficeArt.size.width,
                         size.height / OfficeArt.size.height) * 0.96
        let scale = min(fit, legacy * 1.0954) * zoom
        world.setScale(scale)
        world.position = CGPoint(
            x: size.width/2 - content.midX*scale + pan.x,
            y: size.height/2 - (OfficeArt.size.height - content.midY)*scale + pan.y)
    }

    func sync(_ actors: [ActorState], selected: UUID?, fiscal: FiscalState, fiscalHasModel: Bool, ti: TIState = TIState()) {
        snapshots = actors
        lastSelected = selected
        lastFiscalHasModel = fiscalHasModel
        let ids = Set(actors.map(\.id))
        for id in Array(people.keys) where !ids.contains(id) {
            people[id]?.removeFromParent()
            people.removeValue(forKey: id)
        }
        for actor in actors {
            let node: PersonNode
            if let existing = people[actor.id] { node = existing }
            else {
                node = PersonNode()
                people[actor.id] = node
                world.addChild(node)
            }
            let p = OfficeArt.project(actor.position.x,actor.position.y)
            node.position = CGPoint(x: p.x, y: OfficeArt.size.height-p.y)
            let frame = actor.activity == .walking ? Int(actor.movingTime*8) % 4 :
                (actor.activity == .working ? Int(actor.remaining*2) % 2 : 0)
            let seated = actor.activity == .working || actor.activity == .resting || actor.activity == .waiting || actor.activity == .talking || actor.activity == .infirmary
            // Mesma profundidade dos móveis; sentado fica na frente
            // da própria cadeira/sofá/maca, andando só um fio à frente.
            node.zPosition = 20 + actor.position.sum + (seated ? 0.6 : 0.15)
            let key = "style\(actor.agent.appearance)-\(frame)-\(seated)"
            let texture: SKTexture
            if let cached = textures[key] { texture = cached }
            else {
                texture = OfficeArt.person(appearance: actor.agent.appearance, frame: frame, seated: seated)
                textures[key] = texture
            }
            // Balão de atividade tem prioridade; depois conversa e descanso.
            let bubble = !actor.bubbleText.isEmpty ? actor.bubbleText :
                (actor.activity == .talking && actor.speaking ? actor.line :
                (actor.activity == .resting ? "Zzz" :
                (actor.activity == .infirmary ? "Na enfermaria — modelo fora do ar" : "")))
            let style: BubbleStyle = !actor.bubbleText.isEmpty ? actor.bubbleStyle : .normal
            // Mouse sobre o bonequinho: o nome entra no MESMO balão
            // (integrado ao de atividade, nunca um segundo balão).
            let shownBubble = hoveredID == actor.id
                ? (bubble.isEmpty ? actor.agent.name : "\(actor.agent.name) · \(bubble)")
                : bubble
            node.update(texture: texture, selected: selected == actor.id, flip: actor.facingLeft,
                        bubble: shownBubble, style: style, tint: actor.agent.colorHex)
        }
        // O Fiscal na sala dele (ou em ronda).
        fiscalSnapshot = fiscal
        let fNode: PersonNode
        if let existing = fiscalNode { fNode = existing }
        else {
            fNode = PersonNode()
            fiscalNode = fNode
            world.addChild(fNode)
        }
        let fp = OfficeArt.project(fiscal.position.x, fiscal.position.y)
        fNode.position = CGPoint(x: fp.x, y: OfficeArt.size.height - fp.y)
        let fFrame = fiscal.isWalking ? Int(fiscal.movingTime * 8) % 4 : 0
        let fSeated = !fiscal.isWalking && fiscal.destination == .fiscalRoom
        fNode.zPosition = 20 + fiscal.position.sum + (fSeated ? 0.6 : 0.15)
        let fKey = "fiscal-\(fFrame)-\(fSeated)"
        let fTexture: SKTexture
        if let cached = textures[fKey] { fTexture = cached }
        else {
            fTexture = OfficeArt.fiscalPerson(frame: fFrame, seated: fSeated)
            textures[fKey] = fTexture
        }
        let fBaseBubble = !fiscal.bubbleText.isEmpty ? fiscal.bubbleText :
            ("")
        let fBubble = hoverFiscal
            ? (fBaseBubble.isEmpty ? "Fiscal · Sistema" : "Fiscal · Sistema · \(fBaseBubble)")
            : fBaseBubble
        fNode.update(texture: fTexture, selected: false, flip: fiscal.facingLeft,
                     bubble: fBubble,
                     style: !fiscal.bubbleText.isEmpty ? fiscal.bubbleStyle : .failure,
                     tint: 0xE8C15A)
        // Agente de TI (sistema) sentado na mesa da sala de TI.
        tiSnapshot = ti
        let tNode: PersonNode
        if let existing = tiNode { tNode = existing }
        else {
            tNode = PersonNode()
            tiNode = tNode
            world.addChild(tNode)
        }
        let tp = OfficeArt.project(ti.position.x, ti.position.y)
        tNode.position = CGPoint(x: tp.x, y: OfficeArt.size.height - tp.y)
        tNode.zPosition = 20 + ti.position.sum + 0.6
        let tTexture: SKTexture
        if let cached = textures["ti"] { tTexture = cached }
        else {
            tTexture = OfficeArt.tiPerson(seated: true)
            textures["ti"] = tTexture
        }
        let tBubble = hoverTI
            ? (ti.bubbleText.isEmpty ? "TI · Sistema" : "TI · Sistema · \(ti.bubbleText)")
            : ti.bubbleText
        tNode.update(texture: tTexture, selected: false, flip: false,
                     bubble: tBubble, style: ti.bubbleStyle, tint: 0x57C6B2)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let location = touch.location(in: world)
        var best: UUID?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for actor in snapshots {
            let p = OfficeArt.project(actor.position.x, actor.position.y)
            let center = CGPoint(x: p.x, y: OfficeArt.size.height - p.y + 14)
            let d = hypot(center.x - location.x, center.y - location.y)
            if d < 30 && d < bestDistance { bestDistance = d; best = actor.id }
        }
        onSelect?(best)
    }
}

private final class PersonNode: SKNode {
    private let body = SKSpriteNode()
    private let ring = SKSpriteNode()
    private let bubble = SKNode()
    private let backing = SKShapeNode()
    private let label = SKLabelNode(fontNamed: "Menlo-Bold")
    private var lastBubble = ""
    private var lastTint: UInt32 = 0

    override init() {
        super.init()
        var shadow = PixelCanvas(24,10)
        shadow.ellipse(1,1,22,8,0x684F44)
        ring.texture = shadow.texture()
        ring.anchorPoint = CGPoint(x: 0.5,y: 0.5)
        ring.position = CGPoint(x: 0,y: 1)
        addChild(ring)
        body.anchorPoint = CGPoint(x: 0.5,y: 0)
        body.position = CGPoint(x: 0,y: 0)
        body.zPosition = 1
        addChild(body)
        bubble.zPosition = 90
        bubble.position = CGPoint(x: 0,y: 34)
        addChild(bubble)
        backing.fillColor = color(0xF1DDB2)
        backing.strokeColor = color(0x273B43)
        backing.lineWidth = 1
        backing.isAntialiased = false
        bubble.addChild(backing)
        label.fontSize = 6.4
        label.numberOfLines = 2
        label.preferredMaxLayoutWidth = 118
        label.fontColor = color(0x263842)
        label.verticalAlignmentMode = .center
        label.horizontalAlignmentMode = .center
        bubble.addChild(label)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func bubbleFrameInWorld() -> CGRect {
        guard !bubble.isHidden else { return .zero }
        let frame = backing.frame
        return CGRect(x: position.x + bubble.position.x + frame.minX,
                      y: position.y + bubble.position.y + frame.minY,
                      width: frame.width, height: frame.height)
    }

    func update(texture: SKTexture, selected: Bool, flip: Bool, bubble text: String,
                style: BubbleStyle = .normal, tint: UInt32) {
        body.texture = texture
        body.size = CGSize(width: 24,height: 32)
        body.xScale = flip ? -1 : 1
        if selected && lastTint != tint {
            var c = PixelCanvas(28,12)
            c.poly([point(14,0),point(27,6),point(14,11),point(0,6)],tint)
            c.poly([point(14,2),point(24,6),point(14,9),point(3,6)],0x684F44)
            ring.texture = c.texture()
            lastTint = tint
        }
        ring.size = selected ? CGSize(width: 28,height: 12) : CGSize(width: 24,height: 10)
        bubble.isHidden = text.isEmpty
        if text.isEmpty { lastBubble = "" }
        // Balãozinho na cor do agente; erro continua vermelho.
        switch style {
        case .failure:
            backing.fillColor = color(0xF2C4C4); backing.strokeColor = color(0xB33A3A)
            label.fontColor = color(0x5A1616)
        default:
            backing.fillColor = color(tint).withAlphaComponent(style == .working ? 0.92 : 0.78)
            backing.strokeColor = color(tint)
            label.fontColor = color(0x10202B)
        }
        if text != lastBubble && !text.isEmpty {
            label.text = text
            let labelSize = label.frame.size
            let width = max(28, labelSize.width + 10)
            let height = max(12, labelSize.height + 6)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: -width/2,y: 0))
            path.addLine(to: CGPoint(x: width/2,y: 0))
            path.addLine(to: CGPoint(x: width/2,y: height))
            path.addLine(to: CGPoint(x: -width/2,y: height))
            path.closeSubpath()
            let tail = CGMutablePath()
            tail.move(to: CGPoint(x: -3,y: 0))
            tail.addLine(to: CGPoint(x: 0,y: -4))
            tail.addLine(to: CGPoint(x: 4,y: 0))
            tail.closeSubpath()
            path.addPath(tail)
            backing.path = path
            label.position = CGPoint(x: 0,y: height/2)
            lastBubble = text
        }
    }
}

