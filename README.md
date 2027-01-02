# VR BOX OS: Neon White Ultimate

Aplicativo iOS (iPhone, iOS 17+) em Swift e SwiftUI, para uso com headsets do tipo VR Box.

## O que está pronto

Tudo abaixo compila e passa nos testes automáticos no simulador. Nada foi testado ainda em um iPhone real.

| Parte | Conteúdo |
|---|---|
| Interface | Início, Apps, Jogos, Modo VR, Roblox, Controles e Ajustes |
| Controles 3D | Dois modelos sem anel feitos no Blender, com gatilho, grip, analógico e botões que se movem |
| Mãos | MediaPipe Hand Landmarker com reforço por cor e filtro One Euro. Luvas que seguram os controles, silhueta neon ou esqueleto |
| Gestos | Pinça, apontar, mão aberta, punho e passada lateral. Veja [HAND_TRACKING.md](Documentation/HAND_TRACKING.md) |
| Ambientes | Oásis, Chalé na neve e Estação orbital, renderizados no Blender e com profundidade; cinco cenários simples, foto 360° e mundo real pela câmera |
| Abertura | Marca, controles e um portal que se abre para o cenário. Um toque ou uma pinça a encurta |
| Apps no VR | Launcher em páginas, barra de sistema e sites em até três janelas flutuantes, com teclado e barra de endereço |
| Cilla | Jogo WebXR em VR com as mãos, incluído por script |
| Roblox VR | O Roblox roda em VR no computador, pelo SteamVR; a imagem vem para o headset e a cabeça, as mãos e a pinça voltam para o jogo |
| Roblox no iPhone | Abre experiências no app oficial, que precisa estar instalado |
| Headsets | Perfis para VR Box 2.0, VR Shinecon e Gear VR, com calibração |
| Experiências | Apple Gorilla Z, Neon Runner, Space Explorer, VR Arena e Cinema |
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
| `Link/` | Conexão com o PC, vídeo e envio dos movimentos |
| `SteamVR/` | Driver do SteamVR para Windows, em C++ |
| `Settings/` | Preferências |
| `Assets/` | Modelos USDZ, imagens e ícone |
| `Blender/` | Scripts que geram os modelos |
| `Tests/` | Testes |

O projeto Xcode é gerado de `project.yml` pelo [XcodeGen](https://github.com/yonaskolb/XcodeGen).
É preciso o Xcode 26.4 ou mais novo, por causa do pacote do MediaPipe. O GitHub usa o `macos-26-intel`.
Para compilar e instalar, veja [Documentation/COMPILAR_IPA.md](Documentation/COMPILAR_IPA.md).

## Limites da plataforma

- Um APK não abre no iOS: o código é para Android e o iOS não tem as bibliotecas nem o sistema de que ele precisa.
- O iOS não executa outros apps instalados dentro deste. As janelas mostram os sites dos serviços, e alguns recusam o login.
- No iPhone, o Roblox abre em tela cheia no próprio app, sem imagem dividida. Em VR, só pelo PC.
- Pelo PC, o som sai no computador e a imagem não é cifrada na rede local: só o pareamento usa o código.
- O codificador da Intel é instável no Media Foundation; nessas placas o vídeo é feito pelo processador.
- As mãos dependem da câmera traseira descoberta. A precisão não se compara à de um Meta Quest.
- O MediaPipe declara coletar dados de desempenho e diagnóstico. As imagens ficam no iPhone.
- O iPhone não recebe a posição dos controles Meta Quest 3S. Controles Bluetooth informam só botões e eixos.
- 3DOF mede só a direção do olhar. 6DOF usa o ARKit e a câmera traseira.
- Os fabricantes não publicam a distorção das lentes. Os valores dos perfis são estimativas para calibrar.
- As bordas das janelas de apps seguem a lente só nos cantos.

## Apple Gorilla Z

Pega-pega de gorilas em três mapas próprios, com cinco adversários controlados pelo app.

- **Andar:** a mão que encosta em algo gruda, e puxar leva o corpo. Empurrar com força pula. Vale para chão, parede e árvore.
- **Rastreamento:** o jogo liga o 6DOF (ARKit) sozinho quando o iPhone permite. A câmera do headset precisa estar descoberta.
- **Sem as mãos:** analógico esquerdo anda, direito gira e A pula. Segurar a tela também anda.
- **Rounds:** três de 90 segundos, um por mapa. Um gorila começa em lava, e quem é pego também passa a pegar.
- **Modelos próprios:** em Jogos, "Usar meus mapas" aceita `GorilaCanyon`, `GorilaCavernas`, `GorilaFloresta`, `GorilaLobby` e `GorilaJogador` em `.usdz`. Eles ficam só no aparelho. Colisão e caminhos saem da própria malha.

Os modelos vêm de `Blender/scripts/build_gorilla.py`. A ideia de andar com os braços segue a locomoção publicada pela Another Axiom; código e arte daqui são próprios, sem ligação com ela.

## Modelos e cenários

Tudo sai de scripts do Blender, em `Blender/scripts`. Nenhuma textura vem da internet.

| Script | Gera |
|---|---|
| `build_controllers.py` | `Assets/Controllers/*.usdz` |
| `build_hand.py` | `Assets/Hands/hand.bin`: malha contínua, com pesos por osso |
| `build_environments.py -- oasis` (ou `chale`, `estacao`) | Panorama 4096×2048 e a malha do que está perto |
| `preview_grip.py` | Conferência da mão segurando o controle |
| `build_covers.py` | Capa dos Apps e imagem do Início |

O app projeta o panorama sobre a malha próxima. A luz já vem calculada, e cada olho vê o piso e as plantas de um ponto diferente.

## Cilla

O Cilla é um jogo WebXR de outro autor. Os arquivos dele não ficam neste repositório, então a IPA do GitHub vem sem o jogo. Para incluir:

```
python Scripts/adicionar_cilla.py VR-BOX-OS-NEON-WHITE-unsigned.ipa Cilla.ipa
```

Assine a IPA que sai desse comando. O Safari do iPhone não tem WebXR: `Assets/Web/webxr.js` cria essa API na página, com a cabeça, as mãos e os controles do app. Punho fechado agarra, pinça é o gatilho, e as duas mãos abertas voltam para a Central.

## Roblox em VR pelo PC

1. Instale a Steam, o SteamVR e o Roblox no Windows. Abra o SteamVR uma vez.
2. Baixe o branch [`pc`](https://github.com/nicktoptop40-cmyk/IPA-file/archive/refs/heads/pc.zip) e extraia a pasta.
3. Com o SteamVR fechado, abra `Instalar.cmd`. Ele mostra o endereço e o código do PC.
4. No app, em **Roblox**, digite os dois. O iPhone e o PC precisam estar no mesmo Wi-Fi.
5. Abra o SteamVR, escolha um jogo no app e, no Roblox do PC, ligue **Configurações > VR**.

`Instalar.cmd -Desinstalar` remove o driver. `Instalar.cmd -SoVRBoxOS` também desliga outros drivers de headset, com cópia de segurança dos ajustes.
