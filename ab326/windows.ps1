# 토스 프론트 1세대(PLF00WH) · ab326 → Android 15 설치 (Windows 진입점)
#
# 하는 일
#   1. 관리자 권한으로 다시 실행
#   2. WSL2 준비 (없으면 설치. 처음이면 재부팅 1번)
#   3. 이 작업 전용 Ubuntu 24.04 (이름 tossfront-ab326) 를 공식 이미지로 만듦. 기존 WSL 배포판은 건드리지 않음
#   4. usbipd-win 설치
#   5. 토스 프론트가 USB 모드를 바꿀 때마다(순정 Loader → Fastboot → RAM reader) 자동으로 WSL 에 붙이는 감시 작업 시작
#   6. WSL 안에서 linux.sh 를 실행 (가이드의 ab326 경로 전체)
#
# Windows PowerShell 5.1 에서 돌도록 PowerShell 7 전용 문법은 쓰지 않는다. UTF-8(BOM) 으로 저장한다.

param(
    [ValidateSet('install', 'restore', 'status', 'gsf')]
    [string]$Task = 'install',
    [string]$WorkDir = 'C:\tfdeck'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

try { $WorkDir = [IO.Path]::GetFullPath($WorkDir).TrimEnd('\') } catch { }
if ($WorkDir -notmatch '^[A-Za-z]:\\[^\\]') { Write-Host "작업 폴더는 C:\tfdeck 처럼 드라이브 문자로 시작하는 폴더여야 합니다: $WorkDir"; exit 1 }

$Distro       = 'tossfront-ab326'
$RootfsUrl    = 'https://cloud-images.ubuntu.com/wsl/releases/24.04/current/ubuntu-noble-wsl-amd64-24.04lts.rootfs.tar.gz'
$RootfsSha    = '2a790896740b14d637dbdc583cce1ba081ac53b9e9cdb46dc09a2f73abbd9934'
$RootfsSums   = 'https://cloud-images.ubuntu.com/wsl/releases/24.04/current/SHA256SUMS'
$WatchIds     = @('2207:330c', '18d1:d00d', '2207:0011')     # 순정 Loader·RAM reader, Fastboot, 설치 뒤 USB 진단 채널(9단계 GSF ID)
$AbDir        = Join-Path $WorkDir 'ab326'
$Log          = Join-Path $AbDir 'windows.log'

function Write-Log([string]$Text) { try { Add-Content -Path $Log -Value ("{0:yyyy-MM-dd HH:mm:ss} {1}" -f (Get-Date), $Text) -Encoding UTF8 } catch { } }
function Say([string]$Text, [string]$Color = 'Gray') { Write-Host $Text -ForegroundColor $Color; Write-Log $Text }
function Title([string]$Text) { Write-Host ''; Say ('=' * 64) 'DarkCyan'; Say "  $Text" 'Cyan'; Say ('=' * 64) 'DarkCyan' }
function Warn([string]$Text) { Say "  ! $Text" 'Yellow' }
function Stop-Installer([string]$Text) {
    Write-Host ''; Say "중단: $Text" 'Red'; Say "기록 파일: $Log" 'DarkGray'
    Read-Host '창을 닫으려면 Enter 를 누르세요' | Out-Null
    exit 1
}
function Ask-YesNo([string]$Prompt, [bool]$Default = $false) {
    $hint = if ($Default) { '[Y/n]' } else { '[y/N]' }
    while ($true) {
        $a = Read-Host "$Prompt $hint"
        if ($null -eq $a) { return $Default }
        $a = $a.Trim().ToLower()
        if ($a -eq '') { return $Default }
        if ($a -in @('y', 'yes', 'ㅛ')) { return $true }
        if ($a -in @('n', 'no', 'ㅜ')) { return $false }
    }
}

# ----------------------------------------------------------------------------- 관리자 권한

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host '관리자 권한으로 다시 실행합니다. 사용자 계정 컨트롤 창에서 "예" 를 누르세요.'
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Task', $Task, '-WorkDir', "`"$WorkDir`"")
    try { Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs | Out-Null } catch { Write-Host '관리자 권한을 얻지 못했습니다.'; Read-Host 'Enter' | Out-Null }
    exit 0
}

New-Item -ItemType Directory -Force -Path $AbDir | Out-Null
Write-Log '----- 시작 -----'
Clear-Host
Title '토스 프론트 1세대 (PLF00WH · ab326) → Android 15'
Say '  설치하면 토스 결제 기능과 기기의 모든 데이터가 지워집니다. 본인 소유 기기에만 쓰세요.'
Say "  작업 폴더: $WorkDir   (WSL 배포판 '$Distro' 은 이 작업 전용으로 따로 만듭니다)"

# ----------------------------------------------------------------------------- WSL

function Test-WslReady {
    $wsl = Get-Command wsl.exe -ErrorAction SilentlyContinue
    if (-not $wsl) { return $false }
    $ErrorActionPreference = 'Continue'
    $null = & wsl.exe --status 2>&1
    return ($LASTEXITCODE -eq 0)
}

$drive = Get-PSDrive -Name $WorkDir.Substring(0, 1) -ErrorAction SilentlyContinue
if ($drive -and $drive.Free) {
    $freeGb = [math]::Floor($drive.Free / 1GB)
    Say "  $($WorkDir.Substring(0,2)) 드라이브 여유 공간: $freeGb GB (처음부터 하면 약 35 GB, 백업을 마친 뒤에는 약 10 GB 필요)"
    # 단계마다 필요한 공간은 WSL 안의 linux.sh 가 다시 확인한다. 여기서는 어떤 단계도 못 할 만큼 적을 때만 멈춘다.
    if ($freeGb -lt 10) { Stop-Installer "여유 공간이 부족합니다 (최소 10 GB 필요). 공간을 비운 뒤 다시 실행하세요." }
    if ($freeGb -lt 35) { Warn '여유 공간이 넉넉하지 않습니다. 백업을 아직 받지 않았다면 중간에 멈출 수 있습니다.' }
}

Title '1단계: WSL2 준비'
if (-not (Test-WslReady)) {
    Say '  WSL 이 없거나 아직 켜지지 않았습니다. 설치합니다 (몇 분).'
    $ErrorActionPreference = 'Continue'
    & wsl.exe --install --no-distribution
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($code -ne 0) { Stop-Installer "WSL 설치 명령이 실패했습니다 (코드 $code). BIOS 에서 가상화(VT-x/AMD-V/SVM)가 켜져 있는지 확인하세요." }
    Title '재부팅이 필요합니다'
    Say '  WSL 을 처음 켜면 Windows 를 한 번 다시 시작해야 합니다.' 'Yellow'
    Say '  재부팅한 뒤 Install-ab326-Windows.bat 을 다시 실행하면 이어서 진행합니다.' 'Yellow'
    if (Ask-YesNo '  지금 재부팅할까요?' $false) { Restart-Computer -Force }
    exit 0
}
$ErrorActionPreference = 'Continue'
& wsl.exe --update 2>&1 | Out-Null
$ErrorActionPreference = 'Stop'
Say '  WSL 사용 가능' 'Green'

Title '2단계: 작업 전용 Ubuntu 24.04 준비'
$ErrorActionPreference = 'Continue'
$distros = (& wsl.exe --list --quiet 2>$null | Out-String) -replace "`0", ''
$ErrorActionPreference = 'Stop'
if ($distros -notmatch "(?m)^\s*$([regex]::Escape($Distro))\s*$") {
    $tar = Join-Path $AbDir 'ubuntu-noble-wsl-amd64-24.04lts.rootfs.tar.gz'
    $ok = (Test-Path $tar) -and ((Get-FileHash -Algorithm SHA256 $tar).Hash.ToLower() -eq $RootfsSha)
    if (-not $ok) {
        Say '  Ubuntu 공식 WSL 이미지 받는 중 (약 340 MB)...'
        try { Invoke-WebRequest -Uri $RootfsUrl -OutFile $tar -UseBasicParsing } catch { Stop-Installer "Ubuntu 이미지를 받지 못했습니다: $($_.Exception.Message)" }
        $got = (Get-FileHash -Algorithm SHA256 $tar).Hash.ToLower()
        if ($got -ne $RootfsSha) {
            # 공식 이미지가 새로 올라온 경우: 같은 폴더에 Canonical 이 올린 SHA256SUMS 와 대조한다
            $listed = ''
            try {
                $sums = (Invoke-WebRequest -Uri $RootfsSums -UseBasicParsing).Content
                if ($sums -is [byte[]]) { $sums = [Text.Encoding]::ASCII.GetString($sums) }
                $line = ($sums -split "`n") | Where-Object { $_ -match 'ubuntu-noble-wsl-amd64-24\.04lts\.rootfs\.tar\.gz' } | Select-Object -First 1
                if ($line) { $listed = ($line -split '\s+')[0].ToLower() }
            } catch { }
            if ($listed -ne $got) { Remove-Item -Force $tar; Stop-Installer 'Ubuntu 이미지의 SHA-256 이 공식 값과 다릅니다. 받는 중 손상됐을 수 있으니 다시 실행하세요.' }
            Say '  공식 SHA256SUMS 와 일치하는 새 이미지입니다.' 'Green'
        }
    }
    $dir = Join-Path $AbDir 'wsl'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $ErrorActionPreference = 'Continue'
    & wsl.exe --import $Distro $dir $tar --version 2
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($code -ne 0) { Stop-Installer "WSL 배포판을 만들지 못했습니다 (코드 $code). 위 메시지를 확인하세요. 'Virtual Machine Platform' 이나 BIOS 가상화가 꺼져 있으면 이렇게 됩니다." }
    Remove-Item -Force $tar
}
Say "  준비됨: $Distro" 'Green'

# ----------------------------------------------------------------------------- usbipd-win

function Find-Usbipd {
    $c = Get-Command usbipd.exe -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    foreach ($p in @("$env:ProgramFiles\usbipd-win\usbipd.exe", "${env:ProgramFiles(x86)}\usbipd-win\usbipd.exe")) { if ($p -and (Test-Path $p)) { return $p } }
    return $null
}

Title '3단계: usbipd-win (USB 를 WSL 로 넘기는 도구)'
$usbipd = Find-Usbipd
if (-not $usbipd) {
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        Stop-Installer 'winget 이 없습니다. https://github.com/dorssel/usbipd-win/releases 에서 usbipd-win MSI 를 설치한 뒤 다시 실행하세요.'
    }
    Say '  winget 으로 설치합니다...'
    $ErrorActionPreference = 'Continue'
    & winget.exe install --exact --id dorssel.usbipd-win --accept-source-agreements --accept-package-agreements --silent
    if (-not (Find-Usbipd)) { & winget.exe install usbipd --accept-source-agreements --accept-package-agreements --silent }
    $ErrorActionPreference = 'Stop'
    $usbipd = Find-Usbipd
    if (-not $usbipd) { Stop-Installer 'usbipd-win 을 설치하지 못했습니다. https://github.com/dorssel/usbipd-win/releases 에서 MSI 를 받아 설치한 뒤 다시 실행하세요.' }
}
$ErrorActionPreference = 'Continue'
$ver = (& $usbipd --version 2>$null | Out-String).Trim()
$ErrorActionPreference = 'Stop'
$major = 0
if ($ver -match '(\d+)\.(\d+)') { $major = [int]$Matches[1] }
if ($major -lt 4) {
    Say "  usbipd-win 버전이 낮습니다 ($ver). 업데이트합니다..." 'Yellow'
    $ErrorActionPreference = 'Continue'
    & winget.exe upgrade --exact --id dorssel.usbipd-win --accept-source-agreements --accept-package-agreements --silent
    $ver = (& $usbipd --version 2>$null | Out-String).Trim()
    $ErrorActionPreference = 'Stop'
    if (-not ($ver -match '^(\d+)' -and [int]$Matches[1] -ge 4)) { Stop-Installer "usbipd-win 4.0 이상이 필요합니다 (지금 $ver). https://github.com/dorssel/usbipd-win/releases 에서 최신 MSI 를 설치하세요." }
}
Say "  준비됨: $usbipd ($ver)" 'Green'

# ----------------------------------------------------------------------------- 자동 USB 연결 감시

# 별도 작업(Job)으로 돈다. 1초마다 usbipd list 를 읽어 토스 프론트(2207:330c, 18d1:d00d)가
# WSL 에 붙어 있지 않으면 bind(공유) → attach --wsl 한다. 모드가 바뀌어 다시 꽂혀도 자동으로 다시 붙인다.
$watcher = {
    param($usbipd, $ids, $logPath)
    function L($t) { try { Add-Content -Path $logPath -Value ("{0:HH:mm:ss} [USB] {1}" -f (Get-Date), $t) -Encoding UTF8 } catch { } }
    $ErrorActionPreference = 'Continue'
    while ($true) {
        $lines = & $usbipd list 2>&1 | ForEach-Object { "$_" }
        foreach ($line in $lines) {
            if ($line -match '^\s*(?<bus>\d+-\d+)\s+(?<id>[0-9a-fA-F]{4}:[0-9a-fA-F]{4})\s+(?<rest>.*)$') {
                $id = $Matches['id'].ToLower(); $bus = $Matches['bus']; $rest = $Matches['rest']
                if ($ids -notcontains $id) { continue }
                if ($rest -match 'Attached\s*$') { continue }
                if ($rest -match 'Not shared\s*$') {
                    L "bind $bus ($id)"
                    & $usbipd bind --busid $bus 2>&1 | ForEach-Object { L "  $_" }
                }
                L "attach $bus ($id)"
                & $usbipd attach --wsl --busid $bus 2>&1 | ForEach-Object { L "  $_" }
            }
        }
        Start-Sleep -Milliseconds 1000
    }
}

# WSL VM 이 떠 있어야 attach 할 수 있다. 배포판을 먼저 깨운다.
$ErrorActionPreference = 'Continue'
& wsl.exe -d $Distro -u root -- true 2>&1 | Out-Null
$ErrorActionPreference = 'Stop'
$job = Start-Job -ScriptBlock $watcher -ArgumentList $usbipd, $WatchIds, $Log
Say '  USB 자동 연결 감시 시작 (토스 프론트가 모드를 바꿀 때마다 WSL 에 자동으로 붙입니다)' 'Green'

# ----------------------------------------------------------------------------- WSL 안에서 설치 진행

Title '4단계: WSL 안에서 설치 진행'
$linuxSrc = Join-Path $PSScriptRoot 'linux.sh'
if (-not (Test-Path $linuxSrc)) { Stop-Job $job; Stop-Installer "linux.sh 가 없습니다: $linuxSrc" }
# 한글·공백이 든 경로를 피하려고 작업 폴더로 복사해 실행한다. 줄 끝은 LF 로 맞춘다.
$linuxDst = Join-Path $AbDir 'linux.sh'
$text = [IO.File]::ReadAllText($linuxSrc) -replace "`r`n", "`n"
[IO.File]::WriteAllText($linuxDst, $text, (New-Object System.Text.UTF8Encoding($false)))
$inspectSrc = Join-Path $PSScriptRoot 'inspect_backup.py'
if (Test-Path $inspectSrc) {
    $t = [IO.File]::ReadAllText($inspectSrc) -replace "`r`n", "`n"
    [IO.File]::WriteAllText((Join-Path $AbDir 'inspect_backup.py'), $t, (New-Object System.Text.UTF8Encoding($false)))
}
$wslPath = '/mnt/' + $linuxDst.Substring(0, 1).ToLower() + ($linuxDst.Substring(2) -replace '\\', '/')

# 긴 백업·기록 동안 Windows 가 절전 모드에 들어가지 않게 한다 (끝나면 되돌림)
try {
    Add-Type -Namespace TossFront -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);' -ErrorAction SilentlyContinue
    [void][TossFront.Power]::SetThreadExecutionState([uint32]2147483713)   # ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_AWAYMODE_REQUIRED
    Say '  작업하는 동안 PC 절전 모드를 막습니다. (화면은 꺼져도 됩니다)' 'Green'
} catch { Warn '절전 모드를 막지 못했습니다. 전원 설정에서 절전 모드를 꺼 두세요.' }

