import Foundation

@MainActor
final class OfficeOrchestrator {
    private var simulation: [ActorState] = []
    private(set) var events: [ActivityEvent] = []
    var actors: [ActorState] { simulation }
    /// O Fiscal: personagem próprio, fora da lista de agentes trabalhadores.
    private(set) var fiscal = FiscalState()
    /// Lugar do Fiscal na sala dele (atrás da mesa).
    static let fiscalHome = GridPoint(14.2, 10.1)
    /// O TI: personagem próprio, fora da lista de agentes trabalhadores.
    private(set) var ti = TIState()
    /// Lugar do TI na sala dele (atrás da mesa).
    static let tiHome = GridPoint(-3.4, 5.2)

    // MARK: - Vida de NPC do Fiscal e do TI
    // Sem modelo ativo ficam estáticos na mesa. Com modelo, de
    // tempos em tempos andam pela sala, mexem no computador, o TI
    // mexe no servidor, ajeitam a planta, se alongam — só para
    // simular vida no escritório. Pausa no trabalho de verdade:
    // fiscalização (ronda) ou manutenção (verificação) manda, e o
    // NPC volta para a mesa e espera.
    private var fiscalHasModel = false
    private var fiscalWorking = false
    private var tiHasModel = false
    private var tiWorking = false

    /// Um ponto da rotina de NPC: onde vai, sentado ou em pé, o
    /// que o balão diz e quanto tempo fica ali.
    private struct NPCSpot {
        let point: GridPoint
        let seated: Bool
        let bubble: String
        let stay: ClosedRange<Double>
    }
    private struct NPCRoutine {
        var wait = Double.random(in: 6...16)
        var stayRemaining: Double = 0
        var pending: NPCSpot?
        var bubble = ""
        var atDesk = true
    }
    private var fiscalNPC = NPCRoutine()
    private var tiNPC = NPCRoutine()

    private static let fiscalSpots: [NPCSpot] = [
        NPCSpot(point: fiscalHome, seated: true,
                bubble: "Mexendo no computador…", stay: 10...20),
        NPCSpot(point: GridPoint(15.7, 10.7), seated: false,
                bubble: "Ajeitando a planta…", stay: 6...10),
        NPCSpot(point: GridPoint(12.8, 11.2), seated: false,
                bubble: "Dando uma volta na sala…", stay: 5...9),
        NPCSpot(point: GridPoint(15.9, 8.6), seated: false,
                bubble: "Olhando a sala…", stay: 5...9),
        NPCSpot(point: GridPoint(13.1, 10.9), seated: false,
                bubble: "Se alongando…", stay: 5...8),
        NPCSpot(point: GridPoint(12.6, 8.4), seated: false,
                bubble: "Conferindo a porta…", stay: 4...7),
    ]
    private static let tiSpots: [NPCSpot] = [
        NPCSpot(point: tiHome, seated: true,
                bubble: "Mexendo no computador…", stay: 10...20),
        NPCSpot(point: GridPoint(-4.6, 3.5), seated: false,
                bubble: "Mexendo no servidor…", stay: 7...12),
        NPCSpot(point: GridPoint(-4.6, 5.5), seated: false,
                bubble: "Mexendo no servidor…", stay: 7...12),
        NPCSpot(point: GridPoint(-1.3, 6.2), seated: false,
                bubble: "Ajeitando a planta…", stay: 6...10),
        NPCSpot(point: GridPoint(-1.6, 3.2), seated: false,
                bubble: "Dando uma volta na sala…", stay: 5...9),
        NPCSpot(point: GridPoint(-2.2, 6.3), seated: false,
                bubble: "Se alongando…", stay: 5...8),
    ]

    /// O store informa a cada tick quem tem modelo e quem está em
    /// trabalho de verdade; é isso que liga/pausa a vida de NPC.
    func updateSystemAgents(fiscalHasModel: Bool, fiscalWorking: Bool,
                            tiHasModel: Bool, tiWorking: Bool) {
        self.fiscalHasModel = fiscalHasModel
        self.fiscalWorking = fiscalWorking
        self.tiHasModel = tiHasModel
        self.tiWorking = tiWorking
    }
    private let brain: any AgentBrain
    /// Planta modular da empresa: núcleo obrigatório fixo
    /// (principal de convivência com café/descanso/mesinhas,
    /// reuniões, Fiscal, TI, Enfermaria, Diretor, CEO) e salas
    /// opcionais nos encaixes da OfficeLayout.
    private(set) var layout: OfficeLayout
    /// Assentos: 0–5 principal, 6 TI, 7 CEO, depois as mesas de
    /// cada sala modular presente, na ordem dos encaixes.
    private var desks: [GridPoint] = []
    private var stationRoomIDs: [UUID?] = []
    private var stationKinds: [AgentRoom] = []

    private func rebuildStations() {
        let stations = layout.stationSeats
        desks = stations.map(\.seat)
        stationRoomIDs = stations.map(\.roomID)
        stationKinds = stations.map(\.kind)
    }

    /// Quantos funcionários cada sala tem (a sala cresce com isso).
    private func occupancy(of agents: [Agent]) -> (rooms: [UUID: Int], principal: Int) {
        var rooms: [UUID: Int] = [:]
        var principal = 0
        for agent in agents where !agent.isCEO && agent.room != .ceo && agent.room != .ti {
            if let roomID = agent.roomID, layout.rooms.contains(where: { $0.id == roomID }) {
                rooms[roomID, default: 0] += 1
            } else if agent.room.isOptionalModule,
                      let room = layout.rooms.first(where: { $0.kind == agent.room }) {
                rooms[room.id, default: 0] += 1
            } else {
                principal += 1
            }
        }
        return (rooms, principal)
    }

    /// Equipe mudou de tamanho/sala: planta recalcula o tamanho de
    /// cada sala, mesas novas aparecem e cada um volta à sua mesa.
    func refreshLayout() {
        let occ = occupancy(of: simulation.map(\.agent))
        let newLayout = OfficeLayout(rooms: layout.rooms, occupancy: occ.rooms,
                                     principalCount: occ.principal)
        guard newLayout.signature != layout.signature else { return }
        layout = newLayout
        rebuildStations()
        blocked = Self.makeBlocked(layout: layout)
        var used: Set<Int> = []
        for i in simulation.indices {
            guard simulation[i].agent.isConfigured else { continue }
            let station = stationIndices(for: simulation[i].agent)
                .first { !used.contains($0) } ?? -1
            simulation[i].station = station
            if station >= 0 { used.insert(station) }
            if simulation[i].activity != .infirmary,
               simulation[i].destination != .meeting,
               simulation[i].destination == .desk || simulation[i].activity == .working {
                if station >= 0 { travel(i, to: desks[station], destination: .desk) }
            }
        }
    }

