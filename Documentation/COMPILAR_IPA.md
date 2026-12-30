# Compilar e instalar

Compilar um app iOS exige macOS com Xcode. No Windows, use um Mac remoto ou o CI abaixo.

## Opção A: GitHub Actions (sem Mac)

1. Crie um repositório no GitHub. O conteúdo desta pasta deve ficar na raiz dele, incluindo `.github/`.
2. Envie os arquivos. O workflow `iOS` roda a cada push.
3. Na aba **Actions**, abra a execução e baixe o artefato `vr-box-os`. Ele contém:
   - `tela-inicial.png`: captura do app no simulador;
   - `Tests.xcresult`: resultado dos testes;
   - `VR-BOX-OS-NEON-WHITE-unsigned.ipa`: app para iPhone **sem assinatura**.

O iPhone não instala uma IPA sem assinatura. Ela serve para provar que o app compila.
Em repositórios privados, os minutos de macOS consomem mais da cota do GitHub.

## Opção B: Mac local ou remoto

```bash
brew install xcodegen
xcodegen generate
open VRBoxOS.xcodeproj
```

## Bundle Identifier

Em `project.yml`, troque `com.example.vrboxos` por um identificador seu, como `br.com.seunome.vrboxos`.
Troque também o dos testes e o `BUNDLE_ID` em `.github/workflows/ios.yml`. Rode `xcodegen generate` de novo.

## Assinatura

1. No Xcode, abra **Settings > Accounts** e entre com o seu Apple ID.
2. No alvo `VRBoxOS`, aba **Signing & Capabilities**, marque **Automatically manage signing** e escolha o seu Team.
3. Para manter a escolha ao regenerar o projeto, grave o Team ID em `DEVELOPMENT_TEAM`, no `project.yml`.

| Conta | Uso |
|---|---|
| Apple ID gratuito | Instala pelo Xcode no seu iPhone. O app expira em 7 dias |
| Apple Developer Program (paga) | Certificados de distribuição, TestFlight, IPA Ad Hoc e App Store |

Use somente certificados da sua própria conta. Certificados de terceiros podem ser revogados e expõem o aparelho.
Nunca envie `.p12`, `.mobileprovision` ou senhas ao repositório.

## Instalar no iPhone

1. Conecte o iPhone ao Mac e toque em **Confiar**.
2. Ative **Ajustes > Privacidade e Segurança > Modo de Desenvolvedor**.
3. No Xcode, selecione o iPhone e pressione **Run**.
4. Com conta gratuita, autorize o perfil em **Ajustes > Geral > VPN e Gerenciamento de Dispositivo**.

## Gerar a IPA assinada

1. Selecione **Any iOS Device** e use **Product > Archive**.
2. No Organizer, escolha **Distribute App** e o método (TestFlight, Ad Hoc ou Development).
3. Exporte e renomeie o arquivo para `VR-BOX-OS-NEON-WHITE.ipa`.

A assinatura automática no CI será preparada na Etapa 7, com os certificados guardados em segredos do GitHub.
