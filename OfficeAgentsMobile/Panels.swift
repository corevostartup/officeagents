import SwiftUI

// Visual idêntico aos painéis do app macOS (referência: tela Atas do Mac):
// painel azul-marinho quase preto, borda fina dourada, cabeçalho com ícone
// amarelo + título branco + subtítulo cinza-azulado, botão principal
// verde-menta com texto escuro, X circular cinza, divisor fino e cartões
// azul-acinzentados com selo escuro de texto verde-menta.
extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255)/255, green: Double((hex >> 8) & 255)/255, blue: Double(hex & 255)/255)
    }
}

enum MobileTheme {
    static let background = Color(hex: 0x0D1720)   // painel do Mac
    static let panel = Color(hex: 0x14202B)
    static let panelLight = Color(hex: 0x1D2B38)   // cartão interno
    static let line = Color(hex: 0x2A3B49)
    static let gold = Color(hex: 0x8A7A4A)         // borda dourada fina
    static let text = Color(hex: 0xF2F5F3)
    static let muted = Color(hex: 0x93A7B5)        // cinza-azulado
    static let accent = Color(hex: 0x8FE3C8)       // verde-menta
    static let accentText = Color(hex: 0x0E2A22)
    static let yellow = Color(hex: 0xF2C14E)
    static let rose = Color(hex: 0xE58A8A)         // lixeira rosada
    static let sealBackground = Color(hex: 0x12242E)
}

// MARK: - Componentes no padrão do Mac

struct MacPanel<Content: View>: View {
    let icon: String
    let title: String
    let subtitle: String
    var primaryTitle: String? = nil
    var primaryAction: (() -> Void)? = nil
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(MobileTheme.yellow)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(MobileTheme.text)
                    Text(subtitle)
                        .font(.system(size: 14))
                        .foregroundStyle(MobileTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if let primaryTitle, let primaryAction {
                    Button(action: primaryAction) {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                            Text(primaryTitle).font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(MobileTheme.accentText)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(MobileTheme.accent, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(MobileTheme.text)
                        .frame(width: 30, height: 30)
                        .background(Color(hex: 0x5B6B76), in: Circle())
                }
                .accessibilityLabel("Fechar")
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 14)

            Rectangle().fill(MobileTheme.line).frame(height: 1)
                .padding(.horizontal, 18)

            ScrollView {
                // barra fininha invisível: só aparece rolando
                VStack(alignment: .leading, spacing: 12) {
                    content()
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
        }
        .background(MobileTheme.background)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(MobileTheme.gold.opacity(0.75), lineWidth: 1))
        .shadow(color: .black.opacity(0.55), radius: 24, x: 0, y: 8)
        .foregroundStyle(MobileTheme.text)
        .environment(\.colorScheme, .dark)
    }
}

struct MacCard<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 5) { content() }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MobileTheme.panelLight, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct MacSeal: View {
    let text: String
    var color: Color = MobileTheme.accent
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(MobileTheme.sealBackground, in: Capsule())
    }
}

struct SimulatedBadge: View {
    var body: some View { MacSeal(text: "Simulado", color: MobileTheme.yellow) }
}

func statusSeal(_ status: SimTaskStatus) -> MacSeal {
    switch status {
    case .pending: return MacSeal(text: status.rawValue, color: MobileTheme.yellow)
    case .running: return MacSeal(text: status.rawValue, color: Color(hex: 0x8FC7E8))
    case .done: return MacSeal(text: status.rawValue)
    }
}

struct MacSectionTitle: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(MobileTheme.muted)
            .padding(.top, 6)
    }
}

// MARK: - Tarefas (geral)

struct TasksPanel: View {
    @ObservedObject var source: SimulatedOfficeSource
    let onClose: () -> Void
    @State private var detail: SimTask?