    /// Nome da sala do agente, com o nome que o usuário deu ao módulo.
    func roomName(for agent: Agent) -> String {
        if let roomID = agent.roomID,
           let room = layout.rooms.first(where: { $0.id == roomID }) {
            return room.name
        }
        return agent.room.rawValue
    }

    private func stationIndices(for agent: Agent) -> [Int] {
        if agent.isCEO || agent.room == .ceo {
            return stationKinds.indices.filter { stationKinds[$0] == .ceo }
        }
        if let roomID = agent.roomID {
            let own = stationRoomIDs.indices.filter { stationRoomIDs[$0] == roomID }
            if !own.isEmpty { return own }
        }
        if agent.room.isOptionalModule {
            // Agente antigo, sem roomID: sala do mesmo modelo.
            if let room = layout.rooms.first(where: { $0.kind == agent.room }) {
                return stationRoomIDs.indices.filter { stationRoomIDs[$0] == room.id }
            }
            return stationKinds.indices.filter { stationKinds[$0] == .principal }
        }
        return stationKinds.indices.filter { stationKinds[$0] == agent.room }
    }

    /// Salas mudaram (adicionar/remover/renomear): remonta mesas e
    /// caminhos e manda cada agente para a mesa da sala dele.
    func updateRooms(_ rooms: [CompanyRoom]) {
        let occ = occupancy(of: simulation.map(\.agent))
        // occupancy usa layout.rooms antigo; recalcula com as novas.
        layout = OfficeLayout(rooms: rooms, occupancy: occ.rooms,
                              principalCount: occ.principal)
        rebuildStations()
        blocked = Self.makeBlocked(layout: layout)
        var used: Set<Int> = []
        for i in simulation.indices {
            guard simulation[i].agent.isConfigured else { continue }
            let station = stationIndices(for: simulation[i].agent)
                .first { !used.contains($0) } ?? -1
            simulation[i].station = station
            if station >= 0 { used.insert(station) }
            if simulation[i].activity != .infirmary,
               simulation[i].destination != .meeting {
                if station >= 0 {
                    travel(i, to: desks[station], destination: .desk)
                } else {
                    travel(i, to: lounge[i % lounge.count], destination: .lounge)
                }
            }
        }
    }

    private let coffee = GridPoint(9.5,9.8)
    /// Macas da Enfermaria: anexo FORA do retângulo principal (17x12),
    /// colado ao LADO ESQUERDO da área de descanso
    /// (x -3.9–0, y 8.6–12; porta em x=0, y 9.8–10.7).
    private let infirmarySpots = [GridPoint(-2.95,9.65), GridPoint(-1.35,9.65),
                                  GridPoint(-2.95,11.05), GridPoint(-1.35,11.05),
                                  GridPoint(-2.15,10.35), GridPoint(-3.25,10.35)]
    /// Lugares no sofá da área de descanso.
    private let restSpots = [GridPoint(1.95,10.0), GridPoint(2.85,10.0), GridPoint(4.95,10.0), GridPoint(5.85,10.0),
                             GridPoint(1.95,10.18), GridPoint(4.95,10.18), GridPoint(2.85,10.18), GridPoint(5.85,10.18)]
    private let lounge = [GridPoint(6.9,7.4), GridPoint(8.2,8.0), GridPoint(10.6,6.8),
                          GridPoint(7.0,8.2), GridPoint(9.8,7.8), GridPoint(6.4,6.9),
                          GridPoint(10.8,5.2), GridPoint(8.8,7.6)]
    /// Plantas para regar e janelas para olhar no tempo livre.
    private let plantSpots = [GridPoint(1.4,9.0), GridPoint(6.6,9.0), GridPoint(1.35,0.9), GridPoint(9.0,1.35)]
    private let windowSpots = [GridPoint(3,1.0), GridPoint(7,1.0), GridPoint(10.85,1.0)]
    /// Ao redor da mesa de reuniões.
    private let meetingSpots = [(GridPoint(13.2,5.5), GridPoint(15.3,5.5)),
                                (GridPoint(13.2,2.4), GridPoint(15.3,2.4))]
    /// Células bloqueadas do núcleo obrigatório + módulos
    /// presentes. Sala opcional ausente não bloqueia nada: o
    /// encaixe fica vazio, sem parede nem mesa fantasma.
    private var blocked: Set<GridPoint> = []
    private static func makeBlocked(layout: OfficeLayout) -> Set<GridPoint> {
        var blocked: Set<GridPoint> = [
            GridPoint(2,2), GridPoint(3,2), GridPoint(5,2), GridPoint(6,2), GridPoint(8,2), GridPoint(9,2),
            GridPoint(2,5), GridPoint(3,5), GridPoint(5,5), GridPoint(6,5), GridPoint(8,5), GridPoint(9,5),
            GridPoint(13,3), GridPoint(14,3), GridPoint(15,3),
            GridPoint(13,4), GridPoint(14,4), GridPoint(15,4),
            GridPoint(11,1), GridPoint(11,2), GridPoint(11,3),
            GridPoint(11,5), GridPoint(11,6), GridPoint(11,7),
            GridPoint(10,9), GridPoint(11,9), GridPoint(1,9), GridPoint(7,9),
            GridPoint(11,10), GridPoint(11,11),
            GridPoint(14,9), GridPoint(15,9),
            GridPoint(8,9), GridPoint(9,9),
            GridPoint(0,9), GridPoint(0,11), GridPoint(0,12),
            GridPoint(-3,9), GridPoint(-2,9), GridPoint(-1,9),
            // TI obrigatória: divisória leste x=0 com porta em y=5,
            // norte em y=2, sul em y=7, servidores e mesa.
            GridPoint(0,2), GridPoint(0,3), GridPoint(0,4),
            GridPoint(0,6), GridPoint(0,7), GridPoint(0,8),
            GridPoint(-6,2), GridPoint(-5,2), GridPoint(-4,2),
            GridPoint(-3,2), GridPoint(-2,2), GridPoint(-1,2),
            GridPoint(-6,7), GridPoint(-5,7), GridPoint(-4,7),
            GridPoint(-3,7), GridPoint(-2,7), GridPoint(-1,7),
            GridPoint(-6,3), GridPoint(-6,5), GridPoint(-3,4),
            // CEO obrigatório: divisória oeste x=17 com porta em
            // y=10, norte y=8 e mesa bloqueados.
            GridPoint(17,8), GridPoint(17,9), GridPoint(17,11),
            GridPoint(18,8), GridPoint(19,8), GridPoint(20,8), GridPoint(21,8),
            GridPoint(19,9), GridPoint(20,9)
        ]
        func block(_ x: Double, _ y: Double) {
            blocked.insert(GridPoint(x.rounded(), y.rounded()))
        }
        // Encaixe oeste-norte (Design e afins): divisória leste
        // x=0 com porta em y=1 e mesas bloqueadas.
        if layout.room(atSlot: 0) != nil {
            for y in [-4.0, -3, -2, -1, 0] { block(0, y) }
            if let slot = layout.room(atSlot: 0).flatMap({ layout.slot(for: $0) }) {
                for desk in slot.deskFurniture { block(desk.x, desk.y) }
            }
        }
        // Encaixes norte: divisória de vidro sul y=0 com portas em
        // x=5 (esquerda) e x=10 (direita, para o principal),
        // divisória entre salas em x=8.5 e mesas em y≈-3.
        let northLeft = layout.room(atSlot: 1) != nil
        let northRight = layout.room(atSlot: 2) != nil
        if northLeft {
            for x in [0.0,1,2,3,4,6,7,8] { block(x, 0) }
        }
        if northRight {
            for x in [9.0,11,12,13,14,15,16,17] { block(x, 0) }
        }
        if northLeft || northRight {
            for y in [-1.0,-2,-3,-4] { block(8, y) }
            for index in [1, 2] {
                guard let room = layout.room(atSlot: index),
                      let slot = layout.slot(for: room) else { continue }
                for desk in slot.deskFurniture { block(desk.x, desk.y) }
            }
        }
        // Ala sul: parede norte de cada sala com porta no centro,
        // divisórias laterais e mesas. Corredores livres, com o
        // vertical a leste (x≈21) ligando as duas fileiras.
        for index in OfficeLayout.slots.indices where index >= 3 {
            guard let room = layout.room(atSlot: index),
                  let slot = layout.slot(for: room) else { continue }
            let wallY = (slot.y0 - 0.2).rounded()
            var x = slot.x0.rounded()
            while x < slot.x1 {
                if abs(x - slot.centerX.rounded()) > 0.5 { block(x, wallY) }
                x += 1
            }
            var y = slot.y0.rounded()
            while y < slot.y1 {
                block(slot.x0, y)
                if slot.x1 <= 20 { block(slot.x1, y) }
                y += 1
            }
            // Parede sul da sala: ninguém sai por trás para o
            // corredor da fileira de baixo.
            var southX = slot.x0.rounded()
            while southX < slot.x1 {
                block(southX, (slot.y1 - 0.8).rounded())
                southX += 1
            }
            for desk in slot.deskFurniture { block(desk.x, desk.y) }
        }
        return blocked
    }

