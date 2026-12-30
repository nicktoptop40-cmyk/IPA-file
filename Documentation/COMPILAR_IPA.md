# Baixar, assinar e instalar

O iPhone só abre apps assinados. O GitHub compila o app; a assinatura sai da **sua** conta Apple.
Nunca use certificados de terceiros nem envie `.p12`, `.mobileprovision` ou senhas ao repositório.

## Baixar o app sem assinatura

1. Abra a aba **Actions** do repositório e entre na execução mais recente do workflow **iOS** com sinal verde.
2. Em **Artifacts**, no fim da página, baixe `vr-box-os` (é preciso estar conectado ao GitHub).
3. Dentro do arquivo está `VR-BOX-OS-NEON-WHITE-unsigned.ipa`.

As capturas das telas ficam no branch `telas`.

## Opção 1: conta Apple gratuita, pelo Windows

Programas como o [AltStore](https://altstore.io) assinam uma IPA com o seu próprio Apple ID e a instalam por cabo.
São programas independentes, sem vínculo com a Apple nem com este projeto, e pedem o login do seu Apple ID.

1. Instale o programa seguindo o site oficial dele e conecte o iPhone.
2. Ative **Ajustes > Privacidade e Segurança > Modo de Desenvolvedor** no iPhone.
3. Escolha `VR-BOX-OS-NEON-WHITE-unsigned.ipa`.

Com conta gratuita o app vale por 7 dias e precisa ser renovado.

## Opção 2: conta Apple gratuita, com um Mac

```bash
brew install xcodegen
xcodegen generate
open VRBoxOS.xcodeproj
```

Em **Signing & Capabilities**, marque **Automatically manage signing**, escolha o seu Team e pressione **Run**
com o iPhone conectado. Se o identificador `com.vrboxos.neonwhite` já estiver em uso, troque-o em `project.yml`.

## Opção 3: Apple Developer Program (paga), pelo GitHub

O workflow **IPA assinada** gera `VR-BOX-OS-NEON-WHITE.ipa`.

1. No portal da Apple, crie um certificado, registre o iPhone e baixe um perfil de provisionamento.
2. No GitHub, abra **Settings > Secrets and variables > Actions** e cadastre:

| Segredo | Conteúdo |
|---|---|
| `CERTIFICADO_P12` | Certificado `.p12` em base64 |
| `CERTIFICADO_SENHA` | Senha do `.p12` |
| `PERFIL` | Arquivo `.mobileprovision` em base64 |

3. Em **Actions > IPA assinada**, clique em **Run workflow**.

Para converter um arquivo em base64 no PowerShell, já copiando o resultado:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\caminho\arquivo.p12")) | Set-Clipboard
```

Em repositório público, qualquer pessoa conectada ao GitHub pode baixar o artefato, e o perfil dentro da IPA
contém o nome da equipe e os aparelhos registrados. Torne o repositório privado antes de usar esta opção.
Este workflow ainda não foi executado com um certificado real.