    var body: some View {
        ZStack {
        MacPanel(icon: "checklist", title: "Tarefas",
                 subtitle: "Tarefas de todos os agentes", onClose: onClose) {
            HStack { SimulatedBadge(); Spacer() }
            ForEach(source.tasks.reversed()) { task in
                MacCard {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "doc.text")
                            .foregroundStyle(MobileTheme.accent)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(task.text)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(MobileTheme.text)
                            Text(source.snapshot.actors.first { $0.id == task.agentID }?.agent.name ?? "Agente")
                                .font(.system(size: 14))
                                .foregroundStyle(MobileTheme.muted)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 6) {
                            statusSeal(task.status)
                            Button("Detalhes") { withAnimation(.easeInOut(duration: 0.32)) { detail = task } }
                                .font(.system(size: 13, weight: .semibold)).foregroundStyle(MobileTheme.accent)
                        }
                    }
                }
            }
            if source.tasks.isEmpty {
                MacCard {
                    Text("Nenhuma tarefa ainda.")
                        .font(.system(size: 15)).foregroundStyle(MobileTheme.muted)
                }
            }
        }
        if let detail, let actor = source.snapshot.actors.first(where: { $0.id == detail.agentID }) {
            TaskDetailsPanel(task: source.tasks.first(where: { $0.id == detail.id }) ?? detail,
                             agentName: actor.agent.name, colorHex: actor.agent.colorHex) {
                withAnimation(.easeInOut(duration: 0.32)) { self.detail = nil }
            }.transition(.move(edge: .leading)).zIndex(1)
        }
        }
    }
}

// MARK: - Pautas e Atas

struct SimPauta: Identifiable {
    let id = UUID()
    let subject: String
    let participants: String
    let rounds: String
    let inProcess: Bool
    let conclusion: String
}

let simPautas: [SimPauta] = [
    .init(subject: "Quais dessa lista, decidam quais 3 melhores projetos com…",
          participants: "Neo, Marte, Luna, Iris, Pegasus",
          rounds: "Mesa Redonda · 24 Dec 2026 at 0:01", inProcess: true,
          conclusion: "Em processo: a ideia está passando de agente em agente."),
    .init(subject: "Quem Ganharia entre uma Luta entre um T-Rex e 3 Tigres?",
          participants: "Alex, Marte, Luna, Iris",
          rounds: "Mesa Redonda · 23 Dec 2026 at 21:00", inProcess: false,
          conclusion: "Decidido começar pelo visualizador no celular, com sincronização depois."),
    .init(subject: "Fale sobre aviões de Caça",
          participants: "Alex, Luna, Marte",
          rounds: "Reunião de tarefa (antiga) · 23 Dec 2026 at 16:05", inProcess: false,
          conclusion: "Design à esquerda do Marketing e TI abaixo do Design, com agente do sistema.")
]

struct PautasPanel: View {
    let onClose: () -> Void
    var body: some View {
        MacPanel(icon: "person.3.fill", title: "Pautas",
                 subtitle: "Mesa Redonda da sala de reuniões",
                 primaryTitle: "Nova pauta", primaryAction: {},
                 onClose: onClose) {
            HStack { SimulatedBadge(); Spacer() }
            ForEach(simPautas) { pauta in
                MacCard {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "doc.text")
                            .foregroundStyle(MobileTheme.accent).padding(.top, 2)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(pauta.subject)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(MobileTheme.text)
                            Text(pauta.rounds)
                                .font(.system(size: 14)).foregroundStyle(MobileTheme.muted)
                            Text(pauta.participants)
                                .font(.system(size: 14)).foregroundStyle(MobileTheme.muted)
                        }
                        Spacer()
                        MacSeal(text: pauta.inProcess ? "● Em processo" : "Concluído",
                                color: pauta.inProcess ? Color(hex: 0x8FC7E8) : MobileTheme.accent)
                    }
                }
            }
        }
    }
}

struct AtasPanel: View {
    let onClose: () -> Void
    @State private var selected: SimPauta?

