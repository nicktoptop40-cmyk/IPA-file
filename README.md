# VR BOX OS: Neon White Ultimate

Aplicativo iOS (iPhone, iOS 17+) em Swift e SwiftUI, para uso com headsets do tipo VR Box.

## O que está pronto

Tudo abaixo compila e passa nos testes automáticos no simulador. Nada foi testado ainda em um iPhone real.

| Parte | Conteúdo |
|---|---|
| Interface | Início, Apps, Jogos, Modo VR, Roblox, Controles e Ajustes |
| Controles 3D | Dois modelos feitos no Blender, com cerca de 106 mil triângulos cada |
| Mãos | Câmera traseira e Vision: os controles 3D ocupam o lugar das mãos |
| Gestos | Pinça clica; pinça e arraste move ou rola; duas pinças mudam o tamanho |
| Apps no VR | Sites em até três janelas flutuantes, com teclado e barra de endereço |
| Roblox | Abre experiências no app oficial, que precisa estar instalado |
| Headsets | Perfis para VR Box 2.0, VR Shinecon e Gear VR, com calibração |
| Experiências | Neon Runner, Space Explorer, VR Arena e Cinema |
| IPA | O CI gera uma IPA sem assinatura. O fluxo com assinatura nunca foi executado |

## Pastas

| Pasta | Responsabilidade |
|---|---|
| `App/` | Ponto de entrada, serviços compartilhados e rotação da tela |
| `Core/` | Relógio, bateria, rede, capacidades do aparelho, orçamento gráfico |
| `UI/` | Tema, barra de sistema, navegação e telas |
| `VR/` | Lentes, imagem por olho, cenas e janelas de apps |
| `Tracking/` | Movimento da cabeça e das mãos |
| `Controllers/` | Modelos 3D, controles Bluetooth e ponteiros |
| `Games/` | Jogos |
| `Roblox/` | Modo Roblox |
| `Settings/` | Preferências |
| `Assets/` | Modelos USDZ, imagens e ícone |
| `Blender/` | Scripts que geram os modelos |
| `Tests/` | Testes |

O projeto Xcode é gerado de `project.yml` pelo [XcodeGen](https://github.com/yonaskolb/XcodeGen).
Para compilar e instalar, veja [Documentation/COMPILAR_IPA.md](Documentation/COMPILAR_IPA.md).

## Limites da plataforma

- O iOS não executa outros apps instalados dentro deste. As janelas mostram os sites dos serviços, e alguns recusam o login.
- O Roblox abre em tela cheia no próprio app, sem imagem dividida para o headset.
- As mãos dependem da câmera traseira descoberta. A precisão não se compara à de um Meta Quest.
- O iPhone não recebe a posição dos controles Meta Quest 3S. Controles Bluetooth informam só botões e eixos.
- 3DOF mede só a direção do olhar. 6DOF usa o ARKit e a câmera traseira.
- Os fabricantes não publicam a distorção das lentes. Os valores dos perfis são estimativas para calibrar.
- As bordas das janelas de apps seguem a lente só nos cantos.
