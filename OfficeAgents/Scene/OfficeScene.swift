import AppKit
import SpriteKit
import SwiftUI

final class OfficeScene: SKScene {
    private let world = SKNode()
    /// Camada estática da planta (piso, vidro, móveis, placas):
    /// remontada quando as salas modulares da empresa mudam.
    private let staticWorld = SKNode()
    private var layout = OfficeLayout(rooms: CompanyRoom.legacyDefault)
    private var builtSignature = ""
    /// Salas modulares sem funcionário cadastrado: luz apagada.
    private var builtDarkRooms: Set<UUID> = []
    private var darkRooms: Set<UUID> {
        Set(companyRooms.filter { roomOccupancy[$0.id, default: 0] == 0 }.map(\.id))
    }
    /// Salas modulares da empresa atual, vindas da store.
    var companyRooms: [CompanyRoom] = CompanyRoom.legacyDefault {
        didSet { rebuildLayoutIfNeeded() }
    }
    /// Funcionários por sala: a sala cresce e ganha mesas com eles.
    var roomOccupancy: [UUID: Int] = [:] { didSet { rebuildLayoutIfNeeded() } }
    var principalCount: Int = 0 { didSet { rebuildLayoutIfNeeded() } }
    private func rebuildLayoutIfNeeded() {
        let newLayout = OfficeLayout(rooms: companyRooms, occupancy: roomOccupancy,
                                     principalCount: principalCount)
        guard newLayout.signature != builtSignature || darkRooms != builtDarkRooms else { return }
        layout = newLayout
        if world.parent != nil { buildStatic(); layoutWorld() }
    }
    private var people: [UUID: PersonNode] = [:]
    private var fiscalNode: PersonNode?
    private var fiscalSnapshot: FiscalState?
    var onFiscalSelect: (() -> Void)?
    var onTISelect: (() -> Void)?
    var onDirectorSelect: (() -> Void)?
    var onCEOSelect: (() -> Void)?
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
    /// Agente sob o mouse na barra lateral (mesmo balão de nome).
    var sidebarHoveredID: UUID?
    private var hoverFiscal = false
    private var lastSelected: UUID?
    private var lastFiscalHasModel = false
    private var lastTIHasModel = false
    var zoom: CGFloat = 1 { didSet { layoutWorld() } }
    /// Deslocamento da cena ao arrastar (pan), restaurado ao reabrir.
    var panOffset: CGPoint = .zero { didSet { layoutWorld() } }
    var onPanChanged: ((CGPoint) -> Void)?
    private var dragStart: CGPoint?
    private var panStart: CGPoint = .zero
    private var pendingClickLocation: CGPoint?
    private var didDragScene = false

    override func didMove(to view: SKView) {
        backgroundColor = color(0x182A34)
        view.window?.acceptsMouseMovedEvents = true
        if world.parent == nil {
            addChild(world)
            world.addChild(staticWorld)
            layout = OfficeLayout(rooms: companyRooms, occupancy: roomOccupancy, principalCount: principalCount)
            buildStatic()
        }
        layoutWorld()
    }

