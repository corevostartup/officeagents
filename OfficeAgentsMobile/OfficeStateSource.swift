import Foundation
import Combine

/// Fonte do estado do escritório. Hoje: simulada, sem IA e sem rede.
/// Depois: uma implementação remota lê o servidor (API + chave privada/
/// pareamento) onde o Mac publica o estado, e entrega o mesmo
/// OfficeSnapshot — a cena e a tela não mudam.
protocol OfficeStateSource: AnyObject {
    var snapshot: OfficeSnapshot { get }
    var objectWillChange: ObservableObjectPublisher { get }
    func start()
    func stop()
}

/// Simulação local: os mesmos agentes do Mac andando, sentando nas
/// mesas e fazendo atividades de standby. Nenhuma chamada de modelo.
enum SimTaskStatus: String { case pending = "Pendente", running = "Em processo", done = "Concluída" }

struct SimTask: Identifiable {
    var id = UUID()
    var agentID: UUID
    var text: String
    var status: SimTaskStatus = .pending
    var log: [String] = ["Tarefa criada e colocada na fila."]
}

final class SimulatedOfficeSource: ObservableObject, OfficeStateSource {
    @Published private(set) var snapshot: OfficeSnapshot
    @Published private(set) var tasks: [SimTask] = []
    private var busy: [UUID: (taskID: UUID, remaining: Double)] = [:]
    private var success: [UUID: Double] = [:]

    func tasks(for agentID: UUID) -> [SimTask] { tasks.filter { $0.agentID == agentID } }

    func addTask(agentID: UUID, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        tasks.append(SimTask(agentID: agentID, text: trimmed))
    }
    private var timer: Timer?
    private var tick: Double = 0

    private struct Plan {
        var desk: GridPoint
        var phase: Double
    }
    private var plans: [UUID: Plan] = [:]

