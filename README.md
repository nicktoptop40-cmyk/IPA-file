# VR BOX OS: Neon White Ultimate

Aplicativo iOS (iPhone, iOS 17+) em Swift e SwiftUI, para uso com headsets do tipo VR Box.

## Estado das etapas

| Etapa | Conteúdo | Estado |
|---|---|---|
| 1 | Estrutura, interface, barra de sistema, navegação, identidade | Compila e passa nos testes no CI; falta conferir o visual e testar em um iPhone |
| 2 | Controles 3D no Blender e RealityKit | Não iniciada |
| 3 | CoreMotion, calibração, 3DOF/6DOF | Não iniciada |
| 4 | Modo VR Box estereoscópico | Não iniciada |
| 5 | Biblioteca de aplicativos e central de jogos | Não iniciada |
| 6 | Neon Runner, Space Explorer, VR Arena | Não iniciada |
| 7 | Otimização, testes e IPA assinada | Não iniciada |

Uma etapa só passa a concluída depois de compilar e passar nos testes em um Mac ou no CI.

## Pastas

| Pasta | Responsabilidade |
|---|---|
| `App/` | Ponto de entrada e serviços compartilhados |
| `Core/` | Relógio, bateria, rede, capacidades do aparelho, orçamento gráfico |
| `UI/` | Tema, fundo, barra de sistema, navegação, telas |
| `VR/` | Modo VR (Etapa 4) |
| `Tracking/` | Estado do rastreamento (motor na Etapa 3) |
| `Controllers/` | Controles Bluetooth; modelos 3D na Etapa 2 |
| `Games/` | Jogos (Etapas 5 e 6) |
| `Settings/` | Preferências e persistência |
| `Assets/` | Ícone e cores; modelos USDZ na Etapa 2 |
| `Blender/` | Arquivos-fonte e scripts Blender |
| `Tests/` | Testes unitários e de interface |

O projeto Xcode é gerado de `project.yml` pelo [XcodeGen](https://github.com/yonaskolb/XcodeGen).
Para compilar e instalar, veja [Documentation/COMPILAR_IPA.md](Documentation/COMPILAR_IPA.md).

## Limites da plataforma

- O iOS não permite listar todos os apps instalados nem executá-los dentro de painéis do app.
- O iPhone não recebe a posição espacial dos controles Meta Quest 3S. Os modelos 3D serão visuais.
- Controles Bluetooth compatíveis informam botões e eixos, não a posição no espaço.
- 3DOF mede só orientação. 6DOF depende do ARKit e da câmera traseira, que o headset pode cobrir.