    /// Monta a planta: núcleo obrigatório sempre presente
    /// (principal de convivência, reuniões, Fiscal, TI,
    /// Enfermaria, Diretor, CEO) e cada sala modular no seu
    /// encaixe, com mesas, cadeiras e placa com o nome dela.
    private func buildStatic() {
        builtSignature = layout.signature
        builtDarkRooms = darkRooms
        staticWorld.removeAllChildren()
        textures = textures.filter { $0.key.hasPrefix("style") || $0.key.hasPrefix("fiscal") || $0.key == "ti" }
            let floor = SKSpriteNode(texture: OfficeArt.floor(rooms: layout.rooms, occupancy: roomOccupancy, principalCount: principalCount))
            floor.anchorPoint = .zero
            floor.position = .zero
            floor.zPosition = 0
            staticWorld.addChild(floor)
            // Vidro translúcido dos anexos norte, em faixas de 0.5
            // para cada trecho ter a profundidade da sua posição:
            // na frente de quem está dentro de Marketing/Financeiro
            // e atrás de quem está no escritório principal.
            for step in 0..<34 {
                let from = Double(step) * 0.5
                let glass = SKSpriteNode(texture: OfficeArt.glassOverlay(from: from, to: from + 0.5, rooms: layout.rooms, occupancy: roomOccupancy, principalCount: principalCount))
                glass.anchorPoint = .zero
                glass.position = .zero
                glass.zPosition = 20 + from + 0.25 + 0.35
                staticWorld.addChild(glass)
            }
            // Paredes da direita/frente translúcidas, na camada
            // da profundidade delas: acima dos objetos da área à
            // esquerda, sem escondê-los atrás do vidro.
            for wall in OfficeArt.rightWallOverlays(rooms: layout.rooms, occupancy: roomOccupancy, principalCount: principalCount) {
                let node = SKSpriteNode(texture: wall.texture)
                node.anchorPoint = .zero
                node.position = wall.position
                node.zPosition = wall.z
                staticWorld.addChild(node)
            }
            // Profundidade isométrica única: z = 20 + x + y para
            // móveis e agentes (quem tem x+y maior está na frente).
            func place(_ kind: String, _ x: Double, _ y: Double, z: Double? = nil,
                       scale: CGFloat = 1, lift: Double = 0) {
                let t = textures[kind] ?? OfficeArt.object(kind)
                textures[kind] = t
                let node = SKSpriteNode(texture: t)
                node.anchorPoint = CGPoint(x: 0.5, y: 18.0/t.size().height)
                node.setScale(scale)
                let p = OfficeArt.project(x,y)
                node.position = CGPoint(x: p.x, y: OfficeArt.size.height-p.y + lift)
                node.zPosition = z ?? (20+x+y)
                staticWorld.addChild(node)
            }
            // Mesas do principal: cada funcionário a sua, crescendo.
            for desk in layout.principalDesks.furniture {
                place("desk", desk.x, desk.y)
                place("chair", desk.x, desk.y + 1)
            }
            // Salas modulares presentes: mesas e cadeiras do
            // encaixe de cada uma, afastadas das paredes.
            for index in OfficeLayout.slots.indices {
                guard let room = layout.room(atSlot: index),
                      let slot = layout.slot(for: room) else { continue }
                for desk in slot.deskFurniture {
                    place("desk", desk.x, desk.y)
                    place("chair", desk.x, desk.y + 1)
                }
                if slot.isSouthWing {
                    place("plant", slot.x0 + 0.55, slot.y1 - 0.55)
                }
                // Personalidade do setor: objeto próprio no canto.
                place(room.kind.decorKind, slot.x1 - 0.62, slot.y1 - 0.62)
            }
            // Luz apagada: sala modular sem nenhum funcionário
            // cadastrado para atuar nela fica escurecida por
            // inteiro (piso, mesas e decoração); entrou um
            // funcionário, a ocupação muda e a luz acende.
            for index in OfficeLayout.slots.indices {
                guard let room = layout.room(atSlot: index),
                      builtDarkRooms.contains(room.id),
                      let slot = layout.slot(for: room) else { continue }
                let corners = [(slot.x0, slot.y0), (slot.x1, slot.y0),
                               (slot.x1, slot.y1), (slot.x0, slot.y1)]
                let path = CGMutablePath()
                for (i, corner) in corners.enumerated() {
                    let point = OfficeArt.project(corner.0, corner.1)
                    let scenePoint = CGPoint(x: point.x, y: OfficeArt.size.height - point.y)
                    if i == 0 { path.move(to: scenePoint) } else { path.addLine(to: scenePoint) }
                }
                path.closeSubpath()
                let shade = SKShapeNode(path: path)
                shade.fillColor = color(0x05090D).withAlphaComponent(0.58)
                shade.strokeColor = .clear
                shade.zPosition = 85
                staticWorld.addChild(shade)
            }
            // Objeto decorativo de cada agente: detalhe bem
            // pequeno sobre o tampo da mesa dele, permanente
            // enquanto o agente existir. Fica salvo no agente,
            // então acompanha a mudança de setor para a nova
            // mesa; agente apagado some da cena, a mesa fica
            // livre e o objeto sai com ele. Mesmo descansando,
            // sem modelo ou na Enfermaria (sem estação ativa),
            // o objeto continua numa mesa livre do setor dele.
            let stations = layout.stationSeats
            var usedStations = Set(snapshots.map(\.station).filter { $0 >= 0 })
            for actor in snapshots {
                guard let object = actor.agent.deskObject else { continue }
                var station = actor.station
                if station < 0 || station >= stations.count {
                    station = stations.indices.first { index in
                        guard !usedStations.contains(index) else { return false }
                        let candidate = stations[index]
                        if actor.agent.isCEO { return candidate.kind == .ceo }
                        if let roomID = actor.agent.roomID {
                            return candidate.roomID == roomID
                        }
                        return candidate.kind == actor.agent.room
                    } ?? -1
                    if station >= 0 { usedStations.insert(station) }
                }
                guard station >= 0, station < stations.count else { continue }
                let seat = stations[station].seat
                // Mesa fica 1 acima do assento; objeto no canto
                // direito do tampo, elevado à altura dele (13).
                place("deskobj-" + object.rawValue, seat.x + 0.62, seat.y - 1.24,
                      z: 20 + seat.x + seat.y + 1.2, scale: 0.27, lift: 13)
            }
            // TI obrigatória abaixo do encaixe oeste (y 1.8–7.2),
            // dois servidores na parede oeste e 1 mesa/cadeira.
            // Servidores inteiros dentro da TI, sem invadir a parede oeste.
            place("server",-5.55,3.5)
            place("server",-5.55,5.5)
            place("desk",-3.4,4.2)
            place("chair",-3.4,5.2)
            place("plant",-0.65,6.55)
            if layout.room(atSlot: 1) != nil { place("plant",0.65,-0.65) }
            if layout.room(atSlot: 2) != nil { place("plant",16.35,-0.65) }
            // Placas discretas: pequenas, neutras e translúcidas,
            // sem cobrir mesas nem janelas.
            func roomSign(_ text: String, _ x: Double, _ y: Double) {
                let width = min(84, CGFloat(text.count) * 4.4 + 10)
                let backing = SKShapeNode(rectOf: CGSize(width: width, height: 10), cornerRadius: 3)
                backing.fillColor = color(0x1E2E38).withAlphaComponent(0.55)
                backing.strokeColor = color(0x8AA7A0).withAlphaComponent(0.5)
                backing.lineWidth = 0.7
                let point = OfficeArt.project(x, y)
                backing.position = CGPoint(x: point.x, y: OfficeArt.size.height - point.y + 30)
                backing.zPosition = 90
                staticWorld.addChild(backing)
                let label = SKLabelNode(fontNamed: "Menlo")
                label.text = text
                label.fontSize = 6
                label.fontColor = color(0xD8E4E2).withAlphaComponent(0.9)
                label.verticalAlignmentMode = .center
                label.horizontalAlignmentMode = .center
                label.position = backing.position
                label.zPosition = 91
                staticWorld.addChild(label)
            }
            for index in OfficeLayout.slots.indices {
                guard let room = layout.room(atSlot: index),
                      let slot = layout.slot(for: room) else { continue }
                let signY = index == 0 ? 0.2 : (slot.isSouthWing ? slot.y0 + 0.2 : 0)
                roomSign(room.name.uppercased(), slot.centerX, signY)
            }
            roomSign("TI", -3.25, 1.8)
            roomSign("DIRETOR", 19.4, 0.4)
            roomSign("CEO", 19.4, 8.0)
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
            // Sala do CEO (abaixo do Diretor): mesa, cadeira,
            // notebook do quadro da empresa e planta.
            place("desk",19.4,9.4)
            place("chair",19.4,10.4)
            place("laptop",19.4,9.35, z: 20 + 19.4 + 9.35 + 2)
            place("plant",21.0,11.3)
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
            staticWorld.addChild(infBacking)
            let infSign = SKLabelNode(fontNamed: "Menlo-Bold")
            infSign.text = "+ ENFERMARIA"
            infSign.fontSize = 6
            infSign.fontColor = color(0xE8B4B4).withAlphaComponent(0.95)
            infSign.verticalAlignmentMode = .center
            infSign.horizontalAlignmentMode = .center
            infSign.position = infBacking.position
            infSign.zPosition = 61
            staticWorld.addChild(infSign)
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
            staticWorld.addChild(signBacking)
            let sign = SKLabelNode(fontNamed: "Menlo-Bold")
            sign.text = "FISCAL · SISTEMA"
            sign.fontSize = 5.5
            sign.fontColor = color(0xE8D8A8).withAlphaComponent(0.95)
            sign.verticalAlignmentMode = .center
            sign.horizontalAlignmentMode = .center
            sign.position = signBacking.position
            sign.zPosition = 61
            staticWorld.addChild(sign)

    }

