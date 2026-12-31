# Office Agents

Aplicativo nativo para macOS com um escritório isométrico em pixel art. A interface usa SwiftUI e a cena usa SpriteKit. A simulação roda localmente.

## Abrir o projeto

Abra `OfficeAgents.xcodeproj` no Xcode, selecione o esquema **OfficeAgents** e execute com ⌘R. Requer macOS 14 ou posterior. O projeto foi compilado com Xcode 27.3 e Swift 6.4.4, em modo de linguagem Swift 5.

Para compilar pelo Terminal, na pasta do projeto:

```sh
xcodebuild -project OfficeAgents.xcodeproj -scheme OfficeAgents -configuration Release -derivedDataPath build build
```

O aplicativo será criado em `build/Build/Products/Release/OfficeAgents.app`.

## Usar

- Alex, Luna e Theo aparecem na primeira execução, vazios e ociosos.
- Todo agente nasce vazio: só o bonequinho, sem fazer nada, até você ativar um modelo nas configurações dele.
- Cada agente tem um botão de engrenagem que abre as **configurações individuais** dele: modelos, rotinas e permissões. Nada ali vale para os outros agentes.
- Em **Adicionar modelo manualmente** você cadastra o modelo daquele agente, principalmente web: provedor (OpenAI, Claude/Anthropic, Gemini, OpenRouter, Groq, NVIDIA NIM — com modelos sugeridos e busca no catálogo — ou outra API compatível com OpenAI), ID do modelo digitado por você, endpoint editável e chave de API. Também dá para usar o Ollama local (com busca dos modelos instalados) ou o modelo simulado. Marque "Ativar para este agente ao adicionar" ou use o botão **Ativar** na lista de modelos dele.
- Nas configurações também ficam as **rotinas** do agente: título, instrução e intervalo em minutos (0 = só manual, pelo botão **Executar rotina agora** nos detalhes do agente).
- Nos detalhes do agente, **Adicionar tarefa** coloca uma tarefa avulsa na fila dele: título e instrução, status (pendente, executando, concluída, erro ou negada) e resultado aparecem ali. O orquestrador executa uma de cada vez com o modelo ativo, passando pela permissão; sem modelo ativo, a tarefa fica pendente até um modelo ser ativado.
- Pause, retome, ajuste a velocidade e altere o zoom pelos controles da janela.
- Agentes com modelo ativo trabalham, caminham, conversam e fazem pausas. O registro mostra as falas, resultados de rotinas e mudanças de atividade.
- Existem quatro mesas. Agentes adicionais com modelo ativo aguardam a disponibilidade e recebem uma mesa quando ela fica livre.
- A lista de agentes (com modelos, rotinas e permissões de cada um) é salva nas preferências locais do macOS. Chaves de API ficam no Keychain. O histórico de atividade pertence à sessão atual.

## Organização

- `OfficeAgents/Models` contém os dados dos agentes e estados.
- `OfficeAgents/Engine/OfficeOrchestrator.swift` coordena deslocamentos, mesas e conversas.
- `OfficeAgents/Engine/AgentBrain.swift` define a interface do cérebro simulado.
- `OfficeAgents/Engine/OfficeStore.swift` conecta a simulação à interface e salva o cadastro.
- `OfficeAgents/Scene` contém a cena SpriteKit e a arte pixelada gerada em código.
- `OfficeAgents/Views` contém a interface SwiftUI e o editor.

## Modelos de IA e o orquestrador

O modelo de IA é passivo: ele só responde quando é chamado. Quem mantém o agente ativo é o **orquestrador** (`OfficeStore` + `OfficeOrchestrator`): ele agenda as rotinas de cada agente, acorda o agente quando a rotina vence (ou quando você manda executar), pede permissão e só então chama o modelo ativo daquele agente.

Antes de executar uma rotina, o app mostra **Permitir / Permitir para sempre / Negar**. "Para sempre" vale só para aquela rotina daquele agente e pode ser revogado nas configurações dele.

Provedores suportados por agente: Ollama local, OpenAI, Claude (Anthropic), Gemini (Google), OpenRouter, Groq, NVIDIA NIM (`https://integrate.api.nvidia.com/v1`, com modelos sugeridos e busca no catálogo usando a chave), qualquer API compatível com OpenAI (endpoint manual) e um modelo simulado sem IA, para testar o fluxo sem gastar chave.

## Verificações

Com o Swift disponível no Terminal, execute:

```sh
./Tests/run-checks.sh
```

As verificações exercitam conversas, pausas, cadastro, edição, remoção e compartilhamento das mesas.