$winCopy = '/mnt/' + $WorkDir.Substring(0, 1).ToLower() + ($WorkDir.Substring(2) -replace '\\', '/') + '/ab326-backup'
$code = 1
try {
    $ErrorActionPreference = 'Continue'
    & wsl.exe -d $Distro -u root -- env "PLF_WIN_COPY=$winCopy" bash $wslPath $Task
    $code = $LASTEXITCODE
} finally {
    $ErrorActionPreference = 'Continue'
    try { [void][TossFront.Power]::SetThreadExecutionState([uint32]2147483648) } catch { }
    Stop-Job $job -ErrorAction SilentlyContinue
    Remove-Job $job -Force -ErrorAction SilentlyContinue
    Write-Log "----- 끝 (코드 $code) -----"
    Write-Host ''
    if ($code -eq 0) { Say '  끝났습니다.' 'Green' }
    else { Say "  WSL 안의 진행이 코드 $code 로 끝났습니다. 위 메시지를 확인하세요. 같은 bat 을 다시 실행하면 끝난 단계는 건너뛰고 이어서 진행합니다." 'Yellow' }
    Say "  기록: $Log  /  WSL 안: /root/tossfront-ab326/ab326.log" 'DarkGray'
    Read-Host '창을 닫으려면 Enter 를 누르세요' | Out-Null
}
