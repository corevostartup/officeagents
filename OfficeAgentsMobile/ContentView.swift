import SwiftUI
import SpriteKit

struct ContentView: View {
    @StateObject private var source = SimulatedOfficeSource()
    @State private var scene = OfficeScene(size: CGSize(width: 800, height: 500))
    @State private var selectedID: UUID?
    @State private var showConnection = false
    @State private var panel: Panel?
    @State private var taskAgentID: UUID?

    enum Panel: String, Identifiable {
        case agentes, tarefas, pautas, atas, fiscal, ti
        var id: String { rawValue }
    }
    @State private var lastMagnification: CGFloat = 1
    @State private var lastDrag = CGSize.zero

    private var selected: ActorState? {
        source.snapshot.actors.first { $0.id == selectedID }
    }

    var body: some View {
        ZStack {
            SpriteView(scene: scene)
                .ignoresSafeArea()
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            scene.zoom = min(max(scene.zoom * value / lastMagnification, 0.6), 4)
                            lastMagnification = value
                        }
                        .onEnded { _ in lastMagnification = 1; UserDefaults.standard.set(Double(scene.zoom), forKey: "mobileZoom") }
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            scene.pan.x += value.translation.width - lastDrag.width
                            scene.pan.y -= value.translation.height - lastDrag.height
                            lastDrag = value.translation
                        }
                        .onEnded { _ in lastDrag = .zero; UserDefaults.standard.set(Double(scene.pan.x), forKey: "mobilePanX"); UserDefaults.standard.set(Double(scene.pan.y), forKey: "mobilePanY") }
                )

            VStack {
                HStack(spacing: 8) {
                    Image("AppLogo").resizable().interpolation(.none).frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 7))
                    Text("OfficeAgents")
                        .font(.headline)
                    Text("Modo simulado")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.orange.opacity(0.85)))
                        .foregroundStyle(.white)
                    Spacer()
                    Button {
                        scene.resetView(); UserDefaults.standard.set(1.0, forKey: "mobileZoom"); UserDefaults.standard.set(0.0, forKey: "mobilePanX"); UserDefaults.standard.set(0.0, forKey: "mobilePanY")
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }
                    .accessibilityLabel("Fit")
                    Button {
                        withAnimation(.easeInOut(duration: 0.32)) { showConnection = true }
                    } label: {
                        Image(systemName: "link")
                    }
                }
                .padding(10)
                .background(MobileTheme.panel.opacity(0.94), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(MobileTheme.line, lineWidth: 1))
                .foregroundStyle(MobileTheme.text)
                .tint(MobileTheme.accent)
                .padding(.horizontal, 10)

                Spacer()

                HStack(spacing: 6) {
                    panelButton("Agentes", "person.3.fill", .agentes)
                    panelButton("Tarefas", "checklist", .tarefas)
                    panelButton("Pautas", "person.3", .pautas)
                    panelButton("Atas", "doc.text", .atas)
                    panelButton("Fiscal", "magnifyingglass", .fiscal)
                    panelButton("TI", "server.rack", .ti)
                }
                .padding(8)
                .background(MobileTheme.panel.opacity(0.94), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(MobileTheme.line, lineWidth: 1))
                .foregroundStyle(MobileTheme.text)
                .tint(MobileTheme.accent)
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
        .onAppear {
            scene.scaleMode = .resizeFill
            scene.onSelect = { id in selectedID = id; withAnimation(.easeInOut(duration: 0.32)) { taskAgentID = id } }
            let z = UserDefaults.standard.double(forKey: "mobileZoom")
            scene.zoom = z > 0 ? CGFloat(z) : 1
            scene.pan = CGPoint(x: UserDefaults.standard.double(forKey: "mobilePanX"),
                                y: UserDefaults.standard.double(forKey: "mobilePanY"))
            source.start()
            syncScene()
        }
        .onDisappear { source.stop() }
        .onChange(of: source.snapshot.actors.map { "\($0.id)-\($0.position.x)-\($0.position.y)-\($0.activity.rawValue)-\($0.bubbleText)" }) { _, _ in
            syncScene()
        }
        .overlay { panelLayer }
    }

    // Painéis surgem deslizando da esquerda, como no app do Mac,
    // e voltam para a esquerda ao fechar.
    @ViewBuilder
    private var panelLayer: some View {
        ZStack {
            if panel != nil || taskAgentID != nil || showConnection {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture { closePanels() }
                    .transition(.opacity)
            }
            GeometryReader { geo in
                HStack(spacing: 0) {
                    Group {
                        if let panel {
                            switch panel {
                            case .agentes: agentesPanel
                            case .tarefas: TasksPanel(source: source, onClose: closePanels)
                            case .pautas: PautasPanel(onClose: closePanels)
                            case .atas: AtasPanel(onClose: closePanels)
                            case .fiscal: FiscalPanel(source: source, onClose: closePanels)
                            case .ti: TIPanel(onClose: closePanels)
                            }
                        } else if let taskAgentID {
                            AgentTaskView(source: source, agentID: taskAgentID, onClose: closePanels)
                        } else if showConnection {
                            ConnectionView(onClose: closePanels)
                        }
                    }
                    .frame(width: min(geo.size.width - 24, 520))
                    .frame(maxHeight: .infinity)
                    .padding(.leading, 12)
                    .padding(.vertical, 12)
                    .transition(.move(edge: .leading))
                    Spacer(minLength: 0)
                }
            }
        }
        .animation(.easeInOut(duration: 0.32), value: panel)
        .animation(.easeInOut(duration: 0.32), value: taskAgentID)
        .animation(.easeInOut(duration: 0.32), value: showConnection)
    }

    private var agentesPanel: some View {
        AgentsPanel(source: source, onClose: closePanels, onSelect: selectAgent)
    }

    private func selectAgent(_ id: UUID) {
        withAnimation(.easeInOut(duration: 0.32)) { panel = nil; taskAgentID = id }
    }

    private func closePanels() {
        withAnimation(.easeInOut(duration: 0.32)) {
            panel = nil
            taskAgentID = nil
            showConnection = false
        }
    }

    private func panelButton(_ title: String, _ icon: String, _ target: Panel) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.32)) { panel = target }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .accessibilityLabel(title)
            .background(MobileTheme.panelLight, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(MobileTheme.line, lineWidth: 1))
            .foregroundStyle(MobileTheme.text)
        }
    }

    private func syncScene() {
        scene.sync(source.snapshot.actors, selected: selectedID,
                   fiscal: source.snapshot.fiscal, fiscalHasModel: true,
                   ti: source.snapshot.ti)
    }
}