    override func didChangeSize(_ oldSize: CGSize) { layoutWorld() }

    private func layoutWorld() {
        guard size.width > 0, size.height > 0 else { return }
        // Zoom 1 = Fit: planta inteira visível, ocupando 20% a mais
        // de área que antes (escala x raiz de 1,2), centrada no
        // conteúdo real da planta (não no canvas com folgas). Em
        // janela pequena, o Fit de verdade manda: nunca corta sala.
        // Conteúdo real da planta desta empresa: projeção dos
        // limites do grid, com folga para paredes e laje. Fit
        // inclui tudo, sem cortar sala nenhuma.
        let b = layout.bounds
        let corners = [OfficeArt.project(b.minX, b.minY), OfficeArt.project(b.maxX, b.minY),
                       OfficeArt.project(b.minX, b.maxY), OfficeArt.project(b.maxX, b.maxY)]
        let minPx = corners.map(\.x).min()! - 24
        let maxPx = corners.map(\.x).max()! + 24
        let minPy = corners.map(\.y).min()! - 64
        let maxPy = corners.map(\.y).max()! + 24
        let content = CGRect(x: minPx, y: minPy,
                             width: maxPx - minPx, height: maxPy - minPy)
        let fit = min(size.width / content.width, size.height / content.height) * 0.985
        let scale = fit * zoom
        world.setScale(scale)
        world.position = CGPoint(
            x: size.width/2 - content.midX*scale + panOffset.x,
            y: size.height/2 - (OfficeArt.size.height - content.midY)*scale + panOffset.y)
    }