    init(roster: [Agent], rooms: [CompanyRoom] = CompanyRoom.legacyDefault,
         brain: any AgentBrain = SimulatedAgentBrain()) {
        self.brain = brain
        var occRooms: [UUID: Int] = [:]
        var occPrincipal = 0
        for agent in roster where !agent.isCEO && agent.room != .ceo && agent.room != .ti {
            if let roomID = agent.roomID, rooms.contains(where: { $0.id == roomID }) {
                occRooms[roomID, default: 0] += 1
            } else if agent.room.isOptionalModule,
                      let room = rooms.first(where: { $0.kind == agent.room }) {
                occRooms[room.id, default: 0] += 1
            } else { occPrincipal += 1 }
        }
        self.layout = OfficeLayout(rooms: rooms, occupancy: occRooms,
                                   principalCount: occPrincipal)
        rebuildStations()
        blocked = Self.makeBlocked(layout: layout)
        var usedStations: Set<Int> = []
        simulation = roster.enumerated().map { index, agent in
            // Agente sem modelo ativo nasce vazio: só o bonequinho, ocioso.
            guard agent.isConfigured else {
                return ActorState(agent: agent, position: restSpots[index % restSpots.count],
                                  activity: .resting, remaining: 0, station: -1)
            }
            let station = stationIndices(for: agent).first { !usedStations.contains($0) } ?? -1
            if station >= 0 { usedStations.insert(station) }
            var actor = ActorState(agent: agent, position: station >= 0 ? desks[station] : lounge[index % lounge.count],
                                   remaining: Double(12 + index * 6), station: station)
            actor.activity = station >= 0 ? .working : .available
            return actor
        }
        let configured = roster.filter(\.isConfigured).count
        events = [ActivityEvent(agentName: "Orquestrador", role: .manager,
                                message: "Sessão iniciada com \(roster.count) agentes (\(configured) com modelo ativo).",
                                isConversation: false)]
    }

    func add(_ agent: Agent) {
        guard agent.isConfigured else {
            simulation.append(ActorState(agent: agent,
                                         position: restSpots[simulation.count % restSpots.count],
                                         activity: .resting, remaining: 0, station: -1))
            refreshLayout()
            log(agent, "Chegou ao escritório, vazio e descansando. Configure um modelo para ativar.")
            return
        }
        let used = Set(simulation.map(\.station))
        let station = stationIndices(for: agent).first { !used.contains($0) } ?? -1
        var actor = ActorState(agent: agent, position: station >= 0 ? desks[station] : lounge[simulation.count % lounge.count],
                               remaining: 15, station: station)
        actor.activity = station >= 0 ? .working : .available
        simulation.append(actor)
        refreshLayout()
        log(agent, "Chegou ao escritório.")
    }