/// Conexão com o escritório real: preparada, ainda não ativa.
/// Na etapa do servidor, estes campos ligam na fonte remota
/// (API com banco e tempo real, chave privada/pareamento).
struct ConnectionView: View {
    let onClose: () -> Void
    @State private var apiAddress = ""
    @State private var privateKey = ""

    var body: some View {
        MacPanel(icon: "link", title: "Conexão",
                 subtitle: "Sincronização com o escritório do Mac",
                 onClose: onClose) {
            HStack { SimulatedBadge(); Spacer() }
            MacCard {
                Text("Modo simulado: a salinha roda no celular, sem sincronização e sem IA.")
                    .font(.system(size: 15)).foregroundStyle(MobileTheme.text)
            }
            MacSectionTitle(text: "Sincronização — em breve")
            MacCard {
                TextField("Endereço da API", text: $apiAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(true)
                    .font(.system(size: 16))
                    .padding(10)
                    .background(MobileTheme.background, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(MobileTheme.line, lineWidth: 1))
                SecureField("Chave privada", text: $privateKey)
                    .disabled(true)
                    .font(.system(size: 16))
                    .padding(10)
                    .background(MobileTheme.background, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(MobileTheme.line, lineWidth: 1))
                Text("Conectar (em breve)")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(MobileTheme.accentText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(MobileTheme.accent.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
            }
            Text("Quando o servidor existir, o Mac publica o estado do escritório e este app mostra a salinha ao vivo.")
                .font(.system(size: 13)).foregroundStyle(MobileTheme.muted)
        }
    }
}


struct IdentifiedID: Identifiable { let id: UUID }
