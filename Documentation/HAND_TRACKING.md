# Mãos, gestos e launcher espacial

## Caminho de um quadro

```
AVCaptureSession ou ARKit → HandCamera → HandLandmarkerService (MediaPipe, GPU)
  → HandSides → HandGestures + HandFilter (One Euro) → HandTracker → ExperienceSession → cena e janelas
```

| Arquivo | Papel |
|---|---|
| `Tracking/HandCamera.swift` | Câmera ultra-angular em fila própria. Em 6DOF usa as imagens do ARKit |
| `Tracking/HandLandmarkerService.swift` | `LIVE_STREAM` com `detectAsync`, GPU e, se ela falhar, CPU |
| `Tracking/HandStability.swift` | Comprimento dos ossos aprendido, recusa de saltos impossíveis e teto de exposição |
| `Tracking/OneEuroFilter.swift` | Um filtro por articulação e um para a profundidade, com previsão curta |
| `Tracking/HandPose.swift` | 21 pontos da imagem para metros, pose da palma e mão esquerda ou direita |
| `Tracking/HandGestures.swift` | Gestos, passada lateral, mão parada e mira |
| `Controllers/HandVisual.swift` | Silhueta com contorno e brilho, esqueleto, anel do menu e partículas |
| `VR/Windows/WindowSystem.swift` | Janelas, launcher, barra e interação |
| `VR/EnvironmentStage.swift` | Ambientes 360° e mundo real |

### Usar só o serviço

```swift
let service = HandLandmarkerService { detection in
    // Chega em uma fila do MediaPipe. Cada mão traz 21 pontos na imagem e 21 em metros.
    print(detection.hands.count, detection.latency)
}
service.start()                                  // false se o modelo não abrir
service.submit(image, interface: .landscapeRight) // a cada quadro; descarta se o anterior não terminou
```

## Gestos

| Gesto | Como fazer | Resultado |
|---|---|---|
| Pinça | Juntar polegar e indicador | Clica ao soltar. Na moldura, arrasta; na página, rola |
| Apontar | Só o indicador esticado | O laser segue o dedo |
| Mão aberta | Dedos para cima, parada por 0,7 s | Abre ou fecha o menu (Central, Apps e Cinema) |
| Punho | Fechar a mão sobre uma janela | Segura por qualquer ponto. Puxar aproxima, empurrar afasta |
| Dois punhos ou duas pinças | Segurar a mesma janela e afastar as mãos | Muda o tamanho |
| Passada | Mover a mão 13 cm para o lado em até 0,35 s | Troca a página do launcher |

O punho tem prioridade sobre a pinça, porque os dedos também se encostam nele. Os limites têm histerese, e a
calibração ajusta os da pinça para cada mão. Nos jogos a mão aberta não abre o menu.

O alfinete na barra da janela a mantém no espaço. Solta, ela acompanha o usuário. Andar em volta de uma janela
fixa exige 6DOF; em 3DOF ela fica fixa só na direção.

Com um controle Bluetooth, a mão mira e o gatilho ou A clica. O botão de ombro segura a janela.

## Estabilidade

- **Ossos de tamanho fixo.** As primeiras 30 fotos medem os ossos de quem usa. Depois, cada osso é puxado a meio caminho da média. A ideia e a força de 0,5 vêm de um [estudo de 2026 com MediaPipe](https://doi.org/10.3390/s26123730), em que a variação dos ossos caiu de 2,07 para 1,20 mm. Ele usava câmera de profundidade; aqui o ganho ainda não foi medido com pessoas.
- **A palma manda na distância.** Ela é rígida, então dobrar os dedos não empurra a mão para a frente.
- **Saltos recusados.** Uma posição a mais de 5 m/s da prevista é ignorada, por no máximo duas fotos.
- **Foto de até 1/120 s.** Menos borrão em gestos rápidos. No escuro o teto sai sozinho.

## Reforço por cor

O modelo leva dezenas de milissegundos por resposta e não vê todas as fotos. `ColorTracker` mede todas, na fila da câmera:

1. Cada foto vira uma grade de 160 células de largura, com brilho e cor (Cb e Cr) lidos direto dos planos da câmera.
2. A cada resposta do MediaPipe, as células sob os ossos ensinam a cor da mão, e as de fora ensinam a do fundo. Nenhum tom de pele vem de fábrica, e uma luva também serve.
3. Nas fotos seguintes, o app procura o deslocamento em que as mesmas células têm o mesmo brilho e cor de mão, com fração de célula.
4. `HandTracker` soma esse deslocamento às articulações. O atraso do modelo é descontado, e a mão ganha posições novas a cada foto.

A cor mede só o movimento lateral. Dedos, giro e distância continuam vindo do MediaPipe. Sem uma resposta dele por 0,45 s, a mão é esquecida. Desligue em **Ajustes > Mãos > Reforço por cor** se o fundo tiver a cor da sua mão.

## Desempenho no iPhone

- **Um quadro por vez.** Enquanto o modelo trabalha, os novos são descartados. Fila só aumenta o atraso.
- **Reduza antes do modelo.** A imagem vai com 640 px de largura, pelo `VTPixelTransferSession`.
- **Sem mãos por 2 s,** a busca cai para 384 px a cada 0,12 s. Pode ser desligado nos Ajustes.
- **Câmera a 30 fps.** A 60 fps, na qualidade Ultra, o aparelho esquenta mais. A previsão do filtro cobre os quadros entre as fotos.
- **Pose da cabeça no instante da foto.** Sem ela, a mão escorrega quando a cabeça gira.
- **Nunca processe na thread principal.** A câmera e o modelo têm fila própria; a cena só lê o último resultado.
- **Calor reduz a GPU.** Se os quadros caírem, baixe a qualidade gráfica antes da resolução das mãos.
- Meça em um iPhone real, com o Instruments (Metal System Trace). O simulador não representa a GPU nem a câmera.

## Limites

- O modelo estima a profundidade pelo tamanho da mão. Por isso há o ajuste **Tamanho da mão**.
- Mãos sobrepostas ou fora da câmera somem depois de 0,35 s.
- O mundo real usa uma só câmera: a imagem é igual nos dois olhos e não tem profundidade.
- O Xcode 26.4 ou mais novo é necessário: o pacote do MediaPipe 1.5 usa um formato que os anteriores não leem.

## Privacidade

As imagens da câmera são processadas no iPhone. O manifesto de privacidade do próprio MediaPipe declara a coleta de
dados de desempenho e diagnóstico para análise. Declare isso na ficha de privacidade se publicar na App Store.

## Próximas ideias

1. **Menu no pulso:** virar a palma para o rosto mostra hora, bateria e atalhos presos à mão.
2. **Digitação com as duas mãos:** tocar as teclas com os indicadores, com palavras sugeridas.
3. **Espaços salvos:** guardar conjuntos de janelas, como Trabalho e Cinema, e voltar a eles com um gesto.
4. **Mãos na frente das janelas:** no mundo real, recortar a mão da câmera para ela cobrir os painéis.
5. **Gestos do usuário:** gravar uma pose e ligá-la a uma ação, comparando as 21 articulações.
