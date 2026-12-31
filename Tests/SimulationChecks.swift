import Foundation

@main
struct SimulationChecks {
    static func configured(_ name: String, _ role: AgentRole) -> Agent {
        let model = AgentModelConfig.simulated()
        return Agent(name: name, role: role, models: [model], activeModelID: model.id)
    }

    @MainActor
    static func main() {
        // Agente vazio (sem modelo ativo) fica ocioso: não anda, não conversa.
        let empty = Agent(name: "Vazio", role: .analyst)
        let idleOffice = OfficeOrchestrator(roster: [empty])
        for _ in 0..<600 { idleOffice.tick(0.1) }
        precondition(idleOffice.actors.first?.activity == .idle, "Empty agent should stay idle")
        precondition(!idleOffice.events.contains { $0.isConversation }, "Empty agent should not talk")

        // Ativar um modelo nas configurações individuais acorda o agente.
        var activated = empty
        let webModel = AgentModelConfig(displayName: "GPT", provider: .openAI,
                                        modelID: "gpt-4o-mini", endpoint: ModelProvider.openAI.defaultEndpoint)
        activated.models = [webModel]
        activated.activeModelID = webModel.id
        idleOffice.edit(activated)
        precondition(idleOffice.actors.first?.activity != .idle, "Configured agent should wake up")

        // Migração: cadastro antigo com "model" em texto vira modelo do agente, não ativado.
        let legacyJSON = """[{"name":"Alex","role":"Desenvolvedor","model":"llama3.1"}]"""
        let migrated = try! JSONDecoder().decode([Agent].self, from: Data(legacyJSON.utf8))
        precondition(migrated.first?.models.first?.modelID == "llama3.1")
        precondition(migrated.first?.activeModel == nil)

        // Rotina vencida é detectada pelo orquestrador.
        let due = AgentRoutine(title: "Resumo", instruction: "Resuma o dia", intervalMinutes: 30)
        precondition(due.isDue())
        var notDue = due
        notDue.lastRun = Date()
        precondition(!notDue.isDue())

        let roster = [
            configured("Alex", .developer),
            configured("Luna", .designer),
            configured("Theo", .manager)
        ]
        let engine = OfficeOrchestrator(roster: roster)
        precondition(engine.actors.count == 3)
        for _ in 0..<1200 { engine.tick(0.1) }
        precondition(engine.events.contains { $0.isConversation }, "Expected dialogue")
        precondition(engine.actors.allSatisfy { $0.position.x.isFinite && $0.position.y.isFinite })
        let newAgent = Agent(name: "Rui", role: .analyst)
        engine.add(newAgent)
        precondition(engine.actors.contains { $0.id == newAgent.id })
        precondition(engine.actors.first { $0.id == newAgent.id }?.activity == .idle,
                     "New agent is born empty and idle")
        var edited = newAgent
        edited.name = "Rita"
        engine.edit(edited)
        precondition(engine.actors.first { $0.id == newAgent.id }?.agent.name == "Rita")
        engine.remove(newAgent.id)
        precondition(!engine.actors.contains { $0.id == newAgent.id })
        engine.remove(roster[0].id)
        engine.remove(roster[1].id)
        for _ in 0..<600 { engine.tick(0.1) }
        precondition(engine.events.contains { $0.message.contains("café") }, "Expected coffee break")
        precondition(engine.actors.count == 1)
        let crowded = OfficeOrchestrator(roster: (0..<7).map { configured("Agent \($0)", .analyst) })
        precondition(crowded.actors.filter { $0.activity == .available }.count == 3)
        var visited = Set<UUID>()
        for _ in 0..<4000 {
            crowded.tick(0.1)
            let assigned = crowded.actors.filter { $0.station >= 0 }.map(\.station)
            precondition(Set(assigned).count == assigned.count, "Desk assigned twice")
            for actor in crowded.actors where actor.activity == .working { visited.insert(actor.id) }
        }
        precondition(visited.count == 7, "Every agent should get a turn at a desk")
        print("Simulation checks passed.")
    }
}