    func edit(_ agent: Agent) {
        guard let i = simulation.firstIndex(where: { $0.id == agent.id }) else { return }
        let wasConfigured = simulation[i].agent.isConfigured
        let roomChanged = simulation[i].agent.room != agent.room || simulation[i].agent.roomID != agent.roomID
        simulation[i].agent = agent
        refreshLayout()
        if roomChanged && agent.isConfigured {
            simulation[i].station = -1
            log(agent, "Mudou de sala: agora é lotado em \(roomName(for: agent)).")
            returnToWork(i)
            return
        }
        if agent.isConfigured && !wasConfigured {
            log(agent, "Modelo ativo: \(agent.modelLabel).")
            returnToWork(i)
        } else if !agent.isConfigured && wasConfigured {
            simulation[i].station = -1
            simulation[i].partner = nil
            simulation[i].speaking = false
            simulation[i].line = ""
            log(agent, "Sem modelo ativo: foi descansar na área de descanso.")
            goRest(i)
        }
    }

    /// Reordena a lista de agentes (arrastar na barra lateral).
    /// Só a ordem muda: mesa, posição e atividade de cada um ficam.
    /// A ordem vale onde ela importa: pauta, Fiscal, CEO, testes.
    func moveActor(_ id: UUID, toIndex destination: Int) {
        guard let from = simulation.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(destination, 0), simulation.count - 1)
        guard from != target else { return }
        let actor = simulation.remove(at: from)
        simulation.insert(actor, at: target)
    }

    func agent(_ id: UUID) -> Agent? {
        simulation.first { $0.id == id }?.agent
    }

    /// Registro público para o orquestrador de rotinas (OfficeStore) anotar resultados.
    func logEvent(_ agent: Agent, _ message: String, conversation: Bool = false) {
        log(agent, message, conversation: conversation)
    }

    func setActivity(_ id: UUID, _ activity: Activity, line: String = "", speaking: Bool = false) {
        guard let i = simulation.firstIndex(where: { $0.id == id }) else { return }
        // Executando e ainda andando para a mesa dele: não congela
        // no meio da sala; chega, senta e só então trabalha.
        if !(simulation[i].executingTask && simulation[i].activity == .walking
             && simulation[i].destination == .desk) {
            simulation[i].activity = activity
        }
        simulation[i].line = line
        simulation[i].speaking = speaking
        if activity == .working {
            simulation[i].remaining = simulation[i].executingTask
                ? .infinity : max(simulation[i].remaining, 20)
        }
    }

    /// Começou a executar: senta em frente ao computador da sala
    /// dele e só sai quando finalizar. Cancela passeio/standby em
    /// curso e vai direto para a mesa dele.
    func beginExecuting(_ id: UUID) {
        guard let i = simulation.firstIndex(where: { $0.id == id }) else { return }
        simulation[i].executingTask = true
        simulation[i].partner = nil
        simulation[i].speaking = false
        if simulation[i].activity == .walking && simulation[i].destination == .desk {
            return
        }
        let current = simulation[i].station
        if stationIndices(for: simulation[i].agent).contains(current), current >= 0, current < desks.count,
           simulation[i].position == desks[current] {
            simulation[i].activity = .working
            simulation[i].remaining = .infinity
            return
        }
        returnToWork(i)
    }

    /// Finalizou: libera o standby normal a partir da mesa dele.
    func endExecuting(_ id: UUID) {
        guard let i = simulation.firstIndex(where: { $0.id == id }) else { return }
        simulation[i].executingTask = false
        if simulation[i].activity == .working || simulation[i].activity == .waitingPermission {
            simulation[i].activity = .working
            simulation[i].remaining = Double.random(in: 16...30)
        }
    }

    func markRoutineRun(agentID: UUID, routineID: UUID, at date: Date = Date()) {
        guard let i = simulation.firstIndex(where: { $0.id == agentID }),
              let r = simulation[i].agent.routines.firstIndex(where: { $0.id == routineID }) else { return }
        simulation[i].agent.routines[r].lastRun = date
    }

    func remove(_ id: UUID) {
        guard let i = simulation.firstIndex(where: { $0.id == id }) else { return }
        let agent = simulation[i].agent
        simulation.remove(at: i)
        refreshLayout()
        for j in simulation.indices where simulation[j].partner == id {
            simulation[j].partner = nil
            simulation[j].speaking = false
            returnToWork(j)
        }
        log(agent, "Saiu do escritório.")
    }

    private func log(_ agent: Agent, _ message: String, conversation: Bool = false) {
        // Atuação de NPC é só visual: nunca vira evento/atividade.
        let npcPhrases = ["regar as plantas", "olhar a janela",
                          "pausa na área de café", "Retomou o trabalho"]
        if npcPhrases.contains(where: { message.contains($0) }) { return }
        events.insert(ActivityEvent(agentName: agent.name, role: agent.role, message: message, isConversation: conversation), at: 0)
        if events.count > 60 { events.removeLast(events.count - 60) }
    }

    private func path(from start: GridPoint, to end: GridPoint) -> [GridPoint] {
        let a = GridPoint(start.x.rounded(), start.y.rounded())
        let b = GridPoint(end.x.rounded(), end.y.rounded())
        var queue = [a]
        var previous: [GridPoint: GridPoint] = [:]
        var seen: Set<GridPoint> = [a]
        var cursor = 0
        while cursor < queue.count {
            let p = queue[cursor]; cursor += 1
            if p == b { break }
            for n in [GridPoint(p.x+1,p.y), GridPoint(p.x-1,p.y), GridPoint(p.x,p.y+1), GridPoint(p.x,p.y-1)] {
                let bounds = layout.bounds
                guard n.x >= bounds.minX.rounded(), n.x <= bounds.maxX.rounded(),
                      n.y >= bounds.minY.rounded(), n.y <= bounds.maxY.rounded(),
                      !blocked.contains(n), !seen.contains(n) else { continue }
                seen.insert(n); previous[n] = p; queue.append(n)
            }
        }
        guard seen.contains(b) else { return [end] }
        var route: [GridPoint] = []
        var p = b
        while p != a, let prev = previous[p] { route.insert(p, at: 0); p = prev }
        if route.last != end { route.append(end) }
        return route
    }

    private func freeStation(for agent: Agent) -> Int? {
        let used = Set(simulation.map(\.station))
        return stationIndices(for: agent).first { !used.contains($0) }
    }

    private func returnToWork(_ i: Int) {
        // Se já tem mesa na sala dele, volta para ela.
        let current = simulation[i].station
        if stationIndices(for: simulation[i].agent).contains(current), current >= 0, current < desks.count {
            travel(i, to: desks[current], destination: .desk)
            return
        }
        if let station = freeStation(for: simulation[i].agent) {
            simulation[i].station = station
            travel(i, to: desks[station], destination: .desk)
        } else if simulation[i].executingTask,
                  let station = stationIndices(for: simulation[i].agent).first {
            // Sala cheia: executando, senta num computador da sala
            // dele mesmo assim — nunca lounge/café no meio da tarefa.
            simulation[i].station = station
            travel(i, to: desks[station], destination: .desk)
        } else {
            simulation[i].station = -1
            travel(i, to: lounge[i % lounge.count], destination: .lounge)
        }
    }

    /// Sem modelo ativo: vai para a área de descanso.
    /// (Modelo fora do ar vai para a Enfermaria, não para o descanso.)
    func rest(_ id: UUID) {
        guard let i = simulation.firstIndex(where: { $0.id == id }) else { return }
        // Agente simulado não vai para a área de descanso.
        if simulation[i].agent.activeModel?.provider == .simulated { return }
        simulation[i].station = -1
        simulation[i].partner = nil
        goRest(i)
    }

    /// Modelo fora do ar: interna na Enfermaria (não no descanso).
    /// Simulado nunca vai nem para o descanso nem para a Enfermaria.
    func sendToInfirmary(_ id: UUID) {
        guard let i = simulation.firstIndex(where: { $0.id == id }) else { return }
        if simulation[i].agent.activeModel?.provider == .simulated { return }
        if simulation[i].destination == .infirmary
            && (simulation[i].activity == .infirmary || simulation[i].activity == .walking) { return }
        simulation[i].station = -1
        simulation[i].partner = nil
        let used = Set(simulation.enumerated().filter { $0.offset != i && $0.element.activity == .infirmary }
            .map { "\(Int($0.element.position.x * 10)),\(Int($0.element.position.y * 10))" })
        let spot = infirmarySpots.first {
            !used.contains("\(Int($0.x * 10)),\(Int($0.y * 10))")
        } ?? infirmarySpots[i % infirmarySpots.count]
        travel(i, to: spot, destination: .infirmary)
    }

    private func goRest(_ i: Int) {
        let used = Set(simulation.enumerated().filter { $0.offset != i && $0.element.activity == .resting }
            .map { "\(Int($0.element.position.x * 10)),\(Int($0.element.position.y * 10))" })
        let spot = restSpots.first {
            !used.contains("\(Int($0.x * 10)),\(Int($0.y * 10))")
        } ?? restSpots[i % restSpots.count]
        travel(i, to: spot, destination: .rest)
    }

    /// Acorda o agente do descanso e manda de volta a uma mesa.
    /// Lugares ao redor da mesa da sala de reuniões.
    private let meetingSeats = [GridPoint(13.2,2.4), GridPoint(15.3,2.4), GridPoint(11.95,3.9),
                                GridPoint(16.55,3.9), GridPoint(13.2,5.5), GridPoint(15.3,5.5)]

    /// Manda os participantes para a sala de reuniões e senta cada um num lugar.
    func sendToMeeting(_ ids: [UUID]) {
        for (seat, id) in ids.enumerated() {
            guard let i = simulation.firstIndex(where: { $0.id == id }) else { continue }
            simulation[i].station = -1
            simulation[i].partner = nil
            travel(i, to: meetingSeats[seat % meetingSeats.count], destination: .meeting)
        }
    }

    /// Um agente volta para a sala de reuniões no assento dele
    /// (ex.: teve alta da Enfermaria no meio da pauta).
    func sendToMeetingSeat(_ id: UUID, seat: Int) {
        guard let i = simulation.firstIndex(where: { $0.id == id }) else { return }
        simulation[i].station = -1
        simulation[i].partner = nil
        travel(i, to: meetingSeats[seat % meetingSeats.count], destination: .meeting)
    }

    /// Fim da reunião: quem tem modelo volta ao trabalho; sem modelo, descansa.
    func endMeeting(_ ids: [UUID]) {
        for id in ids {
            guard let i = simulation.firstIndex(where: { $0.id == id }) else { continue }
            simulation[i].partner = nil
            if simulation[i].agent.isConfigured {
                returnToWork(i)
            } else {
                goRest(i)
            }
        }
    }

    func wake(_ id: UUID) {
        guard let i = simulation.firstIndex(where: { $0.id == id }),
              simulation[i].activity == .resting || simulation[i].activity == .available
                || simulation[i].activity == .infirmary
                || simulation[i].destination == .infirmary
                || simulation[i].destination == .rest
        else { return }
        returnToWork(i)
    }

    /// Alta da Enfermaria: sai fisicamente de lá na hora, andando pela
    /// porta de volta a uma mesa — mesmo se ainda estava a caminho da
    /// maca quando a alta saiu (antes só mudava o status e ele ficava).
    func leaveInfirmary(_ id: UUID) {
        guard let i = simulation.firstIndex(where: { $0.id == id }) else { return }
        simulation[i].partner = nil
        simulation[i].bubbleText = ""
        simulation[i].bubbleRemaining = 0
        returnToWork(i)
    }

    /// Balão sobre o agente (tarefa fazendo / conseguiu / erro).
    func setBubble(_ id: UUID, _ text: String, style: BubbleStyle = .normal, seconds: Double = 12) {
        guard let i = simulation.firstIndex(where: { $0.id == id }) else { return }
        simulation[i].bubbleText = text
        simulation[i].bubbleStyle = style
        simulation[i].bubbleRemaining = seconds
    }

    private func travel(_ i: Int, to point: GridPoint, destination: Destination) {
        simulation[i].route = path(from: simulation[i].position, to: point)
        simulation[i].destination = destination
        simulation[i].activity = .walking
        simulation[i].line = ""
        simulation[i].speaking = false
    }

    // MARK: - Fiscal

    func setFiscalBubble(_ text: String, style: BubbleStyle = .normal, seconds: Double = 12) {
        fiscal.bubbleText = text
        fiscal.bubbleStyle = style
        fiscal.bubbleRemaining = seconds
    }

    /// Manda o Fiscal andar até perto do agente (onde ele estiver:
    /// mesa, descanso, café ou reunião), sem interromper o agente.
    func fiscalVisit(agentID: UUID) {
        guard let actor = simulation.first(where: { $0.id == agentID }) else { return }
        fiscal.inspectingName = actor.agent.name
        let bounds = layout.bounds
        var spot = GridPoint(min(bounds.maxX - 0.8, actor.position.x + 1.0),
                             min(bounds.maxY - 0.6, max(bounds.minY + 0.6, actor.position.y + 0.4)))
        if blocked.contains(GridPoint(spot.x.rounded(), spot.y.rounded())) {
            spot = GridPoint(max(bounds.minX + 0.6, actor.position.x - 1.0),
                             min(bounds.maxY - 0.6, max(bounds.minY + 0.6, actor.position.y + 0.4)))
        }
        fiscal.route = path(from: fiscal.position, to: spot)
        fiscal.destination = .fiscalVisit
        fiscal.seated = false
        fiscal.npcBusy = false
        fiscalNPC.pending = nil
        fiscalNPC.stayRemaining = 0
        setFiscalBubble("Fiscalizando \(actor.agent.name)…", style: .working, seconds: 3600)
    }

    /// Fim da ronda: o Fiscal volta para a sala dele.
    func fiscalReturnHome() {
        fiscal.inspectingName = nil
        fiscal.route = path(from: fiscal.position, to: Self.fiscalHome)
        fiscal.destination = .fiscalRoom
    }

    // MARK: - CEO

    var ceoActor: ActorState? { simulation.first { $0.agent.isCEO } }

    /// CEO levanta e vai pessoalmente ao setor com problema (perto
    /// do agente daquele setor). Setor funcionando ele não visita:
    /// vê tudo do notebook dele, na Sala do CEO.
    func ceoVisitSector(agentID: UUID) {
        guard let ceo = simulation.firstIndex(where: { $0.agent.isCEO }),
              let actor = simulation.first(where: { $0.id == agentID }) else { return }
        let bounds = layout.bounds
        var spot = GridPoint(min(bounds.maxX - 0.8, actor.position.x + 1.0),
                             min(bounds.maxY - 0.6, max(bounds.minY + 0.6, actor.position.y + 0.4)))
        if blocked.contains(GridPoint(spot.x.rounded(), spot.y.rounded())) {
            spot = GridPoint(max(bounds.minX + 0.6, actor.position.x - 1.0),
                             min(bounds.maxY - 0.6, max(bounds.minY + 0.6, actor.position.y + 0.4)))
        }
        simulation[ceo].partner = nil
        travel(ceo, to: spot, destination: .ceoVisit)
        setBubble(simulation[ceo].id,
                  "Indo ao setor \(roomName(for: actor.agent))…",
                  style: .working, seconds: 3600)
        log(simulation[ceo].agent,
            "Levantou e foi pessoalmente ao setor \(roomName(for: actor.agent)) identificar o problema.")
    }

    /// Fim da verificação: CEO volta para a mesa dele.
    func ceoReturnHome() {
        guard let ceo = simulation.firstIndex(where: { $0.agent.isCEO }) else { return }
        let station = stationIndices(for: simulation[ceo].agent).first ?? -1
        simulation[ceo].station = station
        if station >= 0 { travel(ceo, to: desks[station], destination: .desk) }
    }

    func logFiscal(_ message: String) {
        events.insert(ActivityEvent(agentName: "Fiscal", role: .manager,
                                    message: message, isConversation: false), at: 0)
        if events.count > 60 { events.removeLast(events.count - 60) }
    }

    /// Anda um passo da rota; devolve true quando chegou ao fim.
    private func advance(position: inout GridPoint, route: inout [GridPoint],
                         facingLeft: inout Bool, movingTime: inout Double,
                         dt: Double) -> Bool {
        guard let next = route.first else { return true }
        movingTime += dt
        let dx = next.x - position.x
        let dy = next.y - position.y
        let distance = hypot(dx, dy)
        let step = 1.9 * dt
        if distance <= step {
            position = next
            route.removeFirst()
        } else {
            position.x += dx / distance * step
            position.y += dy / distance * step
        }
        if abs(dx - dy) > 0.01 { facingLeft = dx - dy < 0 }
        return route.isEmpty
    }

    /// Escolhe o próximo ponto da rotina e manda andar até ele.
    /// Metade das vezes volta para a mesa (computador).
    private func npcDepart(_ routine: inout NPCRoutine, spots: [NPCSpot],
                           from position: GridPoint) -> [GridPoint] {
        let spot: NPCSpot
        if !routine.atDesk, Bool.random() {
            spot = spots[0]
        } else {
            spot = spots.dropFirst().randomElement() ?? spots[0]
        }
        routine.pending = spot
        routine.atDesk = spot.seated
        return path(from: position, to: spot.point)
    }

    private func tickFiscal(_ dt: Double) {
        if fiscal.bubbleRemaining > 0 {
            fiscal.bubbleRemaining -= dt
            if fiscal.bubbleRemaining <= 0, fiscal.bubbleText == fiscalNPC.bubble {
                fiscal.bubbleText = ""
            }
        }
        // Cópias locais: passar vários campos do mesmo struct como
        // inout é acesso simultâneo e derruba o app (exclusividade).
        var fiscalPosition = fiscal.position
        var fiscalRoute = fiscal.route
        var fiscalFacingLeft = fiscal.facingLeft
        var fiscalMovingTime = fiscal.movingTime
        let arrived = advance(position: &fiscalPosition, route: &fiscalRoute,
                              facingLeft: &fiscalFacingLeft,
                              movingTime: &fiscalMovingTime, dt: dt)
        fiscal.position = fiscalPosition
        fiscal.route = fiscalRoute
        fiscal.facingLeft = fiscalFacingLeft
        fiscal.movingTime = fiscalMovingTime
        // Trabalho de verdade (ronda) ou sem modelo: NPC pausado.
        // Sem modelo ele fica estático na mesa; em ronda quem manda
        // é a fiscalização, sem a rotina mexer na rota.
        guard fiscalHasModel, !fiscalWorking,
              fiscal.destination == .fiscalRoom, fiscal.inspectingName == nil else {
            fiscal.npcBusy = false
            fiscalNPC.pending = nil
            fiscalNPC.stayRemaining = 0
            if !fiscalHasModel, fiscal.destination == .fiscalRoom,
               fiscal.route.isEmpty, fiscal.position != Self.fiscalHome {
                fiscal.route = path(from: fiscal.position, to: Self.fiscalHome)
                fiscal.seated = true
                fiscalNPC.atDesk = true
            }
            if fiscal.route.isEmpty, fiscal.position == Self.fiscalHome {
                fiscal.seated = true
            }
            return
        }
        if let pending = fiscalNPC.pending {
            fiscal.npcBusy = true
            fiscal.seated = false
            if arrived {
                fiscal.seated = pending.seated
                fiscalNPC.stayRemaining = Double.random(in: pending.stay)
                fiscalNPC.bubble = pending.bubble
                fiscalNPC.pending = nil
                if fiscal.bubbleText.isEmpty || fiscal.bubbleRemaining <= 0 {
                    setFiscalBubble(pending.bubble, style: .normal,
                                    seconds: fiscalNPC.stayRemaining)
                }
            }
            return
        }
        if fiscalNPC.stayRemaining > 0 {
            fiscal.npcBusy = true
            fiscal.movingTime += dt
            fiscalNPC.stayRemaining -= dt
            if fiscalNPC.stayRemaining <= 0 {
                fiscal.npcBusy = false
                fiscalNPC.wait = Double.random(in: 14...34)
                if fiscal.bubbleText == fiscalNPC.bubble { fiscal.bubbleText = "" }
            }
            return
        }
        fiscal.npcBusy = false
        fiscalNPC.wait -= dt
        if fiscalNPC.wait <= 0, fiscal.route.isEmpty {
            fiscal.route = npcDepart(&fiscalNPC, spots: Self.fiscalSpots,
                                     from: fiscal.position)
        }
    }

    private func tickTI(_ dt: Double) {
        if ti.bubbleRemaining > 0 {
            ti.bubbleRemaining -= dt
            if ti.bubbleRemaining <= 0, ti.bubbleText == tiNPC.bubble {
                ti.bubbleText = ""
            }
        }
        // Cópias locais, como no Fiscal: inout simultâneo no mesmo
        // struct viola exclusividade e derruba o app.
        var tiPosition = ti.position
        var tiRoute = ti.route
        var tiFacingLeft = ti.facingLeft
        var tiMovingTime = ti.movingTime
        let arrived = advance(position: &tiPosition, route: &tiRoute,
                              facingLeft: &tiFacingLeft,
                              movingTime: &tiMovingTime, dt: dt)
        ti.position = tiPosition
        ti.route = tiRoute
        ti.facingLeft = tiFacingLeft
        ti.movingTime = tiMovingTime
        // Manutenção de verdade: NPC pausado e o TI fica nos
        // servidores, alternando entre os dois enquanto verifica.
        // Sem modelo e sem verificação: estático na mesa.
        guard tiHasModel, !tiWorking else {
            tiNPC.pending = nil
            tiNPC.stayRemaining = 0
            if tiWorking {
                ti.seated = false
                ti.npcBusy = true
                tiNPC.atDesk = false
                if ti.bubbleText.isEmpty {
                    ti.bubbleText = "Verificando APIs e Skills…"
                    ti.bubbleStyle = .working
                    ti.bubbleRemaining = 3600
                    tiNPC.bubble = ti.bubbleText
                }
                let servers = [Self.tiSpots[1].point, Self.tiSpots[2].point]
                if let current = servers.firstIndex(of: ti.position),
                   ti.route.isEmpty {
                    // De frente para o servidor, mexendo nele
                    // (npcBusy anima os braços na cena); depois de
                    // alguns segundos passa para o outro servidor.
                    ti.facingLeft = true
                    ti.movingTime += dt
                    if tiNPC.wait > 10 { tiNPC.wait = 10 }
                    tiNPC.wait -= dt
                    if tiNPC.wait <= 0 {
                        ti.route = path(from: ti.position,
                                        to: servers[1 - current])
                        tiNPC.wait = Double.random(in: 6...10)
                    }
                } else if ti.route.last.map({ !servers.contains($0) }) ?? true {
                    // Ainda não está num servidor (ou vinha de um
                    // ponto de NPC): vai para o servidor mais perto.
                    let target = servers.min {
                        abs($0.x - ti.position.x) + abs($0.y - ti.position.y)
                            < abs($1.x - ti.position.x) + abs($1.y - ti.position.y)
                    } ?? servers[0]
                    ti.route = path(from: ti.position, to: target)
                    tiNPC.wait = Double.random(in: 6...10)
                }
                return
            }
            ti.npcBusy = false
            if ti.route.isEmpty, ti.position != Self.tiHome {
                ti.route = path(from: ti.position, to: Self.tiHome)
                tiNPC.atDesk = true
            }
            if ti.route.isEmpty, ti.position == Self.tiHome {
                ti.seated = true
                if ti.bubbleText == tiNPC.bubble {
                    ti.bubbleText = ""
                }
            } else {
                ti.seated = false
            }
            return
        }
        if ti.bubbleText == "Verificando APIs e Skills…" { ti.bubbleText = "" }
        if let pending = tiNPC.pending {
            ti.npcBusy = true
            ti.seated = false
            if arrived {
                ti.seated = pending.seated
                tiNPC.stayRemaining = Double.random(in: pending.stay)
                tiNPC.bubble = pending.bubble
                tiNPC.pending = nil
                ti.bubbleText = pending.bubble
                ti.bubbleStyle = .normal
                ti.bubbleRemaining = tiNPC.stayRemaining
            }
            return
        }
        if tiNPC.stayRemaining > 0 {
            ti.npcBusy = true
            ti.movingTime += dt
            tiNPC.stayRemaining -= dt
            if tiNPC.stayRemaining <= 0 {
                ti.npcBusy = false
                tiNPC.wait = Double.random(in: 14...34)
                if ti.bubbleText == tiNPC.bubble { ti.bubbleText = "" }
            }
            return
        }
        ti.npcBusy = false
        tiNPC.wait -= dt
        if tiNPC.wait <= 0, ti.route.isEmpty {
            ti.route = npcDepart(&tiNPC, spots: Self.tiSpots, from: ti.position)
        }
    }

    func tick(_ delta: Double) {
        let dt = delta
        tickFiscal(dt)
        tickTI(dt)
        for i in simulation.indices where simulation[i].bubbleRemaining > 0 {
            simulation[i].bubbleRemaining -= dt
            if simulation[i].bubbleRemaining <= 0 { simulation[i].bubbleText = "" }
        }
        for i in simulation.indices {
            if simulation[i].activity == .walking {
                simulation[i].movingTime += dt
                if let next = simulation[i].route.first {
                    let dx = next.x - simulation[i].position.x
                    let dy = next.y - simulation[i].position.y
                    let distance = hypot(dx, dy)
                    let step = 1.7 * dt
                    if distance <= step {
                        simulation[i].position = next
                        simulation[i].route.removeFirst()
                    } else {
                        simulation[i].position.x += dx / distance * step
                        simulation[i].position.y += dy / distance * step
                    }
                    if abs(dx-dy) > 0.01 { simulation[i].facingLeft = dx-dy < 0 }
                }
                if simulation[i].route.isEmpty {
                    switch simulation[i].destination {
                    case .desk:
                        simulation[i].activity = .working
                        simulation[i].remaining = simulation[i].executingTask
                            ? .infinity : Double.random(in: 16...30)
                        // NPC é só visual: sentar sem tarefa real
                        // não vira evento nem atividade.
                        if simulation[i].executingTask {
                            log(simulation[i].agent,
                                "Sentou em frente ao computador para executar a tarefa.")
                        }
                    case .coffee:
                        simulation[i].activity = .coffee
                        simulation[i].remaining = 9
                        setBubble(simulation[i].id, "Cafézinho ☕", seconds: 8)
                    case .plant:
                        simulation[i].activity = .available
                        simulation[i].remaining = Double.random(in: 8...13)
                        setBubble(simulation[i].id, "Regando as plantas 🌿", seconds: 9)
                    case .window:
                        simulation[i].activity = .available
                        simulation[i].remaining = Double.random(in: 7...11)
                        setBubble(simulation[i].id, "Olhando a janela…", seconds: 8)
                    case .meeting:
                        simulation[i].activity = .waiting
                    case .lounge:
                        simulation[i].activity = .available
                        simulation[i].remaining = Double.random(in: 8...13)
                        setBubble(simulation[i].id, ["Alongando um pouco", "Organizando ideias", "Respirando…"].randomElement()!, seconds: 8)
                    case .rest:
                        simulation[i].activity = .resting
                        simulation[i].facingLeft = false
                    case .infirmary:
                        simulation[i].activity = .infirmary
                        simulation[i].facingLeft = false
                        setBubble(simulation[i].id, "Na enfermaria — modelo fora do ar",
                                  style: .failure, seconds: 3600)
                    case .fiscalRoom, .fiscalVisit:
                        simulation[i].activity = .available
                        simulation[i].remaining = 8
                    case .ceoVisit:
                        // Chegou ao setor com problema: fica ali
                        // identificando, sem standby arrastar de volta.
                        simulation[i].activity = .available
                        simulation[i].remaining = 3600
                    }
                }
            } else if simulation[i].executingTask {
                // Executando: sentado no computador da sala dele até
                // finalizar. Nada de standby, café ou passeio.
                if simulation[i].activity != .working
                    && simulation[i].activity != .waitingPermission {
                    returnToWork(i)
                }
            } else if simulation[i].activity == .working || simulation[i].activity == .coffee {
                simulation[i].remaining -= dt
                if simulation[i].remaining <= 0 {
                    if simulation[i].activity == .coffee {
                        returnToWork(i)
                    } else if simulation[i].agent.isCEO {
                        // CEO fica na sala dele, de olho no quadro da
                        // empresa; só levanta para setor com problema
                        // ou para pauta/tarefa.
                        simulation[i].remaining = 30
                    } else {
                        // Standby: sem tarefa, faz algo aleatório pelo escritório.
                        simulation[i].station = -1
                        let partner = simulation.indices.first {
                            $0 != i && simulation[$0].activity == .working
                                && simulation[$0].partner == nil
                                && !simulation[$0].executingTask
                                && !simulation[$0].agent.isCEO
                        }
                        switch Int.random(in: 0..<5) {
                        case 0 where partner != nil:
                            let partner = partner!
                            simulation[partner].station = -1
                            simulation[i].partner = simulation[partner].id
                            simulation[partner].partner = simulation[i].id
                            let spots = meetingSpots[(i + partner) % meetingSpots.count]
                            travel(i, to: spots.0, destination: .meeting)
                            travel(partner, to: spots.1, destination: .meeting)
                        case 1:
                            travel(i, to: plantSpots.randomElement()!, destination: .plant)
                        case 2:
                            travel(i, to: windowSpots.randomElement()!, destination: .window)
                        case 3:
                            travel(i, to: lounge.randomElement()!, destination: .lounge)
                        default:
                            travel(i, to: coffee, destination: .coffee)
                        }
                    }
                }
            }
        }
        for i in simulation.indices where simulation[i].activity == .waiting {
            guard let partnerID = simulation[i].partner,
                  let j = simulation.firstIndex(where: { $0.id == partnerID }),
                  simulation[j].activity == .waiting else { continue }
            simulation[i].activity = .talking
            simulation[j].activity = .talking
            simulation[i].remaining = 8
            simulation[j].remaining = 8
            simulation[i].line = brain.line(for: simulation[i].agent)
            simulation[j].line = brain.line(for: simulation[j].agent)
            simulation[i].speaking = true
            simulation[j].speaking = false
            log(simulation[i].agent, "para \(simulation[j].agent.name): \(simulation[i].line)", conversation: true)
            log(simulation[j].agent, "para \(simulation[i].agent.name): \(simulation[j].line)", conversation: true)
        }
        var completed: [Int] = []
        for i in simulation.indices where simulation[i].activity == .talking {
            simulation[i].remaining -= dt
            if let j = simulation.firstIndex(where: { $0.id == simulation[i].partner }) {
                simulation[i].speaking = simulation[i].remaining > 4 ? i < j : i > j
            }
            if simulation[i].remaining <= 0 { completed.append(i) }
        }
        for i in completed {
            simulation[i].partner = nil
            returnToWork(i)
        }
        for i in simulation.indices where simulation[i].activity == .available
            && simulation[i].agent.isConfigured && !simulation[i].executingTask {
            simulation[i].remaining -= dt
            if simulation[i].remaining <= 0 && freeStation(for: simulation[i].agent) != nil { returnToWork(i) }
        }
    }
}
