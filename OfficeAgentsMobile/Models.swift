import Foundation

// Modelos enxutos do visualizador, espelhando os tipos do app do Mac
// (AgentRole, AgentRoom, Activity, ActorState, FiscalState, TIState).
// Quando a sincronização entrar, o estado publicado pelo Mac é
// decodificado nestes mesmos tipos.

enum AgentRole: String, CaseIterable, Codable, Identifiable {
    case developer = "Desenvolvedor"
    case designer = "Designer"
    case manager = "Gerente"
    case analyst = "Analista"
    var id: String { rawValue }
    var color: UInt32 {
        switch self {
        case .developer: return 0x57C6B2
        case .designer: return 0xB49AF3
        case .manager: return 0xF2B66B
        case .analyst: return 0x72A9F5
        }
    }
}

struct AgentAppearanceStyle: Equatable {
    let shirt: UInt32
    let hair: UInt32
    let skin: UInt32
    let pants: UInt32
    let female: Bool
    let hairStyle: Int
    let accessory: Int

    static let all: [AgentAppearanceStyle] = [
        .init(shirt: 0x57C6B2, hair: 0x50383A, skin: 0xCF966D, pants: 0x293A50, female: false, hairStyle: 0, accessory: 2),
        .init(shirt: 0xF2B66B, hair: 0x493B37, skin: 0xB97F5E, pants: 0x3A3040, female: false, hairStyle: 0, accessory: 1),
        .init(shirt: 0x72A9F5, hair: 0x333447, skin: 0xDDA97E, pants: 0x24303E, female: false, hairStyle: 1, accessory: 0),
        .init(shirt: 0xE57C7C, hair: 0x1F1F28, skin: 0x8A5A3B, pants: 0x304253, female: false, hairStyle: 4, accessory: 0),
        .init(shirt: 0x9DB8A6, hair: 0x8A8A92, skin: 0xE2AB85, pants: 0x4A3A30, female: false, hairStyle: 0, accessory: 3),
        .init(shirt: 0xB49AF3, hair: 0x683B52, skin: 0xE2AB85, pants: 0x3A2E4A, female: true, hairStyle: 2, accessory: 4),
        .init(shirt: 0xE8C15A, hair: 0x2A2A33, skin: 0xB97F5E, pants: 0x293A50, female: true, hairStyle: 3, accessory: 1),
        .init(shirt: 0x7CD6BD, hair: 0xA85B32, skin: 0xF0C8A0, pants: 0x35445B, female: true, hairStyle: 2, accessory: 0),
        .init(shirt: 0xF29AC0, hair: 0x1F1F28, skin: 0x8A5A3B, pants: 0x24303E, female: true, hairStyle: 4, accessory: 4),
        .init(shirt: 0x5E97A3, hair: 0xD8D9A6, skin: 0xDDA97E, pants: 0x304253, female: true, hairStyle: 3, accessory: 2)
    ]

    static func defaultIndex(for role: AgentRole) -> Int {
        switch role {
        case .developer: return 0
        case .designer: return 5
        case .manager: return 1
        case .analyst: return 2
        }
    }

    static func style(_ index: Int) -> AgentAppearanceStyle {
        all[min(max(index, 0), all.count - 1)]
    }
}

enum AgentRoom: String, CaseIterable, Codable, Identifiable {
    case principal = "Escritório principal"
    case design = "Design"
    case marketing = "Marketing"
    case financeiro = "Financeiro"
    case ti = "TI"
    var id: String { rawValue }
}

struct Agent: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var role: AgentRole
    var appearance: Int = 0
    var declaredFunction: String = ""
    var room: AgentRoom = .principal
    var appearanceStyle: AgentAppearanceStyle { AgentAppearanceStyle.style(appearance) }
    /// Cor bem definida do agente (mesma paleta do Mac), pela posição.
    var colorHex: UInt32 { AgentPalette.hex(for: name) }
    var functionLabel: String { declaredFunction.isEmpty ? role.rawValue : declaredFunction }
}

enum Activity: String {
    case idle = "Ocioso"
    case resting = "Descansando"
    case working = "Trabalhando"
    case walking = "Caminhando"
    case talking = "Conversando"
    case coffee = "No café"
    case waiting = "Aguardando"
    case available = "Atividade livre"
    case waitingPermission = "Aguardando permissão"
    case infirmary = "Na enfermaria"
}

struct GridPoint: Equatable, Hashable {
    var x: Double
    var y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    var sum: Double { x + y }
}

enum BubbleStyle { case normal, working, success, failure }
enum Destination { case desk, coffee, meeting, lounge, rest, plant, window, fiscalRoom, fiscalVisit, infirmary }

struct ActorState: Identifiable {
    var agent: Agent
    var id: UUID { agent.id }
    var position: GridPoint
    var activity: Activity = .idle
    var remaining: Double = 18
    var route: [GridPoint] = []
    var destination: Destination = .desk
    var partner: UUID?
    var line = ""
    var speaking = false
    var facingLeft = false
    var movingTime: Double = 0
    var station: Int
    var bubbleText = ""
    var bubbleStyle: BubbleStyle = .normal
    var bubbleRemaining: Double = 0
}

struct FiscalState {
    var position = GridPoint(14.2, 10.1)
    var route: [GridPoint] = []
    var destination: Destination = .fiscalRoom
    var bubbleText = ""
    var bubbleStyle: BubbleStyle = .normal
    var bubbleRemaining: Double = 0
    var facingLeft = false
    var movingTime: Double = 0
    var isWalking: Bool { !route.isEmpty }
}

struct TIState {
    var position = GridPoint(-3.4, 5.2)
    var bubbleText = ""
    var bubbleStyle: BubbleStyle = .normal
}

/// Estado completo do escritório num instante — é isto que o Mac vai
/// publicar no servidor e o celular vai receber na etapa de sincronização.
struct OfficeSnapshot {
    var actors: [ActorState]
    var fiscal: FiscalState
    var ti: TIState
    var isSimulated: Bool
}

/// Paleta de 12 cores bem distintas, igual à do app do Mac.
enum AgentPalette {
    static let all: [UInt32] = [0x3ECF6E, 0x3E9BFF, 0xA06BFF, 0xFF8A3E, 0xFF5C9E, 0xFFD23E,
                                0xFF5252, 0x2ED3D3, 0xA8E063, 0xE84FE8, 0xFF7A5C, 0x5C7CFF]
    private static let order = ["Neo","Marte","Luna","Iris","Pegasus","Cypher","Athena","Panda"]
    static func hex(for name: String) -> UInt32 {
        if let i = order.firstIndex(of: name) { return all[i % all.count] }
        return all[abs(name.hashValue) % all.count]
    }
}