    private var deskObjectSignature = ""
    func sync(_ actors: [ActorState], selected: UUID?, fiscal: FiscalState, fiscalHasModel: Bool, ti: TIState = TIState(), tiHasModel: Bool = false) {
        snapshots = actors
        let signature = actors.map { "\($0.id.uuidString):\($0.station):\($0.agent.deskObject?.rawValue ?? "-")" }
            .joined(separator: "|")
        if signature != deskObjectSignature {
            deskObjectSignature = signature
            if world.parent != nil { buildStatic() }
        }
        lastSelected = selected
        lastFiscalHasModel = fiscalHasModel
        lastTIHasModel = tiHasModel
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
                ((actor.activity == .working || actor.executingTask)
                    ? Int(Date().timeIntervalSince1970*2) % 2 : 0)
            let seated = actor.executingTask || actor.activity == .working || actor.activity == .resting || actor.activity == .waiting || actor.activity == .talking || actor.activity == .infirmary
            // Mesma profundidade dos móveis; sentado fica na frente
            // da própria cadeira/sofá/maca, andando só um fio à frente.
            node.zPosition = 20 + actor.position.sum + (seated ? 0.6 : 0.15)
            let key = "style\(actor.agent.appearance)-c\(actor.agent.identityColor.hex)-\(frame)-\(seated)"
            let texture: SKTexture
            if let cached = textures[key] { texture = cached }
            else {
                texture = OfficeArt.person(appearance: actor.agent.appearance, frame: frame, seated: seated,
                                               identityColor: actor.agent.identityColor.hex)
                textures[key] = texture
            }
            // Balão de atividade tem prioridade; depois conversa e descanso.
            let bubble = !actor.bubbleText.isEmpty ? actor.bubbleText :
                (actor.activity == .talking && actor.speaking ? actor.line :
                (actor.activity == .resting ? "Zzz" :
                (actor.activity == .infirmary ? "Na enfermaria — modelo fora do ar" : "")))
            let style: BubbleStyle = !actor.bubbleText.isEmpty ? actor.bubbleStyle : .normal
            // Mouse sobre o bonequinho ou sobre o agente na barra
            // lateral: o nome entra no MESMO balão (integrado ao de
            // atividade, nunca um segundo balão). Ao tirar o mouse,
            // volta só o balão de atividade, se houver.
            let shownBubble = (hoveredID == actor.id || sidebarHoveredID == actor.id)
                ? (bubble.isEmpty ? actor.agent.name : "\(actor.agent.name) · \(bubble)")
                : bubble
            node.update(texture: texture, selected: selected == actor.id, flip: actor.facingLeft,
                        bubble: shownBubble, style: style, tint: actor.agent.identityColor.hex)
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
        let fFrame = (fiscal.isWalking || fiscal.npcBusy)
            ? Int(fiscal.movingTime * 8) % 4 : 0
        let fSeated = !fiscal.isWalking && fiscal.seated
        fNode.zPosition = 20 + fiscal.position.sum + (fSeated ? 0.6 : 0.15)
        let fKey = "fiscal-\(fFrame)-\(fSeated)"
        let fTexture: SKTexture
        if let cached = textures[fKey] { fTexture = cached }
        else {
            fTexture = OfficeArt.fiscalPerson(frame: fFrame, seated: fSeated)
            textures[fKey] = fTexture
        }
        let fBaseBubble = !fiscal.bubbleText.isEmpty ? fiscal.bubbleText :
            (fiscalHasModel ? "" : "Sem modelo")
        let fBubble = hoverFiscal
            ? (fBaseBubble.isEmpty ? "Fiscal · Sistema" : "Fiscal · Sistema · \(fBaseBubble)")
            : fBaseBubble
        fNode.update(texture: fTexture, selected: false, flip: fiscal.facingLeft,
                     bubble: fBubble,
                     style: !fiscal.bubbleText.isEmpty ? fiscal.bubbleStyle
                         : (fiscalHasModel ? .normal : .failure), 
                     tint: 0xE8C15A)
        // Agente de TI (sistema) na sala dele: sem modelo estático
        // na mesa; com modelo, vida de NPC (servidor, planta…).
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
        let tFrame = (ti.isWalking || ti.npcBusy)
            ? Int(ti.movingTime * 8) % 4 : 0
        let tSeated = !ti.isWalking && ti.seated
        tNode.zPosition = 20 + ti.position.sum + (tSeated ? 0.6 : 0.15)
        let tKey = "ti-\(tFrame)-\(tSeated)"
        let tTexture: SKTexture
        if let cached = textures[tKey] { tTexture = cached }
        else {
            tTexture = OfficeArt.tiPerson(frame: tFrame, seated: tSeated)
            textures[tKey] = tTexture
        }
        let tBaseBubble = !ti.bubbleText.isEmpty ? ti.bubbleText
            : (tiHasModel ? "" : "Sem modelo")
        let tBubble = hoverTI
            ? (tBaseBubble.isEmpty ? "TI · Sistema" : "TI · Sistema · \(tBaseBubble)")
            : tBaseBubble
        tNode.update(texture: tTexture, selected: false, flip: ti.facingLeft,
                     bubble: tBubble,
                     style: !ti.bubbleText.isEmpty ? ti.bubbleStyle
                         : (tiHasModel ? .normal : .failure),
                     tint: 0x57C6B2)
    }