    init() {
        // Mesmos agentes do app do Mac em 24/12/2026.
        let agents: [(String, AgentRole, Int, String, AgentRoom, GridPoint)] = [
            ("Neo", .developer, 0, "", .principal, GridPoint(2.5, 3.0)),
            ("Marte", .developer, 2, "", .principal, GridPoint(5.5, 3.0)),
            ("Luna", .manager, 6, "CEO", .principal, GridPoint(8.5, 3.0)),
            ("Iris", .analyst, 7, "", .marketing, GridPoint(1.6, -2.2)),
            ("Pegasus", .analyst, 4, "Filosofo", .marketing, GridPoint(3.9, -2.2)),
            ("Cypher", .designer, 5, "Design", .design, GridPoint(-5.0, -2.1)),
            ("Athena", .analyst, 9, "Financeiro", .financeiro, GridPoint(12.3, -2.2)),
            ("Panda", .developer, 3, "", .principal, GridPoint(5.5, 6.0))
        ]
        var actors: [ActorState] = []
        for (index, entry) in agents.enumerated() {
            let agent = Agent(name: entry.0, role: entry.1, appearance: entry.2,
                              declaredFunction: entry.3, room: entry.4)
            actors.append(ActorState(agent: agent, position: entry.5,
                                     activity: .working, station: index))
            plans[agent.id] = Plan(desk: entry.5, phase: Double(index) * 7.3)
        }
        snapshot = OfficeSnapshot(actors: actors, fiscal: FiscalState(),
                                  ti: TIState(), isSimulated: true)
        let seed: [(Int, String, SimTaskStatus)] = [
            (0, "Revisar o relatório da semana", .done),
            (2, "Preparar a pauta da reunião de segunda", .pending),
            (5, "Criar imagem do Projeto Aviões", .done),
            (6, "Conferir as planilhas do mês", .pending),
            (3, "Rascunhar a campanha de janeiro", .done)
        ]
        tasks = seed.map { SimTask(agentID: actors[$0.0].id, text: $0.1, status: $0.2) }
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.advance(0.1)
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // Pontos de standby da salinha (café, plantas, janela, descanso).
    private let standby: [(GridPoint, Activity, String)] = [
        (GridPoint(8.75, 10.7), .coffee, "Cafézinho ☕"),
        (GridPoint(1.35, 1.6), .available, "Regando as plantas"),
        (GridPoint(4.25, -0.9), .available, "Olhando a janela"),
        (GridPoint(2.4, 9.9), .resting, "Zzz"),
        (GridPoint(9.0, 1.6), .available, "Alongando")
    ]

    private func advance(_ dt: Double) {
        tick += dt
        // Fila simulada: tarefa pendente entra em processo, balão
        // "Fazendo: ..." por alguns segundos e conclui.
        for actor in snapshot.actors {
            if var job = busy[actor.id] {
                job.remaining -= dt
                if job.remaining <= 0 {
                    busy[actor.id] = nil
                    if let idx = tasks.firstIndex(where: { $0.id == job.taskID }) {
                        tasks[idx].status = .done
                        tasks[idx].log.append("Conferindo…")
                        tasks[idx].log.append("✓ Concluída (simulado).")
                    }
                    success[actor.id] = 3
                } else {
                    busy[actor.id] = job
                }
            } else if (success[actor.id] ?? 0) > 0 {
                success[actor.id] = (success[actor.id] ?? 0) - dt
            } else if let idx = tasks.firstIndex(where: { $0.agentID == actor.id && $0.status == .pending }) {
                tasks[idx].status = .running
                tasks[idx].log.append("Execução iniciada (simulado).")
                tasks[idx].log.append("Lendo a tarefa…")
                tasks[idx].log.append("Pensando…")
                busy[actor.id] = (tasks[idx].id, 8)
            }
        }
        var next = snapshot
        for i in next.actors.indices {
            guard let plan = plans[next.actors[i].id] else { continue }
            // Ciclo de 40 s por agente, defasado: trabalha na mesa,
            // levanta para um standby, volta.
            let cycle = (tick + plan.phase).truncatingRemainder(dividingBy: 40)
            let spot = standby[i % standby.count]
            let target: GridPoint
            let activity: Activity
            let bubble: String
            switch cycle {
            case ..<22:
                target = plan.desk; activity = .working; bubble = ""
            case ..<27:
                target = spot.0; activity = .walking; bubble = ""
            case ..<35:
                target = spot.0; activity = spot.1; bubble = spot.2
            default:
                target = plan.desk; activity = .walking; bubble = ""
            }
            var actor = next.actors[i]
            let dx = target.x - actor.position.x
            let dy = target.y - actor.position.y
            let distance = hypot(dx, dy)
            if distance > 0.05 {
                let step = min(distance, dt * 1.6)
                actor.position.x += dx / distance * step
                actor.position.y += dy / distance * step
                actor.facingLeft = dx < 0
                actor.movingTime += dt
                actor.activity = .walking
                actor.bubbleText = ""
            } else {
                actor.position = target
                actor.activity = activity
                actor.bubbleText = bubble
                actor.remaining = tick
            }
            if let job = busy[actor.id],
               let task = tasks.first(where: { $0.id == job.taskID }) {
                actor.position = plan.desk
                actor.activity = .working
                let steps = ["Lendo a tarefa…", "Pensando…", "Trabalhando…", "Conferindo…"]
                let elapsed = 8 - job.remaining
                actor.bubbleText = steps[min(steps.count - 1, Int(elapsed / 2))]
                actor.bubbleStyle = .working
            } else if (success[actor.id] ?? 0) > 0 {
                actor.bubbleText = "✓ Consegui"
                actor.bubbleStyle = .success
            }
            next.actors[i] = actor
        }
        // Fiscal sentado na sala dele; TI na mesa da TI.
        next.fiscal.bubbleText = ""
        next.ti.bubbleText = ""
        snapshot = next
    }
}
