# Instala o driver do VR BOX OS no SteamVR deste PC.
# -Desinstalar remove. -SoVRBoxOS desliga outros drivers externos de headset, com cópia de segurança.
param([switch]$Desinstalar, [switch]$SoVRBoxOS)
$ErrorActionPreference = 'Stop'
$origem = Join-Path $PSScriptRoot 'vrboxos'
$base = Join-Path $env:LOCALAPPDATA 'VRBoxOS'
$destino = Join-Path $base 'vrboxos'
$caminhos = Join-Path $env:LOCALAPPDATA 'openvr\openvrpaths.vrpath'

if (-not (Test-Path $caminhos)) { throw 'SteamVR não encontrado. Instale o SteamVR pela Steam e abra uma vez.' }
if (Get-Process vrserver, vrmonitor -ErrorAction SilentlyContinue) { throw 'Feche o SteamVR e rode de novo.' }
$openvr = Get-Content $caminhos -Raw | ConvertFrom-Json
$steamvr = $openvr.runtime | Where-Object { Test-Path (Join-Path $_ 'bin\win64\vrpathreg.exe') } | Select-Object -First 1
if (-not $steamvr) { throw 'A pasta do SteamVR não foi encontrada.' }
$registro = Join-Path $steamvr 'bin\win64\vrpathreg.exe'
$servidor = Join-Path $steamvr 'bin\win64\vrserver.exe'

if ($Desinstalar) {
    & $registro removedriver $destino
    if (Test-Path $destino) { Remove-Item $destino -Recurse -Force }
    Write-Host 'Driver removido.'
    return
}
if (-not (Test-Path (Join-Path $origem 'bin\win64\driver_vrboxos.dll'))) { throw 'Falta driver_vrboxos.dll. Baixe o pacote completo.' }

New-Item -ItemType Directory -Force $base | Out-Null
if (Test-Path $destino) { Remove-Item $destino -Recurse -Force }
Copy-Item $origem $destino -Recurse
& $registro adddriver $destino

$ajustes = Join-Path (Split-Path (Split-Path (Split-Path $steamvr))) 'config\steamvr.vrsettings'
$outros = @($openvr.external_drivers | Where-Object { $_ -and $_ -ne $destino -and (Test-Path (Join-Path $_ 'driver.vrdrivermanifest')) } |
    ForEach-Object { (Get-Content (Join-Path $_ 'driver.vrdrivermanifest') -Raw | ConvertFrom-Json).name })
if ($outros -and $SoVRBoxOS -and (Test-Path $ajustes)) {
    Copy-Item $ajustes "$ajustes.antes-vrboxos" -Force
    $dados = Get-Content $ajustes -Raw | ConvertFrom-Json
    foreach ($nome in $outros) {
        $secao = "driver_$nome"
        if (-not $dados.$secao) { $dados | Add-Member $secao ([pscustomobject]@{}) }
        $dados.$secao | Add-Member enable $false -Force
    }
    [IO.File]::WriteAllText($ajustes, ($dados | ConvertTo-Json -Depth 20))
    Write-Host "Desligados: $($outros -join ', '). Cópia em $ajustes.antes-vrboxos"
} elseif ($outros) {
    Write-Host "Aviso: há outro driver de headset ligado ($($outros -join ', ')). Se os controles se misturarem, rode com -SoVRBoxOS."
}

# O Windows só deixa o iPhone entrar com uma regra: apenas esta porta, apenas a rede local.
if (-not (Get-NetFirewallRule -DisplayName 'VR BOX OS (SteamVR)' -ErrorAction SilentlyContinue)) {
    Write-Host 'O Windows vai pedir permissão para liberar a conexão do iPhone na rede local.'
    $regra = "New-NetFirewallRule -DisplayName 'VR BOX OS (SteamVR)' -Direction Inbound -Program '$servidor' -Protocol TCP -LocalPort 9460 -RemoteAddress LocalSubnet -Action Allow"
    $codificada = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($regra))
    try { Start-Process powershell -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList '-NoProfile', '-EncodedCommand', $codificada }
    catch { Write-Host 'Sem a permissão, o iPhone pode não conseguir conectar.' }
}

$arquivo = Join-Path $base 'codigo.txt'
if (-not (Test-Path $arquivo) -or (Get-Content $arquivo -Raw) -notmatch '^\d{8}$') {
    $gerador = [Security.Cryptography.RandomNumberGenerator]::Create()
    $bytes = New-Object byte[] 8
    $gerador.GetBytes($bytes)
    [IO.File]::WriteAllText($arquivo, ('{0:D8}' -f ([BitConverter]::ToUInt64($bytes, 0) % 100000000)))
}
$enderecos = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway } | ForEach-Object { $_.IPv4Address.IPAddress }
Write-Host ''
Write-Host 'Pronto. No iPhone, abra Roblox > Jogar em VR pelo PC e digite:'
Write-Host "  Endereço: $($enderecos -join ' ou ')"
Write-Host "  Código:   $(Get-Content $arquivo -Raw)"