    override func mouseMoved(with event: NSEvent) {
        let location = event.location(in: world)
        var newHovered: UUID?
        var best = CGFloat.greatestFiniteMagnitude
        for actor in snapshots {
            let p = OfficeArt.project(actor.position.x, actor.position.y)
            let center = CGPoint(x: p.x, y: OfficeArt.size.height - p.y + 14)
            let distance = hypot(center.x - location.x, center.y - location.y)
            if distance < 24 && distance < best {
                best = distance
                newHovered = actor.id
            }
        }
        var newHoverFiscal = false
        var newHoverTI = false
        if newHovered == nil, let fiscal = fiscalSnapshot {
            let fp = OfficeArt.project(fiscal.position.x, fiscal.position.y)
            let center = CGPoint(x: fp.x, y: OfficeArt.size.height - fp.y + 14)
            newHoverFiscal = hypot(center.x - location.x, center.y - location.y) < 24
        }
        if newHovered == nil, !newHoverFiscal, let ti = tiSnapshot {
            let tp = OfficeArt.project(ti.position.x, ti.position.y)
            let center = CGPoint(x: tp.x, y: OfficeArt.size.height - tp.y + 14)
            newHoverTI = hypot(center.x - location.x, center.y - location.y) < 24
        }
        guard newHovered != hoveredID || newHoverFiscal != hoverFiscal
                || newHoverTI != hoverTI else { return }
        hoveredID = newHovered
        hoverFiscal = newHoverFiscal
        hoverTI = newHoverTI
        if let fiscal = fiscalSnapshot {
            sync(snapshots, selected: lastSelected, fiscal: fiscal,
                 fiscalHasModel: lastFiscalHasModel, ti: tiSnapshot ?? TIState(),
                 tiHasModel: lastTIHasModel)
        }
    }

    override func mouseExited(with event: NSEvent) {
        guard hoveredID != nil || hoverFiscal || hoverTI else { return }
        hoveredID = nil
        hoverFiscal = false
        hoverTI = false
        if let fiscal = fiscalSnapshot {
            sync(snapshots, selected: lastSelected, fiscal: fiscal,
                 fiscalHasModel: lastFiscalHasModel, ti: tiSnapshot ?? TIState(),
                 tiHasModel: lastTIHasModel)
        }
    }

