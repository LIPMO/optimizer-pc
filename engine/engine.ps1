#Requires -Version 5.1
<#
    GPU Turbo - moteur d'optimisation (Windows 10/11 + GPU NVIDIA)

    Appelé par l'application Electron. Chaque ligne écrite sur la sortie standard
    est un objet JSON :  {"type":"log"|"result"|"error", ...}

    Actions :
      Status                         -> état du système, des GPU et des optimisations
      Apply  -Preset HautePerf|FullPerf -Tweaks id1,id2,...  [-NoRestorePoint]
      Restore                        -> annule tout ce qui a été appliqué (sauvegarde)
      AppGpuList / AppGpuSet -Exe chemin.exe -Pref 0|1|2
      DownloadNpi                    -> télécharge NVIDIA Profile Inspector (open source)
      RestorePoint                   -> crée un point de restauration système

    Toutes les valeurs d'origine sont sauvegardées dans
    %ProgramData%\GPUTurbo\backup.json avant toute modification.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Status', 'Apply', 'Restore', 'AppGpuList', 'AppGpuSet', 'DownloadNpi', 'RestorePoint')]
    [string]$Action,

    [ValidateSet('HautePerf', 'FullPerf')]
    [string]$Preset = 'HautePerf',

    [string]$Tweaks = '',

    [string]$Exe = '',

    [ValidateSet('0', '1', '2')]
    [string]$Pref = '2',

    [string]$ToolsDir = '',

    [switch]$NoRestorePoint
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }

# --------------------------------------------------------------------------------------
#  Constantes
# --------------------------------------------------------------------------------------
$Script:AppName    = 'GPU Turbo'
$Script:DataDir    = Join-Path $env:ProgramData 'GPUTurbo'
$Script:BackupFile = Join-Path $Script:DataDir 'backup.json'
$Script:LogFile    = Join-Path $Script:DataDir 'gpu-turbo.log'
if (-not $ToolsDir) { $ToolsDir = Join-Path $Script:DataDir 'tools' }

$Script:GuidRx = '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})'

$Script:SCHEME_BALANCED = '381b4222-f694-41f0-9685-ff5bb260df2e'
$Script:SCHEME_HIGH     = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
$Script:SCHEME_ULTIMATE = 'e9a42b02-d5df-448d-aa00-03f14749eb61'
$Script:OVERLAY_BEST    = 'ded574b5-45a0-4f42-8737-46345c09c238'
$Script:OVERLAY_NONE    = '00000000-0000-0000-0000-000000000000'

# Sous-groupes / paramètres powercfg
$Script:PW = @{
    PCIE_SUB    = '501a4d13-42af-4429-9fd1-a8218c268e20'
    ASPM        = 'ee12f906-d277-404b-b6da-e5fa1a576df5'
    USB_SUB     = '2a737441-1930-4402-8d77-b2bebba308a3'
    USB_SUSPEND = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
    CPU_SUB     = '54533251-82be-4824-96c1-47b60b740d00'
    CPU_MIN     = '893dee8e-2bef-41e0-89c6-b55d0929964c'
    CPU_PARKING = '0cc5b647-c1df-4637-891a-dec35c318583'
    DISK_SUB    = '0012ee47-9041-4b5d-9b77-535fba8b1442'
    DISK_IDLE   = '6738e2c4-e8a5-4a42-b16a-e040e769756e'
}

# Clés de registre
$Script:REG = @{
    GraphicsDrivers = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
    GameBar         = 'HKCU:\Software\Microsoft\GameBar'
    GameConfig      = 'HKCU:\System\GameConfigStore'
    GameDVR         = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'
    GameDVRPolicy   = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR'
    GpuPrefs        = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
    SysProfile      = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
    GamesTask       = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games'
    PriorityCtl     = 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl'
    Power           = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power'
    SystemRestore   = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
}

# Identifiants des réglages du pilote NVIDIA (base de profils DRS, valeurs décimales)
# Source : NvApiDriverSettings.h / CustomSettingNames.xml de NVIDIA Profile Inspector.
$Script:DRS = @{
    PowerMode      = @{ Id = 274197361;  Name = 'Power management mode';                       Default = 5 }  # 0x1057EB71
    TexQuality     = @{ Id = 13510289;   Name = 'Texture filtering - Quality';                 Default = 0 }  # 0x00CE2691
    TrilinearOpt   = @{ Id = 3066610;    Name = 'Texture filtering - Trilinear optimization';  Default = 0 }  # 0x002ECAF2
    AnisoOpt       = @{ Id = 15151633;   Name = 'Texture filtering - Anisotropic sample opt';  Default = 0 }  # 0x00E73211
    ThreadedOpt    = @{ Id = 549528094;  Name = 'Threaded optimization';                       Default = 0 }  # 0x20C1221E
    PreRender      = @{ Id = 8102046;    Name = 'Maximum pre-rendered frames';                 Default = 0 }  # 0x007BA09E
    UllCpl         = @{ Id = 390467;     Name = 'Ultra Low Latency - CPL State';               Default = 0 }  # 0x0005F543
    UllEnabled     = @{ Id = 277041152;  Name = 'Ultra Low Latency - Enabled';                 Default = 0 }  # 0x10835000
    ShaderCache    = @{ Id = 11306135;   Name = 'Shader Cache - Cache Size (MB)';              Default = 4096 } # 0x00AC8497
    RefreshRate    = @{ Id = 6600001;    Name = 'Preferred refresh rate';                      Default = 0 }  # 0x0064B541
    CudaP2         = @{ Id = 1343646814; Name = 'CUDA - Force P2 State';                       Default = 1 }  # 0x50166C5E
}

$Script:NpiUrl = 'https://github.com/Orbmu2k/nvidiaProfileInspector/releases/latest/download/nvidiaProfileInspector.zip'