    var body: some View {
        ZStack {
            MacPanel(icon: "doc.text.fill", title: "Atas",
                     subtitle: "Documentos da sala de reuniões",
                     primaryTitle: "Nova pauta", primaryAction: {},
                     onClose: onClose) {
                ForEach(simPautas) { pauta in
                    Button { withAnimation(.easeInOut(duration: 0.32)) { selected = pauta } } label: {
                        MacCard {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "doc.text")
                                    .foregroundStyle(MobileTheme.accent).padding(.top, 2)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(pauta.subject)
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundStyle(MobileTheme.text)
                                        .multilineTextAlignment(.leading)
                                    Text(pauta.rounds)
                                        .font(.system(size: 14)).foregroundStyle(MobileTheme.muted)
                                    Text(pauta.participants)
                                        .font(.system(size: 14)).foregroundStyle(MobileTheme.muted)
                                }
                                Spacer()
                                MacSeal(text: pauta.inProcess ? "● Em processo" : "Concluído",
                                        color: pauta.inProcess ? Color(hex: 0x8FC7E8) : MobileTheme.accent)
                                Image(systemName: "trash")
                                    .foregroundStyle(MobileTheme.rose).padding(.top, 2)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            if let selected {
                MacPanel(icon: "doc.text.fill", title: "Ata",
                         subtitle: selected.rounds,
                         onClose: { withAnimation(.easeInOut(duration: 0.32)) { self.selected = nil } }) {
                    HStack {
                        MacSeal(text: selected.inProcess ? "● Em processo" : "Concluído",
                                color: selected.inProcess ? Color(hex: 0x8FC7E8) : MobileTheme.accent)
                        SimulatedBadge(); Spacer()
                    }
                    MacCard {
                        Text(selected.subject)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(MobileTheme.text)
                        Text(selected.participants)
                            .font(.system(size: 14)).foregroundStyle(MobileTheme.muted)
                    }
                    MacSectionTitle(text: "Conclusão")
                    MacCard {
                        Text(selected.conclusion)
                            .font(.system(size: 15)).foregroundStyle(MobileTheme.text)
                    }
                    Text("Documento simulado. Na sincronização, a ata real vem do Mac.")
                        .font(.system(size: 13)).foregroundStyle(MobileTheme.muted)
                }
                .transition(.move(edge: .leading))
                .zIndex(1)
            }
        }
    }
}

// MARK: - Fiscal e TI

struct FiscalPanel: View {
    @ObservedObject var source: SimulatedOfficeSource
    let onClose: () -> Void

    var body: some View {
        MacPanel(icon: "magnifyingglass", title: "Fiscal",
                 subtitle: "Sala do Fiscal · agente do sistema",
                 primaryTitle: "Fiscalizar agora", primaryAction: {},
                 onClose: onClose) {
            HStack { SimulatedBadge(); MacSeal(text: "SISTEMA", color: Color(hex: 0xC4A8F0)); Spacer() }
            MacCard {
                Text("Última ronda")
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(MobileTheme.text)
                Text("Ronda a cada 30 min · todos em dia, ninguém fora do ar.")
                    .font(.system(size: 14)).foregroundStyle(MobileTheme.muted)
            }
            MacSectionTitle(text: "Agentes")
            ForEach(source.snapshot.actors) { actor in
                MacCard {
                    HStack(spacing: 10) {
                        Image(systemName: "person.fill")
                            .foregroundStyle(MobileTheme.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(actor.agent.name)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(MobileTheme.text)
                            Text(actor.activity.rawValue)
                                .font(.system(size: 14)).foregroundStyle(MobileTheme.muted)
                        }
                        Spacer()
                        MacSeal(text: "Em dia")
                    }
                }
            }
        }
    }
}

struct TIPanel: View {
    let onClose: () -> Void

    private let apis: [(String, String, Color)] = [
        ("Folha", "Funcionando", MobileTheme.accent),
        ("API de imagens", "Funcionando", MobileTheme.accent),
        ("API antiga", "Desativada", MobileTheme.muted)
    ]
    private let skills: [(String, String, Color)] = [
        ("Organizar fotos", "Funcionando", MobileTheme.accent),
        ("Relatórios", "Funcionando", MobileTheme.accent),
        ("Skill sem instruções", "Falhou", MobileTheme.rose)
    ]

    var body: some View {
        MacPanel(icon: "server.rack", title: "TI",
                 subtitle: "Sala de TI · verifica APIs e Skills",
                 primaryTitle: "Verificar agora", primaryAction: {},
                 onClose: onClose) {
            HStack { SimulatedBadge(); MacSeal(text: "SISTEMA", color: Color(hex: 0xC4A8F0)); Spacer() }
            MacSectionTitle(text: "APIs")
            ForEach(apis, id: \.0) { item in
                MacCard {
                    HStack(spacing: 10) {
                        Image(systemName: "link").foregroundStyle(MobileTheme.accent)
                        Text(item.0).font(.system(size: 16, weight: .bold))
                            .foregroundStyle(MobileTheme.text)
                        Spacer()
                        MacSeal(text: item.1, color: item.2)
                    }
                }
            }
            MacSectionTitle(text: "Skills")
            ForEach(skills, id: \.0) { item in
                MacCard {
                    HStack(spacing: 10) {
                        Image(systemName: "wand.and.stars").foregroundStyle(MobileTheme.accent)
                        Text(item.0).font(.system(size: 16, weight: .bold))
                            .foregroundStyle(MobileTheme.text)
                        Spacer()
                        MacSeal(text: item.1, color: item.2)
                    }
                }
            }
        }
    }
}

// MARK: - Tarefa do agente + detalhes

struct AgentTaskView: View {
    @ObservedObject var source: SimulatedOfficeSource
    let agentID: UUID
    let onClose: () -> Void
    @State private var text = ""
    @State private var showDetails = false
    @State private var detailTask: SimTask?

    private var actor: ActorState? {
        source.snapshot.actors.first { $0.id == agentID }
    }

    var body: some View {
        ZStack {
            if let actor {
                MacPanel(icon: "person.fill", title: actor.agent.name,
                         subtitle: "\(actor.agent.functionLabel) · \(actor.agent.room.rawValue)",
                         onClose: onClose) {
                    HStack {
                        SimulatedBadge()
                        Spacer()
                        Button { withAnimation(.easeInOut(duration: 0.32)) { showDetails = true } } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "gearshape.fill")
                                Text("Configuração").font(.system(size: 14, weight: .semibold))
                            }
                            .foregroundStyle(MobileTheme.text)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(MobileTheme.panelLight, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(MobileTheme.line, lineWidth: 1))
                        }
                    }
                    MacSectionTitle(text: "Nova tarefa")
                    MacCard {
                        TextField("Descreva a tarefa", text: $text, axis: .vertical)
                            .lineLimit(1...4)
                            .font(.system(size: 16))
                            .foregroundStyle(MobileTheme.text)
                            .padding(10)
                            .background(MobileTheme.background, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(MobileTheme.line, lineWidth: 1))
                        Button {
                            source.addTask(agentID: agentID, text: text)
                            text = ""
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "plus.circle.fill")
                                Text("Adicionar tarefa").font(.system(size: 15, weight: .semibold))
                            }
                            .foregroundStyle(MobileTheme.accentText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(MobileTheme.accent, in: RoundedRectangle(cornerRadius: 10))
                            .opacity(text.trimmingCharacters(in: .whitespaces).isEmpty ? 0.45 : 1)
                        }
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    MacSectionTitle(text: "Tarefas")
                    let mine = Array(source.tasks(for: agentID).reversed())
                    if mine.isEmpty {
                        MacCard {
                            Text("Nenhuma tarefa ainda.")
                                .font(.system(size: 15)).foregroundStyle(MobileTheme.muted)
                        }
                    }
                    ForEach(mine) { task in
                        MacCard {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "doc.text")
                                    .foregroundStyle(MobileTheme.accent).padding(.top, 2)
                                Text(task.text)
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(MobileTheme.text)
                                Spacer()
                                VStack(alignment: .trailing, spacing: 6) {
                                    statusSeal(task.status)
                                    Button("Detalhes") { withAnimation(.easeInOut(duration: 0.32)) { detailTask = task } }
                                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(hex: actor.agent.colorHex))
                                }
                            }
                        }
                    }
                }
                if let detailTask {
                    TaskDetailsPanel(task: source.tasks.first(where: { $0.id == detailTask.id }) ?? detailTask,
                                     agentName: actor.agent.name, colorHex: actor.agent.colorHex) {
                        withAnimation(.easeInOut(duration: 0.32)) { self.detailTask = nil }
                    }.transition(.move(edge: .leading)).zIndex(2)
                }
                if showDetails {
                    AgentDetailView(actor: actor) {
                        withAnimation(.easeInOut(duration: 0.32)) { showDetails = false }
                    }
                    .transition(.move(edge: .leading))
                    .zIndex(1)
                }
            }
        }
    }
}