    override func mouseDown(with event: NSEvent) {
        // Clique só se confirma ao soltar sem arrastar; arrastar
        // desloca a cena (pan) e a posição fica lembrada.
        dragStart = event.location(in: self)
        panStart = panOffset
        pendingClickLocation = event.location(in: world)
        didDragScene = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart else { return }
        let now = event.location(in: self)
        let delta = CGPoint(x: now.x - dragStart.x, y: now.y - dragStart.y)
        if hypot(delta.x, delta.y) > 4 { didDragScene = true }
        guard didDragScene else { return }
        panOffset = CGPoint(x: panStart.x + delta.x, y: panStart.y + delta.y)
        onPanChanged?(panOffset)
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil; pendingClickLocation = nil }
        guard !didDragScene, let location = pendingClickLocation else { return }
        handleClick(at: location)
    }

    private func handleClick(at location: CGPoint) {
        // Clique na pilha de Atas abre a lista de documentos.
        let stackPoint = OfficeArt.project(14.7, 4.1)
        let stackCenter = CGPoint(x: stackPoint.x + 4,
                                  y: OfficeArt.size.height - stackPoint.y + 16)
        if hypot(stackCenter.x - location.x, stackCenter.y - location.y) < 34 {
            onAtasSelect?(); return
        }
        // Clique na Enfermaria (macas/placa) abre o painel de reconexão.
        let infCorners = [(-3.9, 8.6), (0.0, 8.6), (0.0, 12.0), (-3.9, 12.0)].map { corner in
            let p = OfficeArt.project(corner.0, corner.1)
            return CGPoint(x: p.x, y: OfficeArt.size.height - p.y)
        }
        let infPath = CGMutablePath()
        infPath.move(to: infCorners[0])
        for corner in infCorners.dropFirst() { infPath.addLine(to: corner) }
        infPath.closeSubpath()
        if infPath.contains(location) {
            onInfirmarySelect?(); return
        }
        // Clique no Fiscal ou dentro da Sala do Fiscal abre o painel dele.
        if let fiscal = fiscalSnapshot {
            let fp = OfficeArt.project(fiscal.position.x, fiscal.position.y)
            let fiscalCenter = CGPoint(x: fp.x, y: OfficeArt.size.height - fp.y + 13)
            if hypot(fiscalCenter.x - location.x, fiscalCenter.y - location.y) < 28 {
                onFiscalSelect?(); return
            }
            if let node = fiscalNode,
               node.bubbleFrameInWorld().insetBy(dx: -4, dy: -4).contains(location) {
                onFiscalSelect?(); return
            }
            // Dentro do retângulo da sala (x 11.5–17, y 7.6–12 no grid).
            let corners = [(11.5, 7.6), (17.0, 7.6), (17.0, 12.0), (11.5, 12.0)].map { corner in
                let p = OfficeArt.project(corner.0, corner.1)
                return CGPoint(x: p.x, y: OfficeArt.size.height - p.y)
            }
            let roomPath = CGMutablePath()
            roomPath.move(to: corners[0])
            for corner in corners.dropFirst() { roomPath.addLine(to: corner) }
            roomPath.closeSubpath()
            if roomPath.contains(location) {
                onFiscalSelect?(); return
            }
        }
        // Clique no notebook/mesa do Diretor abre o desktop dele.
        let laptopPoint = OfficeArt.project(19.4, 3.35)
        let laptopCenter = CGPoint(x: laptopPoint.x,
                                   y: OfficeArt.size.height - laptopPoint.y + 16)
        if hypot(laptopCenter.x - location.x, laptopCenter.y - location.y) < 42 {
            onDirectorSelect?(); return
        }
        let directorCorners = [(17.0, 0.0), (21.8, 0.0), (21.8, 7.6), (17.0, 7.6)].map { corner in
            let p = OfficeArt.project(corner.0, corner.1)
            return CGPoint(x: p.x, y: OfficeArt.size.height - p.y)
        }
        let directorPath = CGMutablePath()
        directorPath.move(to: directorCorners[0])
        for corner in directorCorners.dropFirst() { directorPath.addLine(to: corner) }
        directorPath.closeSubpath()
        if directorPath.contains(location) {
            onDirectorSelect?(); return
        }
        // Clique no agente de TI ou dentro da sala de TI abre o painel.
        if let ti = tiSnapshot {
            let tp = OfficeArt.project(ti.position.x, ti.position.y)
            let tiCenter = CGPoint(x: tp.x, y: OfficeArt.size.height - tp.y + 13)
            if hypot(tiCenter.x - location.x, tiCenter.y - location.y) < 28 {
                onTISelect?(); return
            }
        }
        let tiCorners = [(-6.5, 1.8), (0.0, 1.8), (0.0, 7.2), (-6.5, 7.2)].map { corner in
            let p = OfficeArt.project(corner.0, corner.1)
            return CGPoint(x: p.x, y: OfficeArt.size.height - p.y)
        }
        let tiPath = CGMutablePath()
        tiPath.move(to: tiCorners[0])
        for corner in tiCorners.dropFirst() { tiPath.addLine(to: corner) }
        tiPath.closeSubpath()
        if tiPath.contains(location) {
            onTISelect?(); return
        }
        // Clique no CEO ou dentro da Sala do CEO abre o painel dele.
        let ceoCorners = [(17.0, 7.6), (21.8, 7.6), (21.8, 12.0), (17.0, 12.0)].map { corner in
            let p = OfficeArt.project(corner.0, corner.1)
            return CGPoint(x: p.x, y: OfficeArt.size.height - p.y)
        }
        let ceoPath = CGMutablePath()
        ceoPath.move(to: ceoCorners[0])
        for corner in ceoCorners.dropFirst() { ceoPath.addLine(to: corner) }
        ceoPath.closeSubpath()
        if ceoPath.contains(location) {
            onCEOSelect?(); return
        }
        if let ceo = snapshots.first(where: { $0.agent.isCEO }) {
            let p = OfficeArt.project(ceo.position.x, ceo.position.y)
            if hypot(p.x-location.x, OfficeArt.size.height-p.y+16-location.y) < 30 {
                onCEOSelect?(); return
            }
            if let node = people[ceo.id],
               node.bubbleFrameInWorld().insetBy(dx: -4, dy: -4).contains(location) {
                onCEOSelect?(); return
            }
        }
        // Clique no balão ou no agente (inclusive andando) abre a
        // janela dele focada em nova tarefa + fila atual.
        for actor in snapshots {
            guard let node = people[actor.id] else { continue }
            if node.bubbleFrameInWorld().insetBy(dx: -4, dy: -4).contains(location) {
                onSelect?(actor.id); return
            }
        }
        let closest = snapshots.min { a,b in
            func distance(_ actor: ActorState) -> CGFloat {
                let p = OfficeArt.project(actor.position.x,actor.position.y)
                return hypot(p.x-location.x, OfficeArt.size.height-p.y+13-location.y)
            }
            return distance(a) < distance(b)
        }
        if let actor = closest {
            let p = OfficeArt.project(actor.position.x,actor.position.y)
            if hypot(p.x-location.x, OfficeArt.size.height-p.y+16-location.y) < 30 {
                onSelect?(actor.id); return
            }
        }
        onSelect?(nil)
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

    /// Mistura duas cores hex; `weight` é o peso da primeira.
    private func blended(_ hex: UInt32, with other: UInt32, weight: CGFloat) -> NSColor {
        func channel(_ value: UInt32, _ shift: UInt32) -> CGFloat {
            CGFloat((value >> shift) & 0xFF) / 255
        }
        func mix(_ shift: UInt32) -> CGFloat {
            channel(hex, shift) * weight + channel(other, shift) * (1 - weight)
        }
        return NSColor(red: mix(16), green: mix(8), blue: mix(0), alpha: 1)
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
        // Balão inteiro na cor de identidade do agente: fundo
        // tingido, borda e texto na mesma paleta, para identificar
        // de relance quem está falando (atividade, tarefa, pauta
        // e hover com nome). Erro continua vermelho legível.
        backing.strokeColor = color(tint)
        backing.lineWidth = 2
        switch style {
        case .normal:
            backing.fillColor = blended(tint, with: 0xFFF6E3, weight: 0.42)
            label.fontColor = blended(tint, with: 0x16232A, weight: 0.45)
        case .working:
            backing.fillColor = blended(tint, with: 0xFFF6E3, weight: 0.58)
            label.fontColor = blended(tint, with: 0x16232A, weight: 0.40)
        case .success:
            backing.fillColor = blended(tint, with: 0xDFF5E2, weight: 0.45)
            label.fontColor = blended(tint, with: 0x16232A, weight: 0.45)
        case .failure:
            backing.fillColor = color(0xF2C4C4)
            backing.strokeColor = color(0xC0392B)
            label.fontColor = color(0x7A1F1F)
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

struct OfficeViewport: NSViewRepresentable {
    @ObservedObject var store: OfficeStore
    func makeNSView(context: Context) -> SKView {
        let view = HoverSKView()
        view.preferredFramesPerSecond = 60
        view.allowsTransparency = false
        let scene = OfficeScene(size: CGSize(width: 800,height: 500))
        scene.scaleMode = .resizeFill
        scene.onFiscalSelect = { [weak store] in
            store?.fiscalPanelVisible.toggle()
            if store?.fiscalPanelVisible == true {
                store?.detailsVisible = false
                store?.atasPanelVisible = false
                store?.tiPanelVisible = false
            }
        }
        scene.onTISelect = { [weak store] in
            guard let store else { return }
            store.tiPanelVisible.toggle()
            if store.tiPanelVisible {
                store.detailsVisible = false
                store.atasPanelVisible = false
                store.fiscalPanelVisible = false
                store.meetingPanelID = nil
            }
        }
        scene.onPanChanged = { [weak store] pan in
            store?.setScenePan(x: pan.x, y: pan.y)
        }
        scene.onDirectorSelect = { [weak store] in
            store?.directorPanelVisible = true
        }
        scene.onCEOSelect = { [weak store] in
            guard let store else { return }
            store.ceoPanelVisible.toggle()
            if store.ceoPanelVisible {
                store.detailsVisible = false
                store.atasPanelVisible = false
                store.fiscalPanelVisible = false
                store.tiPanelVisible = false
                store.meetingPanelID = nil
            }
        }
        scene.onInfirmarySelect = { [weak store] in
            guard let store else { return }
            store.infirmaryPanelVisible.toggle()
            if store.infirmaryPanelVisible {
                store.detailsVisible = false
                store.atasPanelVisible = false
                store.fiscalPanelVisible = false
                store.meetingPanelID = nil
            }
        }
        scene.onAtasSelect = { [weak store] in
            guard let store else { return }
            store.atasPanelVisible.toggle()
            if store.atasPanelVisible {
                store.detailsVisible = false
                store.fiscalPanelVisible = false
                store.meetingPanelID = nil
            }
        }
        scene.onSelect = { [weak store] id in
            guard let store else { return }
            if let id, store.selectedID == id && store.detailsVisible {
                store.detailsVisible = false
                store.detailsTaskFocus = false
            } else {
                store.selectedID = id
                store.detailsVisible = id != nil
                store.detailsTaskFocus = id != nil
                if id != nil { store.atasPanelVisible = false }
            }
        }
        view.presentScene(scene)
        return view
    }
    func updateNSView(_ view: SKView, context: Context) {
        guard let scene = view.scene as? OfficeScene else { return }
        if scene.zoom != store.zoom { scene.zoom = store.zoom }
        let pan = CGPoint(x: store.scenePanX, y: store.scenePanY)
        if scene.panOffset != pan { scene.panOffset = pan }
        scene.sidebarHoveredID = store.sidebarHoveredID
        var occupancy: [UUID: Int] = [:]
        var principal = 0
        for actor in store.actors where !actor.agent.isCEO
            && actor.agent.room != .ceo && actor.agent.room != .ti {
            if let roomID = actor.agent.roomID,
               store.companyRooms.contains(where: { $0.id == roomID }) {
                occupancy[roomID, default: 0] += 1
            } else if actor.agent.room.isOptionalModule,
                      let room = store.companyRooms.first(where: { $0.kind == actor.agent.room }) {
                occupancy[room.id, default: 0] += 1
            } else { principal += 1 }
        }
        if scene.roomOccupancy != occupancy { scene.roomOccupancy = occupancy }
        if scene.principalCount != principal { scene.principalCount = principal }
        if scene.companyRooms != store.companyRooms {
            scene.companyRooms = store.companyRooms
        }
        scene.sync(store.actors, selected: store.selectedID, fiscal: store.fiscalState,
                   fiscalHasModel: store.fiscalConfig.activeModel != nil,
                   ti: store.tiState,
                   tiHasModel: store.tiConfig.activeModel != nil)
    }
}

/// SKView que entrega mouseMoved/mouseExited à cena (nome no balão
/// ao passar o mouse sobre o bonequinho).
private final class HoverSKView: SKView {
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self, userInfo: nil))
    }
    override func mouseMoved(with event: NSEvent) {
        (scene as? OfficeScene)?.mouseMoved(with: event)
    }
    override func mouseExited(with event: NSEvent) {
        (scene as? OfficeScene)?.mouseExited(with: event)
    }
}