$Script:AllTweaks = @(
    'power_plan', 'power_pcie', 'power_usb', 'power_cpu',
    'hags', 'gamemode', 'gamedvr', 'windowed_opt', 'mmcss', 'network_throttle', 'priority_sep',
    'nv_power', 'nv_latency', 'nv_texture', 'nv_threaded', 'nv_shadercache', 'nv_refresh', 'nv_cuda_p2',
    'nv_powerlimit', 'nv_telemetry'
)
$Script:PowerTweaks  = @('power_plan', 'power_pcie', 'power_usb', 'power_cpu')
$Script:DriverTweaks = @('nv_power', 'nv_latency', 'nv_texture', 'nv_threaded', 'nv_shadercache', 'nv_refresh', 'nv_cuda_p2')

$Script:PowerLimitTask = 'GPU Turbo - Power Limit'

# --------------------------------------------------------------------------------------
#  Sortie / journal
# --------------------------------------------------------------------------------------
function Send-Event([hashtable]$Data) {
    $json = $Data | ConvertTo-Json -Compress -Depth 10
    [Console]::Out.WriteLine($json)
    [Console]::Out.Flush()
}

function Write-Log([ValidateSet('info', 'ok', 'warn', 'err', 'step')][string]$Level, [string]$Message) {
    Send-Event @{ type = 'log'; level = $Level; msg = $Message }
    try {
        if (-not (Test-Path $Script:DataDir)) { New-Item -ItemType Directory -Path $Script:DataDir -Force | Out-Null }
        $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level.ToUpper(), $Message
        Add-Content -Path $Script:LogFile -Value $line -Encoding UTF8
    } catch { }
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-Admin {
    if (-not (Test-Admin)) { throw "Droits administrateur requis. Relancez GPU Turbo en tant qu'administrateur." }
}

# --------------------------------------------------------------------------------------
#  Sauvegarde (valeurs d'origine)
# --------------------------------------------------------------------------------------
function New-EmptyBackup {
    return [ordered]@{
        Version         = 1
        CreatedAt       = (Get-Date).ToString('o')
        Preset          = $null
        AppliedAt       = $null
        AppliedTweaks   = New-Object System.Collections.ArrayList
        Registry        = New-Object System.Collections.ArrayList
        OriginalScheme  = $null
        CreatedSchemes  = New-Object System.Collections.ArrayList
        OverlayChanged  = $false
        PowerLimits     = New-Object System.Collections.ArrayList
        PowerLimitTask  = $false
        Services        = New-Object System.Collections.ArrayList
        DriverSettings  = New-Object System.Collections.ArrayList
    }
}

function ConvertTo-List($Items) {
    $list = New-Object System.Collections.ArrayList
    if ($null -ne $Items) { foreach ($i in @($Items)) { [void]$list.Add($i) } }
    return $list
}

function Read-Backup {
    $b = New-EmptyBackup
    if (Test-Path $Script:BackupFile) {
        $j = Get-Content -Path $Script:BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($k in @('Version', 'CreatedAt', 'Preset', 'AppliedAt', 'OriginalScheme', 'OverlayChanged', 'PowerLimitTask')) {
            if ($j.PSObject.Properties.Name -contains $k) { $b[$k] = $j.$k }
        }
        foreach ($k in @('AppliedTweaks', 'Registry', 'CreatedSchemes', 'PowerLimits', 'Services', 'DriverSettings')) {
            if ($j.PSObject.Properties.Name -contains $k) { $b[$k] = ConvertTo-List $j.$k }
        }
    }
    return $b
}

function Save-Backup($Backup) {
    if (-not (Test-Path $Script:DataDir)) { New-Item -ItemType Directory -Path $Script:DataDir -Force | Out-Null }
    $Backup | ConvertTo-Json -Depth 10 | Set-Content -Path $Script:BackupFile -Encoding UTF8
}

# --------------------------------------------------------------------------------------
#  Registre
# --------------------------------------------------------------------------------------
function Get-RegValue([string]$Path, [string]$Name) {
    try {
        if (-not (Test-Path $Path)) { return $null }
        $item = Get-Item -Path $Path
        if ($item.GetValueNames() -notcontains $Name) { return $null }
        return $item.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
    } catch { return $null }
}

function Save-RegOriginal($Backup, [string]$Path, [string]$Name) {
    $key = "$Path|$Name"
    foreach ($e in $Backup.Registry) { if ($e.Key -eq $key) { return } }   # garder la toute première valeur
    $entry = [ordered]@{ Key = $key; Path = $Path; Name = $Name; Existed = $false; Kind = $null; Value = $null }
    if (Test-Path $Path) {
        $item = Get-Item -Path $Path
        if ($item.GetValueNames() -contains $Name) {
            $entry.Existed = $true
            $entry.Kind = $item.GetValueKind($Name).ToString()
            $entry.Value = $item.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
        }
    }
    [void]$Backup.Registry.Add([pscustomobject]$entry)
}

function Set-Reg($Backup, [string]$Path, [string]$Name, $Value, [ValidateSet('DWord', 'String')][string]$Type = 'DWord') {
    Save-RegOriginal $Backup $Path $Name
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
}

# Modifie une clé "k=v;k2=v2;" (format DirectXUserGlobalSettings)
function Set-KvString([string]$Current, [string]$Key, [string]$Val) {
    $pairs = [ordered]@{}
    if ($Current) {
        foreach ($p in ($Current -split ';')) {
            if ($p -match '^\s*([^=]+)=(.*)$') { $pairs[$Matches[1].Trim()] = $Matches[2].Trim() }
        }
    }
    $pairs[$Key] = $Val
    return (($pairs.Keys | ForEach-Object { '{0}={1}' -f $_, $pairs[$_] }) -join ';') + ';'
}

# --------------------------------------------------------------------------------------
#  Alimentation
# --------------------------------------------------------------------------------------
function Get-ActiveScheme {
    $o = (powercfg /getactivescheme 2>&1) | Out-String
    if ($o -match $Script:GuidRx) { return $Matches[1].ToLower() }
    return $null
}

function Get-SchemeList {
    $o = (powercfg /list 2>&1) | Out-String
    $list = @()
    foreach ($line in ($o -split "`r?`n")) {
        if ($line -match "$($Script:GuidRx)\s+\((.+)\)") {
            $list += [pscustomobject]@{ Guid = $Matches[1].ToLower(); Name = $Matches[2]; Active = $line.TrimEnd().EndsWith('*') }
        }
    }
    return $list
}

# Valeur AC actuelle d'un paramètre (les 2 dernières valeurs 0x... de la sortie sont AC puis DC)
function Get-PowerAcValue([string]$Scheme, [string]$Sub, [string]$Setting) {
    $o = (powercfg /query $Scheme $Sub $Setting 2>&1) | Out-String
    $m = [regex]::Matches($o, ':\s*0x([0-9a-fA-F]{8})')
    if ($m.Count -lt 2) { return $null }
    return [Convert]::ToInt32($m[$m.Count - 2].Groups[1].Value, 16)
}

function Set-PowerAc([string]$Scheme, [string]$Sub, [string]$Setting, [int]$Value) {
    $null = powercfg /setacvalueindex $Scheme $Sub $Setting $Value 2>&1
    return ($LASTEXITCODE -eq 0)
}

function Test-ModernStandby {
    return ((Get-RegValue $Script:REG.Power 'CsEnabled') -eq 1)
}

function New-DuplicateScheme([string]$Base, [string]$Name) {
    $o = (powercfg -duplicatescheme $Base 2>&1) | Out-String
    if ($LASTEXITCODE -ne 0 -or $o -notmatch $Script:GuidRx) { return $null }
    $g = $Matches[1].ToLower()
    $null = powercfg -changename $g $Name "Créé par GPU Turbo - supprimé par Restaurer" 2>&1
    return $g
}

function Invoke-PowerTweaks($Backup, [string[]]$Selected, [string]$Preset) {
    $active = Get-ActiveScheme
    $createdIds = @($Backup.CreatedSchemes | ForEach-Object { "$_".ToLower() })
    if (-not $Backup.OriginalScheme) {
        if ($active -and ($createdIds -notcontains $active)) { $Backup.OriginalScheme = $active }
        else { $Backup.OriginalScheme = $Script:SCHEME_BALANCED }
    }

    $modern = Test-ModernStandby
    $base = $Backup.OriginalScheme
    $label = "GPU Turbo - $Preset"

    if ($Selected -contains 'power_plan') {
        if ($modern) {
            Write-Log info "PC en veille moderne (S0) : les plans Performances élevées/optimales ne sont pas disponibles, utilisation du curseur « Meilleures performances »."
        } elseif ($Preset -eq 'FullPerf') {
            $base = $Script:SCHEME_ULTIMATE
        } else {
            $base = $Script:SCHEME_HIGH
        }
    }

    $g = New-DuplicateScheme $base $label
    if (-not $g -and $base -eq $Script:SCHEME_ULTIMATE) {
        Write-Log warn "Plan « Performances optimales » indisponible, repli sur « Performances élevées »."
        $g = New-DuplicateScheme $Script:SCHEME_HIGH $label
    }
    if (-not $g) {
        Write-Log warn "Plan de base indisponible, copie du plan d'origine."
        $g = New-DuplicateScheme $Backup.OriginalScheme $label
    }
    if (-not $g) { throw "Impossible de créer le plan d'alimentation (powercfg -duplicatescheme a échoué)." }
    [void]$Backup.CreatedSchemes.Add($g)

    if ($Selected -contains 'power_pcie') {
        if (Set-PowerAc $g $Script:PW.PCIE_SUB $Script:PW.ASPM 0) { Write-Log ok 'PCI Express : gestion d''alimentation (ASPM) désactivée' }
        else { Write-Log warn 'ASPM : paramètre non disponible sur ce système' }
    }
    if ($Selected -contains 'power_usb') {
        if (Set-PowerAc $g $Script:PW.USB_SUB $Script:PW.USB_SUSPEND 0) { Write-Log ok 'USB : suspension sélective désactivée' }
        else { Write-Log warn 'Suspension USB : paramètre non disponible' }
    }
    if ($Selected -contains 'power_cpu') {
        $a = Set-PowerAc $g $Script:PW.CPU_SUB $Script:PW.CPU_MIN 100
        $b = Set-PowerAc $g $Script:PW.CPU_SUB $Script:PW.CPU_PARKING 100
        $c = Set-PowerAc $g $Script:PW.DISK_SUB $Script:PW.DISK_IDLE 0
        if ($a) { Write-Log ok 'Processeur : état minimal à 100 %' }
        if ($b) { Write-Log ok 'Processeur : parcage des cœurs désactivé' } else { Write-Log info 'Parcage des cœurs : paramètre masqué sur ce système (ignoré)' }
        if ($c) { Write-Log ok 'Disques : mise en veille désactivée' }
    }

    $null = powercfg /setactive $g 2>&1
    if ($LASTEXITCODE -ne 0) { throw "powercfg /setactive a échoué pour $g" }
    Write-Log ok "Plan d'alimentation actif : $label"

    if ($modern -and ($Selected -contains 'power_plan')) {
        $null = powercfg /overlaysetactive $Script:OVERLAY_BEST 2>&1
        if ($LASTEXITCODE -eq 0) { $Backup.OverlayChanged = $true; Write-Log ok 'Mode d''alimentation : Meilleures performances' }
    }

    # Supprime les anciens plans créés par GPU Turbo (ex. passage Haute -> Full)
    $keep = New-Object System.Collections.ArrayList
    foreach ($old in @($Backup.CreatedSchemes)) {
        $old = "$old".ToLower()
        if ($old -eq $g) { [void]$keep.Add($old); continue }
        $null = powercfg -delete $old 2>&1
    }
    $Backup.CreatedSchemes = $keep
}

# --------------------------------------------------------------------------------------
#  GPU / nvidia-smi
# --------------------------------------------------------------------------------------
function Get-NvSmi {
    $candidates = @(
        (Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'),
        (Join-Path $env:ProgramFiles 'NVIDIA Corporation\NVSMI\nvidia-smi.exe')
    )
    foreach ($c in $candidates) { if (Test-Path $c) { return $c } }
    $cmd = Get-Command nvidia-smi -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function ConvertTo-Num([string]$s) {
    $d = 0.0
    if ([double]::TryParse($s, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $d }
    return $null
}

function Get-Gpus {
    $gpus = @()
    $smi = Get-NvSmi
    if ($smi) {
        $fields = 'index,name,driver_version,memory.total,power.limit,power.default_limit,power.max_limit,clocks.max.gr,clocks.max.mem,pcie.link.gen.max,pcie.link.width.max,vbios_version'
        $out = & $smi "--query-gpu=$fields" '--format=csv,noheader,nounits' 2>$null
        if ($LASTEXITCODE -eq 0) {
            foreach ($line in @($out)) {
                $v = $line -split ',\s*'
                if ($v.Count -lt 12) { continue }
                $gpus += [ordered]@{
                    index        = [int]$v[0]
                    name         = $v[1]
                    driver       = $v[2]
                    memTotalMiB  = ConvertTo-Num $v[3]
                    powerLimit   = ConvertTo-Num $v[4]
                    powerDefault = ConvertTo-Num $v[5]
                    powerMax     = ConvertTo-Num $v[6]
                    maxClockGr   = ConvertTo-Num $v[7]
                    maxClockMem  = ConvertTo-Num $v[8]
                    pcieGenMax   = $v[9]
                    pcieWidthMax = $v[10]
                    vbios        = $v[11]
                    source       = 'nvidia-smi'
                }
            }
        }
    }
    if ($gpus.Count -eq 0) {
        try {
            $i = 0
            foreach ($vc in (Get-CimInstance Win32_VideoController | Where-Object { $_.Name -like '*NVIDIA*' })) {
                $gpus += [ordered]@{ index = $i; name = $vc.Name; driver = $vc.DriverVersion; source = 'wmi' }
                $i++
            }
        } catch { }
    }
    return , $gpus
}

# --------------------------------------------------------------------------------------
#  NVIDIA Profile Inspector (réglages du pilote)
# --------------------------------------------------------------------------------------
function Get-Npi {
    if (Test-Path $ToolsDir) {
        $f = Get-ChildItem -Path $ToolsDir -Filter 'nvidiaProfileInspector.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($f) { return $f.FullName }
    }
    return $null
}

function Install-Npi {
    $existing = Get-Npi
    if ($existing) { return $existing }
    Write-Log step 'Téléchargement de NVIDIA Profile Inspector (GitHub, open source)…'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    if (-not (Test-Path $ToolsDir)) { New-Item -ItemType Directory -Path $ToolsDir -Force | Out-Null }
    $zip = Join-Path $ToolsDir 'nvidiaProfileInspector.zip'
    $dest = Join-Path $ToolsDir 'nvidiaProfileInspector'
    Invoke-WebRequest -Uri $Script:NpiUrl -OutFile $zip -UseBasicParsing
    if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
    Expand-Archive -Path $zip -DestinationPath $dest -Force
    Remove-Item $zip -Force
    Get-ChildItem $dest -Recurse | Unblock-File -ErrorAction SilentlyContinue
    $exe = Get-Npi
    if (-not $exe) { throw 'nvidiaProfileInspector.exe introuvable après extraction.' }
    Write-Log ok "Profile Inspector installé : $exe"
    return $exe
}

function Escape-Xml([string]$s) { return [Security.SecurityElement]::Escape($s) }

# $Settings : liste d'objets @{ Id; Value; Name }. ProfileName vide = profil global actif.
function Invoke-DriverImport([object[]]$Settings) {
    $npi = Install-Npi
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<?xml version="1.0" encoding="utf-8"?>')
    [void]$sb.AppendLine('<ArrayOfProfile xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">')
    [void]$sb.AppendLine('  <Profile>')
    [void]$sb.AppendLine('    <ProfileName></ProfileName>')
    [void]$sb.AppendLine('    <Executeables />')
    [void]$sb.AppendLine('    <Settings>')
    foreach ($s in $Settings) {
        [void]$sb.AppendLine('      <ProfileSetting>')
        [void]$sb.AppendLine(('        <SettingNameInfo>{0}</SettingNameInfo>' -f (Escape-Xml $s.Name)))
        [void]$sb.AppendLine(('        <SettingID>{0}</SettingID>' -f [uint32]$s.Id))
        [void]$sb.AppendLine(('        <SettingValue>{0}</SettingValue>' -f [uint32]$s.Value))
        [void]$sb.AppendLine('        <ValueType>Dword</ValueType>')
        [void]$sb.AppendLine('      </ProfileSetting>')
    }
    [void]$sb.AppendLine('    </Settings>')
    [void]$sb.AppendLine('  </Profile>')
    [void]$sb.AppendLine('</ArrayOfProfile>')

    if (-not (Test-Path $Script:DataDir)) { New-Item -ItemType Directory -Path $Script:DataDir -Force | Out-Null }
    $nip = Join-Path $Script:DataDir ('driver-{0}.nip' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    [IO.File]::WriteAllText($nip, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))

    # -mergeImport : ne modifie QUE les réglages listés (sans -mergeImport, le mode silencieux remplace le profil)
    $p = Start-Process -FilePath $npi -ArgumentList @('-silentImport', '-mergeImport', ('"{0}"' -f $nip)) -PassThru -WindowStyle Hidden
    if (-not $p.WaitForExit(45000)) {
        Write-Log warn 'Profile Inspector ne s''est pas fermé dans les temps (fermez sa fenêtre si elle est ouverte).'
    } elseif ($p.ExitCode -ne 0) {
        throw "Profile Inspector a renvoyé le code $($p.ExitCode)."
    }
}

function Get-DriverSettings([string]$Tweak, [string]$Preset) {
    $full = ($Preset -eq 'FullPerf')
    $D = $Script:DRS
    switch ($Tweak) {
        'nv_power' {
            $v = 5; if ($full) { $v = 1 }   # 5 = Normal (optimal), 1 = Préférer les performances maximales
            return @(@{ Key = 'PowerMode'; Value = $v })
        }
        'nv_latency' {
            if ($full) { return @(@{ Key = 'UllCpl'; Value = 2 }, @{ Key = 'UllEnabled'; Value = 1 }, @{ Key = 'PreRender'; Value = 1 }) }
            return @(@{ Key = 'UllCpl'; Value = 1 }, @{ Key = 'UllEnabled'; Value = 0 }, @{ Key = 'PreRender'; Value = 1 })
        }
        'nv_texture' {
            if ($full) { return @(@{ Key = 'TexQuality'; Value = 20 }, @{ Key = 'TrilinearOpt'; Value = 1 }, @{ Key = 'AnisoOpt'; Value = 1 }) }
            return @(@{ Key = 'TexQuality'; Value = 0 }, @{ Key = 'TrilinearOpt'; Value = 1 }, @{ Key = 'AnisoOpt'; Value = 0 })
        }
        'nv_threaded' {
            $v = 0; if ($full) { $v = 1 }
            return @(@{ Key = 'ThreadedOpt'; Value = $v })
        }
        'nv_shadercache' {
            $v = 10240; if ($full) { $v = 102400 }   # 10 Go / 100 Go
            return @(@{ Key = 'ShaderCache'; Value = $v })
        }
        'nv_refresh' { return @(@{ Key = 'RefreshRate'; Value = 1 }) }
        'nv_cuda_p2' { return @(@{ Key = 'CudaP2'; Value = 0 }) }
    }
    return @()
}

# --------------------------------------------------------------------------------------
#  Réglages Windows
# --------------------------------------------------------------------------------------
function Invoke-WindowsTweak($Backup, [string]$Tweak, [string]$Preset) {
    $R = $Script:REG
    switch ($Tweak) {
        'hags' {
            Set-Reg $Backup $R.GraphicsDrivers 'HwSchMode' 2
            Write-Log ok 'Planification GPU à accélération matérielle (HAGS) activée (redémarrage requis)'
        }
        'gamemode' {
            Set-Reg $Backup $R.GameBar 'AutoGameModeEnabled' 1
            Set-Reg $Backup $R.GameBar 'AllowAutoGameMode' 1
            Write-Log ok 'Mode Jeu Windows activé'
        }
        'gamedvr' {
            Set-Reg $Backup $R.GameConfig 'GameDVR_Enabled' 0
            Set-Reg $Backup $R.GameDVR 'AppCaptureEnabled' 0
            Write-Log ok 'Enregistrement en arrière-plan (Game DVR) désactivé'
        }
        'windowed_opt' {
            $cur = Get-RegValue $R.GpuPrefs 'DirectXUserGlobalSettings'
            $new = Set-KvString $cur 'SwapEffectUpgradeEnable' '1'
            Set-Reg $Backup $R.GpuPrefs 'DirectXUserGlobalSettings' $new 'String'
            Write-Log ok 'Optimisations pour les jeux en mode fenêtré activées'
        }
        'mmcss' {
            Set-Reg $Backup $R.SysProfile 'SystemResponsiveness' 10
            Set-Reg $Backup $R.GamesTask 'GPU Priority' 8
            Set-Reg $Backup $R.GamesTask 'Priority' 6
            Set-Reg $Backup $R.GamesTask 'Scheduling Category' 'High' 'String'
            Set-Reg $Backup $R.GamesTask 'SFIO Priority' 'High' 'String'
            Write-Log ok 'Planificateur multimédia (MMCSS) : priorité élevée pour les jeux'
        }
        'network_throttle' {
            Set-Reg $Backup $R.SysProfile 'NetworkThrottlingIndex' ([int32]-1)   # 0xFFFFFFFF
            Write-Log ok 'Limitation réseau multimédia désactivée'
        }
        'priority_sep' {
            Set-Reg $Backup $R.PriorityCtl 'Win32PrioritySeparation' 0x26
            Write-Log ok 'Priorité au programme au premier plan renforcée (0x26)'
        }
        'nv_powerlimit' { Invoke-PowerLimit $Backup }
        'nv_telemetry' { Invoke-Telemetry $Backup }
    }
}

function Invoke-PowerLimit($Backup) {
    $smi = Get-NvSmi
    if (-not $smi) { Write-Log warn 'nvidia-smi introuvable : limite de puissance non modifiée'; return }
    $actions = @()
    foreach ($g in (Get-Gpus)) {
        if ($null -eq $g.powerMax -or $null -eq $g.powerDefault) {
            Write-Log info "GPU $($g.index) : limite de puissance non pilotable (normal sur beaucoup de portables)"
            continue
        }
        $known = $false
        foreach ($e in $Backup.PowerLimits) { if ([int]$e.index -eq [int]$g.index) { $known = $true } }
        if (-not $known) { [void]$Backup.PowerLimits.Add([pscustomobject]@{ index = $g.index; watts = $g.powerDefault }) }

        if ($g.powerMax -le $g.powerDefault) {
            Write-Log info ("GPU {0} : limite déjà au maximum ({1} W)" -f $g.index, $g.powerMax)
            continue
        }
        $max = $g.powerMax.ToString([Globalization.CultureInfo]::InvariantCulture)
        $o = (& $smi -i $g.index -pl $max 2>&1) | Out-String
        if ($LASTEXITCODE -eq 0) {
            Write-Log ok ("GPU {0} : limite de puissance {1} W -> {2} W" -f $g.index, $g.powerDefault, $max)
            $actions += New-ScheduledTaskAction -Execute $smi -Argument ("-i {0} -pl {1}" -f $g.index, $max)
        } else {
            Write-Log warn ("GPU {0} : limite de puissance refusée par le pilote ({1})" -f $g.index, $o.Trim())
        }
    }
    if ($actions.Count -gt 0) {
        # La limite revient à la valeur par défaut au redémarrage : tâche planifiée pour la réappliquer.
        $trigger = New-ScheduledTaskTrigger -AtStartup
        $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
        Register-ScheduledTask -TaskName $Script:PowerLimitTask -Action $actions -Trigger $trigger -Principal $principal -Description 'Réapplique la limite de puissance maximale du GPU (GPU Turbo)' -Force | Out-Null
        $Backup.PowerLimitTask = $true
        Write-Log ok 'Tâche planifiée créée : limite de puissance réappliquée à chaque démarrage'
    }
}

function Invoke-Telemetry($Backup) {
    $svc = Get-Service -Name 'NvTelemetryContainer' -ErrorAction SilentlyContinue
    if (-not $svc) { Write-Log info 'Service de télémétrie NVIDIA absent (pilotes récents) : rien à faire'; return }
    $known = $false
    foreach ($e in $Backup.Services) { if ($e.Name -eq $svc.Name) { $known = $true } }
    if (-not $known) { [void]$Backup.Services.Add([pscustomobject]@{ Name = $svc.Name; StartType = $svc.StartType.ToString() }) }
    Stop-Service -Name $svc.Name -Force -ErrorAction SilentlyContinue
    Set-Service -Name $svc.Name -StartupType Disabled
    Write-Log ok 'Service de télémétrie NVIDIA désactivé'
}

# --------------------------------------------------------------------------------------
#  Point de restauration
# --------------------------------------------------------------------------------------
function New-RestorePoint {
    Write-Log step 'Création d''un point de restauration système…'
    $k = $Script:REG.SystemRestore
    $old = Get-RegValue $k 'SystemRestorePointCreationFrequency'
    try {
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction SilentlyContinue
        if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }
        New-ItemProperty -Path $k -Name 'SystemRestorePointCreationFrequency' -Value 0 -PropertyType DWord -Force | Out-Null
        Checkpoint-Computer -Description 'GPU Turbo - avant optimisation' -RestorePointType 'MODIFY_SETTINGS'
        Write-Log ok 'Point de restauration créé'
    } catch {
        Write-Log warn ("Point de restauration impossible ({0}). La sauvegarde interne de GPU Turbo reste active." -f $_.Exception.Message)
    } finally {
        try {
            if ($null -eq $old) { Remove-ItemProperty -Path $k -Name 'SystemRestorePointCreationFrequency' -ErrorAction SilentlyContinue }
            else { New-ItemProperty -Path $k -Name 'SystemRestorePointCreationFrequency' -Value $old -PropertyType DWord -Force | Out-Null }
        } catch { }
    }
}

# --------------------------------------------------------------------------------------
#  Actions
# --------------------------------------------------------------------------------------
function Get-TweakStates($Backup, $Gpus) {
    $R = $Script:REG
    $s = [ordered]@{}
    $s.hags = ((Get-RegValue $R.GraphicsDrivers 'HwSchMode') -eq 2)
    $s.gamemode = ((Get-RegValue $R.GameBar 'AutoGameModeEnabled') -ne 0)
    $s.gamedvr = (((Get-RegValue $R.GameConfig 'GameDVR_Enabled') -eq 0) -and ((Get-RegValue $R.GameDVR 'AppCaptureEnabled') -eq 0))
    $s.windowed_opt = ("$(Get-RegValue $R.GpuPrefs 'DirectXUserGlobalSettings')" -match 'SwapEffectUpgradeEnable=1')
    $s.mmcss = (((Get-RegValue $R.GamesTask 'Priority') -eq 6) -and ("$(Get-RegValue $R.GamesTask 'Scheduling Category')" -eq 'High'))
    $s.network_throttle = ((Get-RegValue $R.SysProfile 'NetworkThrottlingIndex') -eq -1)
    $s.priority_sep = ((Get-RegValue $R.PriorityCtl 'Win32PrioritySeparation') -eq 0x26)

    $active = Get-ActiveScheme
    $created = @($Backup.CreatedSchemes | ForEach-Object { "$_".ToLower() })
    $s.power_plan = ($created -contains $active) -or ($active -eq $Script:SCHEME_HIGH) -or ($active -eq $Script:SCHEME_ULTIMATE)
    if ($active) {
        $s.power_pcie = ((Get-PowerAcValue $active $Script:PW.PCIE_SUB $Script:PW.ASPM) -eq 0)
        $s.power_usb = ((Get-PowerAcValue $active $Script:PW.USB_SUB $Script:PW.USB_SUSPEND) -eq 0)
        $s.power_cpu = ((Get-PowerAcValue $active $Script:PW.CPU_SUB $Script:PW.CPU_MIN) -eq 100)
    }

    $pl = $null
    foreach ($g in $Gpus) {
        if ($null -ne $g.powerMax -and $null -ne $g.powerLimit) {
            $ok = ($g.powerLimit -ge ($g.powerMax - 0.5))
            if ($null -eq $pl) { $pl = $ok } else { $pl = $pl -and $ok }
        }
    }
    $s.nv_powerlimit = $pl

    $svc = Get-Service -Name 'NvTelemetryContainer' -ErrorAction SilentlyContinue
    if ($svc) { $s.nv_telemetry = ($svc.StartType.ToString() -eq 'Disabled') } else { $s.nv_telemetry = $null }

    # Réglages pilote : impossible à relire sans exporter la base DRS -> on se fie à la sauvegarde
    $applied = @($Backup.AppliedTweaks)
    foreach ($t in $Script:DriverTweaks) {
        if ($applied -contains $t) { $s[$t] = $true } else { $s[$t] = $null }
    }
    return $s
}

function Invoke-Status {
    $backup = Read-Backup
    $gpus = Get-Gpus
    $os = $null
    try {
        $ci = Get-CimInstance Win32_OperatingSystem
        $os = @{ caption = $ci.Caption; version = $ci.Version; build = $ci.BuildNumber }
    } catch { }
    $schemeName = $null
    $active = Get-ActiveScheme
    foreach ($sc in (Get-SchemeList)) { if ($sc.Guid -eq $active) { $schemeName = $sc.Name } }

    Send-Event @{
        type   = 'result'
        data   = [ordered]@{
            admin         = (Test-Admin)
            os            = $os
            gpus          = $gpus
            nvidiaSmi     = (Get-NvSmi)
            npi           = (Get-Npi)
            modernStandby = (Test-ModernStandby)
            scheme        = @{ guid = $active; name = $schemeName }
            tweaks        = (Get-TweakStates $backup $gpus)
            backup        = @{
                exists    = (Test-Path $Script:BackupFile)
                preset    = $backup.Preset
                appliedAt = $backup.AppliedAt
                tweaks    = @($backup.AppliedTweaks)
            }
            dataDir       = $Script:DataDir
        }
    }
}

function Invoke-Apply {
    Assert-Admin
    $selected = @($Tweaks -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    foreach ($t in $selected) {
        if ($Script:AllTweaks -notcontains $t) { throw "Optimisation inconnue : $t" }
    }
    if ($selected.Count -eq 0) { throw 'Aucune optimisation sélectionnée.' }

    $label = 'Haute Perf'; if ($Preset -eq 'FullPerf') { $label = 'Full Perf' }
    Write-Log step "Application du profil $label ($($selected.Count) optimisations)"

    if (-not $NoRestorePoint) { New-RestorePoint }

    $backup = Read-Backup
    $errors = 0

    # 1. Alimentation
    $power = @($selected | Where-Object { $Script:PowerTweaks -contains $_ })
    if ($power.Count -gt 0) {
        Write-Log step 'Alimentation'
        try { Invoke-PowerTweaks $backup $power $Preset } catch { $errors++; Write-Log err "Alimentation : $($_.Exception.Message)" }
        Save-Backup $backup
    }

    # 2. Windows + GPU (hors pilote)
    $win = @($selected | Where-Object { ($Script:PowerTweaks -notcontains $_) -and ($Script:DriverTweaks -notcontains $_) })
    if ($win.Count -gt 0) {
        Write-Log step 'Windows et GPU'
        foreach ($t in $win) {
            try { Invoke-WindowsTweak $backup $t $Preset } catch { $errors++; Write-Log err "${t} : $($_.Exception.Message)" }
            Save-Backup $backup
        }
    }

    # 3. Pilote NVIDIA (un seul import)
    $drv = @($selected | Where-Object { $Script:DriverTweaks -contains $_ })
    $driverOk = @()
    if ($drv.Count -gt 0) {
        Write-Log step 'Pilote NVIDIA (profil global)'
        $settings = @()
        foreach ($t in $drv) {
            foreach ($d in (Get-DriverSettings $t $Preset)) {
                $def = $Script:DRS[$d.Key]
                $settings += @{ Id = $def.Id; Value = $d.Value; Name = $def.Name }
                if (-not ($backup.DriverSettings -contains $d.Key)) { [void]$backup.DriverSettings.Add($d.Key) }
            }
        }
        try {
            Invoke-DriverImport $settings
            $driverOk = $drv
            Write-Log ok ("{0} réglages du pilote appliqués au profil global" -f $settings.Count)
        } catch {
            $errors++
            Write-Log err "Pilote NVIDIA : $($_.Exception.Message)"
        }
    }

    foreach ($t in $selected) {
        if (($Script:DriverTweaks -contains $t) -and ($driverOk -notcontains $t)) { continue }
        if (-not ($backup.AppliedTweaks -contains $t)) { [void]$backup.AppliedTweaks.Add($t) }
    }
    # Un réglage pilote d'un autre profil n'est plus actif s'il n'a pas été réappliqué : on garde la liste cumulée (Restaurer remet tout par défaut).
    $backup.Preset = $Preset
    $backup.AppliedAt = (Get-Date).ToString('o')
    Save-Backup $backup

    if ($errors -eq 0) { Write-Log ok "Profil $label appliqué avec succès." }
    else { Write-Log warn "Profil $label appliqué avec $errors erreur(s) (voir ci-dessus)." }

    Send-Event @{ type = 'result'; data = @{ errors = $errors; rebootRecommended = $true; preset = $Preset } }
}

function Invoke-Restore {
    Assert-Admin
    if (-not (Test-Path $Script:BackupFile)) {
        Write-Log info 'Aucune sauvegarde : rien à restaurer.'
        Send-Event @{ type = 'result'; data = @{ errors = 0; rebootRecommended = $false } }
        return
    }
    $backup = Read-Backup
    $errors = 0
    Write-Log step 'Restauration des réglages d''origine'

    # Registre (ordre inverse)
    $entries = @($backup.Registry)
    [array]::Reverse($entries)
    foreach ($e in $entries) {
        try {
            if ($e.Existed) {
                if (-not (Test-Path $e.Path)) { New-Item -Path $e.Path -Force | Out-Null }
                New-ItemProperty -Path $e.Path -Name $e.Name -Value $e.Value -PropertyType $e.Kind -Force | Out-Null
            } else {
                Remove-ItemProperty -Path $e.Path -Name $e.Name -ErrorAction SilentlyContinue
            }
        } catch { $errors++; Write-Log err "Registre $($e.Path)\$($e.Name) : $($_.Exception.Message)" }
    }
    if ($entries.Count -gt 0) { Write-Log ok "$($entries.Count) valeurs du registre restaurées" }

    # Alimentation
    if ($backup.OriginalScheme -or $backup.CreatedSchemes.Count -gt 0) {
        $target = $backup.OriginalScheme
        $exists = $false
        foreach ($sc in (Get-SchemeList)) { if ($sc.Guid -eq "$target".ToLower()) { $exists = $true } }
        if (-not $exists) { $target = $Script:SCHEME_BALANCED }
        $null = powercfg /setactive $target 2>&1
        foreach ($g in @($backup.CreatedSchemes)) { $null = powercfg -delete $g 2>&1 }
        if ($backup.OverlayChanged) { $null = powercfg /overlaysetactive $Script:OVERLAY_NONE 2>&1 }
        Write-Log ok 'Plan d''alimentation d''origine réactivé'
    }

    # Limite de puissance
    $smi = Get-NvSmi
    foreach ($e in @($backup.PowerLimits)) {
        if ($smi -and $null -ne $e.watts) {
            $w = ([double]$e.watts).ToString([Globalization.CultureInfo]::InvariantCulture)
            $null = & $smi -i $e.index -pl $w 2>&1
            if ($LASTEXITCODE -eq 0) { Write-Log ok "GPU $($e.index) : limite de puissance remise à $w W" }
        }
    }
    if ($backup.PowerLimitTask -or (Get-ScheduledTask -TaskName $Script:PowerLimitTask -ErrorAction SilentlyContinue)) {
        Unregister-ScheduledTask -TaskName $Script:PowerLimitTask -Confirm:$false -ErrorAction SilentlyContinue
        Write-Log ok 'Tâche planifiée de limite de puissance supprimée'
    }

    # Services
    foreach ($e in @($backup.Services)) {
        try {
            Set-Service -Name $e.Name -StartupType $e.StartType
            if ($e.StartType -eq 'Automatic') { Start-Service -Name $e.Name -ErrorAction SilentlyContinue }
            Write-Log ok "Service $($e.Name) restauré ($($e.StartType))"
        } catch { $errors++; Write-Log err "Service $($e.Name) : $($_.Exception.Message)" }
    }

    # Pilote NVIDIA : valeurs par défaut des réglages modifiés
    if ($backup.DriverSettings.Count -gt 0) {
        $settings = @()
        foreach ($k in @($backup.DriverSettings)) {
            $def = $Script:DRS["$k"]
            if ($def) { $settings += @{ Id = $def.Id; Value = $def.Default; Name = $def.Name } }
        }
        try {
            Invoke-DriverImport $settings
            Write-Log ok 'Réglages du pilote NVIDIA remis par défaut'
        } catch {
            $errors++
            Write-Log err "Pilote NVIDIA : $($_.Exception.Message) — utilisez « Restaurer » dans le Panneau de configuration NVIDIA."
        }
    }

    if ($errors -eq 0) {
        $archive = Join-Path $Script:DataDir ('backup-restauré-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
        Move-Item -Path $Script:BackupFile -Destination $archive -Force
        Write-Log ok 'Restauration terminée.'
    } else {
        Write-Log warn "Restauration terminée avec $errors erreur(s) : la sauvegarde est conservée."
    }
    Send-Event @{ type = 'result'; data = @{ errors = $errors; rebootRecommended = $true } }
}

function Invoke-AppGpuList {
    $list = @()
    $p = $Script:REG.GpuPrefs
    if (Test-Path $p) {
        $item = Get-Item $p
        foreach ($n in $item.GetValueNames()) {
            if ($n -eq 'DirectXUserGlobalSettings' -or -not $n) { continue }
            $v = "$($item.GetValue($n))"
            $pref = 0
            if ($v -match 'GpuPreference=(\d)') { $pref = [int]$Matches[1] }
            $list += @{ exe = $n; pref = $pref; exists = (Test-Path -LiteralPath $n) }
        }
    }
    Send-Event @{ type = 'result'; data = @{ apps = $list } }
}

function Invoke-AppGpuSet {
    if (-not $Exe -or -not $Exe.ToLower().EndsWith('.exe')) { throw 'Chemin d''exécutable invalide.' }
    $p = $Script:REG.GpuPrefs
    if ($Pref -eq '0') {
        Remove-ItemProperty -Path $p -Name $Exe -ErrorAction SilentlyContinue
        Write-Log ok "Préférence GPU supprimée : $Exe"
    } else {
        if (-not (Test-Path $p)) { New-Item -Path $p -Force | Out-Null }
        New-ItemProperty -Path $p -Name $Exe -Value ("GpuPreference={0};" -f $Pref) -PropertyType String -Force | Out-Null
        $txt = 'économie d''énergie'; if ($Pref -eq '2') { $txt = 'hautes performances (GPU NVIDIA)' }
        Write-Log ok "$([IO.Path]::GetFileName($Exe)) -> $txt"
    }
    Invoke-AppGpuList
}

# --------------------------------------------------------------------------------------
try {
    switch ($Action) {
        'Status'       { Invoke-Status }
        'Apply'        { Invoke-Apply }
        'Restore'      { Invoke-Restore }
        'AppGpuList'   { Invoke-AppGpuList }
        'AppGpuSet'    { Invoke-AppGpuSet }
        'DownloadNpi'  { Assert-Admin; $e = Install-Npi; Send-Event @{ type = 'result'; data = @{ npi = $e } } }
        'RestorePoint' { Assert-Admin; New-RestorePoint; Send-Event @{ type = 'result'; data = @{ ok = $true } } }
    }
    exit 0
} catch {
    Write-Log err $_.Exception.Message
    Send-Event @{ type = 'error'; msg = $_.Exception.Message }
    exit 1
}