struct AgentDetailView: View {
    let actor: ActorState
    let onClose: () -> Void
    @State private var browserOn = true

    var body: some View {
        MacPanel(icon: "gearshape.fill", title: actor.agent.name,
                 subtitle: "Detalhes e configuração do agente",
                 onClose: onClose) {
            HStack { SimulatedBadge(); Spacer() }
            MacCard {
                detailRow("Nome", actor.agent.name)
                detailRow("Função", actor.agent.functionLabel)
                detailRow("Sala", actor.agent.room.rawValue)
                HStack {
                    Text("Modelo").font(.system(size: 15)).foregroundStyle(MobileTheme.muted)
                    Spacer()
                    MacSeal(text: "Simulado", color: MobileTheme.yellow)
                }
            }
            MacSectionTitle(text: "Navegador")
            MacCard {
                Toggle(isOn: $browserOn) {
                    Text("Pode usar o navegador")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(MobileTheme.text)
                }
                .tint(MobileTheme.accent)
            }
            MacSectionTitle(text: "Rotinas")
            MacCard {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Resumo do dia").font(.system(size: 16, weight: .bold))
                            .foregroundStyle(MobileTheme.text)
                        Text("A cada 60 min").font(.system(size: 14))
                            .foregroundStyle(MobileTheme.muted)
                    }
                    Spacer()
                    MacSeal(text: "Ativa")
                }
            }
            MacCard {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Conferir pendências").font(.system(size: 16, weight: .bold))
                            .foregroundStyle(MobileTheme.text)
                        Text("Manual").font(.system(size: 14))
                            .foregroundStyle(MobileTheme.muted)
                    }
                    Spacer()
                    MacSeal(text: "Pausada", color: MobileTheme.muted)
                }
            }
            Text("Visualização simulada. Na sincronização, estes dados vêm do Mac.")
                .font(.system(size: 13)).foregroundStyle(MobileTheme.muted)
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.system(size: 15)).foregroundStyle(MobileTheme.muted)
            Spacer()
            Text(value).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(MobileTheme.text)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Agentes (como a barra lateral do Mac)

struct AgentColorCard: View {
    let actor: ActorState
    var body: some View {
        let c = Color(hex: actor.agent.colorHex)
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(c.opacity(0.28))
                Image(systemName: "person.fill").font(.system(size: 22)).foregroundStyle(c)
            }.frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(actor.agent.name).font(.system(size: 17, weight: .bold)).foregroundStyle(MobileTheme.text)
                Text(actor.agent.functionLabel).font(.system(size: 14)).foregroundStyle(c)
                Text(actor.agent.room.rawValue).font(.system(size: 13)).foregroundStyle(MobileTheme.muted)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 5) {
                Circle().fill(c).frame(width: 10, height: 10)
                MacSeal(text: actor.activity.rawValue, color: c)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(c.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(c.opacity(0.75), lineWidth: 1.5))
        .overlay(alignment: .leading) { Rectangle().fill(c).frame(width: 5).clipShape(RoundedRectangle(cornerRadius: 3)) }
    }
}

struct AgentsPanel: View {
    @ObservedObject var source: SimulatedOfficeSource
    let onClose: () -> Void
    let onSelect: (UUID) -> Void
    @State private var company = "System Pause Enterprise"
    var body: some View {
        MacPanel(icon: "person.3.fill", title: "Agentes",
                 subtitle: "Todos os agentes do escritório", onClose: onClose) {
            HStack { SimulatedBadge(); Spacer() }
            MacSectionTitle(text: "Empresa")
            MacCard {
                Menu {
                    Button("System Pause Enterprise") { company = "System Pause Enterprise" }
                    Button("Nova empresa (simulado)") { company = "Nova empresa" }
                } label: {
                    HStack {
                        Text(company).font(.system(size: 16, weight: .semibold)).foregroundStyle(MobileTheme.text)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").foregroundStyle(MobileTheme.muted)
                    }
                }
            }
            ForEach(source.snapshot.actors) { actor in
                Button { onSelect(actor.id) } label: { AgentColorCard(actor: actor) }
                    .buttonStyle(.plain)
            }
        }
    }
}

struct TaskDetailsPanel: View {
    let task: SimTask
    let agentName: String
    let colorHex: UInt32
    let onClose: () -> Void
    var body: some View {
        MacPanel(icon: "list.bullet.rectangle", title: "Detalhes da tarefa",
                 subtitle: "\(agentName) · \(task.status.rawValue)", onClose: onClose) {
            HStack { SimulatedBadge(); statusSeal(task.status); Spacer() }
            MacCard {
                Text(task.text).font(.system(size: 17, weight: .bold)).foregroundStyle(MobileTheme.text)
            }
            MacSectionTitle(text: "Log")
            ForEach(Array(task.log.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(Color(hex: colorHex)).frame(width: 8, height: 8).padding(.top, 6)
                    Text(line).font(.system(size: 15)).foregroundStyle(MobileTheme.text)
                    Spacer()
                }
            }
        }
    }
}
