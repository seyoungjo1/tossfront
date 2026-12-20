# 토스 프론트 올인원 OS 설치 프로그램 (Windows)
#
# 공개 설치 도구 tf.exe(BeomyoonHeo/toss-front-stream-deck)를 받아
# 도구 준비 → 기기 연결 안내 → 백업 → 안전 검사 → 이미지 만들기 → 설치를 한 번에 진행합니다.
# 기기에 직접 쓰는 일은 모두 tf.exe 가 하고, 이 스크립트는 순서와 안전 검사를 맡습니다.
#
# Windows PowerShell 5.1 에서도 돌도록 PowerShell 7 전용 문법은 쓰지 않습니다.
# 파일은 UTF-8(BOM) 으로 저장해야 한글이 깨지지 않습니다.

param(
    [string]$WorkDir = 'C:\tfdeck',
    [string]$TfStub = '',        # 시험용: 내려받지 않고 이 파일을 tf.exe 로 쓴다
    [switch]$SkipReleaseCheck,   # 시험용: Release 가 없는 것으로 보고 소스 빌드로 간다
    [string]$DotnetInstallUrl = 'https://dot.net/v1/dotnet-install.ps1',
    [string]$SourceZipBase = '',
    [int]$PollSeconds = 2
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

# ----------------------------------------------------------------------------- 고정값

$TfRepo      = 'BeomyoonHeo/toss-front-stream-deck'
$TfTagPrefix = 'builder-v'
$TfAsset     = 'tf.exe'
# Release 에 tf.exe 가 없을 때 이 PC 에서 직접 빌드할 소스. 바뀌지 않게 커밋으로 고정한다.
$TfSourceCommit = '78719cb04a957ae7bcc5b4aec056b45d5866b58a'
$DotnetChannel  = '9.0'
# tf 가 실행 파일 안에 넣는 libusb. 소스의 Tf.csproj 에 적힌 것과 같은 wheel·해시다.
# 그 csproj 의 압축 풀기 단계(MSBuild Unzip 의 Include)가 Windows 에서 파일을 꺼내지 못해 빌드가 실패하므로
# 빌드 전에 이 프로그램이 직접 꺼내 둔다. 파일이 이미 있으면 csproj 는 그 단계를 건너뛴다.
$LibUsbWheelUrl = 'https://files.pythonhosted.org/packages/da/68/08ff45393bf018d40c6a3483830c47a0fcc72b942f51f5b10ec41a214c00/libusb_package-1.0.30.1-py3-none-win_amd64.whl'
$LibUsbWheelSha = '57ed575796016854a85fb6e58a6735e26b166c46a98a6bd2d636caae98638a68'
$LibUsbDllSha   = '698752cd7f4634c36a7e5dd18006ef27b839fd851db571b3991c750351d8bf55'
$GuideUrl    = 'https://gist.github.com/luftaquila/f15c2db7a4a81bde3f6d7ba9b983d71c'
$PadPhotoUrl = 'https://gall.dcinside.com/mgallery/board/view/?id=sunmitechnology&no=26'
$Gen2PadUrl  = 'https://gall.dcinside.com/mgallery/board/view/?id=sff&no=1750496'

# PLF00WH 순정 U-Boot SHA-256 (공개 가이드 4절·5-B절)
$Uboot673 = '73002a889406dcb9876d1b978dbd76fcb9fd7cdf32a3b6810a06f4b9b1280555'   # ab673. tf 가 쓰는 서명 U-Boot 와 같은 파일
$Uboot326 = '032856ba7462b08749592789f5f9f01d07955cec773040db86a6eccd7c217d4d'   # ab326. 673 U-Boot 를 쓰면 안 되는 빌드

$Models = @{
    '1' = @{ Id = 'PLF00WH'; Name = '토스 프론트 1세대';   Gen = 'gen1' }
    '2' = @{ Id = 'PLF02WH'; Name = '토스 프론트 1.5세대'; Gen = 'gen1' }
    '3' = @{ Id = 'PLF20WH'; Name = '토스 프론트 2세대';   Gen = 'gen2' }
}

$Tf  = Join-Path $WorkDir 'tf.exe'
$TfRuntime   = 'win-x64'
$TfBuiltName = 'tf.exe'
if (-not $SourceZipBase) { $SourceZipBase = "https://codeload.github.com/$TfRepo/zip" }
$script:TfCode = 0
$Log = Join-Path $WorkDir 'installer.log'

# ----------------------------------------------------------------------------- 화면 출력·입력

function Write-Log([string]$Text) {
    try { Add-Content -Path $Log -Value ("{0:yyyy-MM-dd HH:mm:ss} {1}" -f (Get-Date), $Text) -Encoding UTF8 } catch { }
}

function Say([string]$Text, [string]$Color = 'Gray') {
    Write-Host $Text -ForegroundColor $Color
    Write-Log $Text
}

function Title([string]$Text) {
    Write-Host ''
    Say ('=' * 64) 'DarkCyan'
    Say "  $Text" 'Cyan'
    Say ('=' * 64) 'DarkCyan'
}

function Warn([string]$Text) { Say "  ! $Text" 'Yellow' }

function Stop-Installer([string]$Text) {
    Write-Host ''
    Say "중단: $Text" 'Red'
    Say "기록 파일: $Log" 'DarkGray'
    Write-Host ''
    Read-Host '창을 닫으려면 Enter 를 누르세요' | Out-Null
    exit 1
}

function Ask([string]$Prompt) {
    $answer = Read-Host $Prompt
    if ($null -eq $answer) { Stop-Installer '입력이 끝났습니다.' }
    Write-Log "입력 [$Prompt] -> $answer"
    return $answer.Trim()
}

function Ask-YesNo([string]$Prompt, [bool]$Default = $false) {
    $hint = if ($Default) { '[Y/n]' } else { '[y/N]' }
    while ($true) {
        $a = (Ask "$Prompt $hint").ToLower()
        if ($a -eq '') { return $Default }
        if ($a -in @('y', 'yes', 'ㅛ')) { return $true }
        if ($a -in @('n', 'no', 'ㅜ')) { return $false }
    }
}

function Ask-Exact([string]$Prompt, [string]$Expected) {
    return ((Ask $Prompt) -eq $Expected)
}

# ----------------------------------------------------------------------------- tf.exe 준비

function Get-LatestTfRelease {
    $headers = @{ 'User-Agent' = 'tossfront-installer'; 'Accept' = 'application/vnd.github+json' }
    $releases = Invoke-RestMethod -Uri "https://api.github.com/repos/$TfRepo/releases?per_page=50" -Headers $headers
    foreach ($r in $releases) {
        if ($r.draft -or $r.prerelease -or -not $r.tag_name.StartsWith($TfTagPrefix)) { continue }
        $asset = $r.assets | Where-Object { $_.name -eq $TfAsset } | Select-Object -First 1
        if ($null -eq $asset) { continue }
        $sha = ''
        if ($asset.PSObject.Properties.Name -contains 'digest' -and $asset.digest) {
            $sha = ($asset.digest -replace '^sha256:', '').ToLower()
        }
        return @{ Tag = $r.tag_name; Url = $asset.browser_download_url; Sha = $sha }
    }
    return $null
}

# 제작자가 tf.exe 를 Release 로 올려 두지 않았을 때: 공개 소스를 이 PC 에서 직접 빌드한다.
# .NET SDK 는 작업 폴더 안(dotnet\)에만 설치하므로 관리자 권한이 필요 없고 시스템을 건드리지 않는다.
# 파일 하나를 받는다. file:// 주소(시험용)는 그대로 복사한다.
function Save-Url([string]$Url, [string]$OutFile) {
    if ($Url.StartsWith('file://')) {
        Copy-Item -Force -Path ([Uri]$Url).LocalPath -Destination $OutFile
        return
    }
    Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing -Headers @{ 'User-Agent' = 'tossfront-installer' }
}

function Find-Dotnet {
    $candidates = @((Join-Path $WorkDir 'dotnet\dotnet.exe'), (Join-Path $WorkDir 'dotnet/dotnet'))
    $onPath = Get-Command dotnet -ErrorAction SilentlyContinue
    if ($onPath) { $candidates += $onPath.Source }
    foreach ($d in $candidates) {
        if (-not (Test-Path $d)) { continue }
        $sdks = (& $d --list-sdks 2>$null | Out-String)
        if ($sdks -match '(?m)^(9|[1-9][0-9])\.') { return $d }
    }
    return $null
}

function Install-LibUsbForBuild([string]$SrcDir) {
    $dir = Join-Path $SrcDir 'builder\native\Tf\obj\libusb\win-x64\libusb_package'
    $dll = Join-Path $dir 'libusb-1.0.dll'
    if ((Test-Path $dll) -and (Get-FileHash -Algorithm SHA256 -Path $dll).Hash.ToLower() -eq $LibUsbDllSha) { return }
    Say '  libusb 준비 중...'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $wheel = Join-Path $WorkDir 'libusb.whl'
    try {
        Save-Url $LibUsbWheelUrl $wheel
    } catch {
        Stop-Installer "libusb 를 받지 못했습니다: $($_.Exception.Message)"
    }
    if ((Get-FileHash -Algorithm SHA256 -Path $wheel).Hash.ToLower() -ne $LibUsbWheelSha) {
        Remove-Item -Force $wheel
        Stop-Installer '받은 libusb 의 SHA-256 이 tf 소스에 적힌 값과 다릅니다. 다시 실행해 주세요.'
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($wheel)
    try {
        $entry = $zip.Entries | Where-Object { $_.FullName -eq 'libusb_package/libusb-1.0.dll' } | Select-Object -First 1
        if ($null -eq $entry) { Stop-Installer 'libusb 패키지 안에 libusb-1.0.dll 이 없습니다.' }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dll, $true)
    } finally {
        $zip.Dispose()
    }
    Remove-Item -Force $wheel
    if ((Get-FileHash -Algorithm SHA256 -Path $dll).Hash.ToLower() -ne $LibUsbDllSha) {
        Stop-Installer '꺼낸 libusb-1.0.dll 의 SHA-256 이 예상과 다릅니다.'
    }
    Say '  libusb 준비됨 (SHA-256 확인)' 'Green'
}

function Build-TfFromSource {
    $short = $TfSourceCommit.Substring(0, 7)
    Say ''
    Say '  설치 도구 제작자가 tf.exe 를 GitHub Release 에 올려 두지 않았습니다.' 'Yellow'
    Say '  대신 공개된 소스를 이 PC 에서 직접 빌드합니다. (처음 한 번만, 5~10분)'
    Say "   - .NET $DotnetChannel SDK 를 $WorkDir\dotnet 에 설치합니다 (약 200 MB, 관리자 권한 불필요)"
    Say "   - 소스: github.com/$TfRepo (커밋 $short 로 고정)"
    if (-not (Ask-YesNo '  진행할까요?' $true)) { Stop-Installer '사용자가 취소했습니다.' }

    $env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
    $env:DOTNET_NOLOGO = '1'
    $env:DOTNET_SKIP_FIRST_TIME_EXPERIENCE = '1'

    $dotnet = Find-Dotnet
    if ($null -eq $dotnet) {
        Say "  .NET $DotnetChannel SDK 설치 중..."
        $installer = Join-Path $WorkDir 'dotnet-install.ps1'
        try {
            Save-Url $DotnetInstallUrl $installer
        } catch {
            Stop-Installer ".NET 설치 스크립트를 받지 못했습니다: $($_.Exception.Message)"
        }
        $hostExe = (Get-Process -Id $PID).Path
        & $hostExe -NoProfile -ExecutionPolicy Bypass -File $installer -Channel $DotnetChannel -InstallDir (Join-Path $WorkDir 'dotnet') -NoPath
        $dotnet = Find-Dotnet
        if ($null -eq $dotnet) { Stop-Installer ".NET SDK 설치에 실패했습니다. 위 메시지를 확인하세요." }
    }
    Say "  .NET SDK: $dotnet" 'Green'

    $srcRoot = Join-Path $WorkDir 'src'
    $srcDir = Join-Path $srcRoot "toss-front-stream-deck-$TfSourceCommit"
    if (-not (Test-Path (Join-Path $srcDir 'builder\native\Tf\Tf.csproj'))) {
        Say "  소스 받는 중 (커밋 $short)..."
        $zip = Join-Path $WorkDir 'tf-source.zip'
        try {
            Save-Url "$SourceZipBase/$TfSourceCommit" $zip
        } catch {
            Stop-Installer "소스를 받지 못했습니다: $($_.Exception.Message)"
        }
        if (Test-Path $srcRoot) { Remove-Item -Recurse -Force $srcRoot }
        Expand-Archive -Path $zip -DestinationPath $srcRoot -Force
        Remove-Item -Force $zip
        if (-not (Test-Path (Join-Path $srcDir 'builder\native\Tf\Tf.csproj'))) { Stop-Installer "받은 소스에 builder\native\Tf 가 없습니다: $srcDir" }
    }

    if ($TfRuntime -eq 'win-x64') { Install-LibUsbForBuild $srcDir }

    Say '  tf.exe 빌드 중... (처음엔 NuGet 패키지를 받느라 몇 분 걸립니다)'
    $outDir = Join-Path $WorkDir 'tf-build'
    if (Test-Path $outDir) { Remove-Item -Recurse -Force $outDir }
    $ErrorActionPreference = 'Continue'
    & $dotnet publish (Join-Path $srcDir 'builder\native\Tf') -c Release -r $TfRuntime -o $outDir --nologo
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    $built = Join-Path $outDir $TfBuiltName
    if ($code -ne 0 -or -not (Test-Path $built)) {
        Stop-Installer "tf.exe 빌드에 실패했습니다 (코드 $code). 위 메시지를 확인하세요. 백신이 빌드를 막았다면 $WorkDir 를 예외로 두고 다시 실행하세요."
    }
    Copy-Item -Force $built $Tf
    Set-Content -Path (Join-Path $WorkDir 'tf.release') -Value "source-$short" -Encoding ASCII
    Say "  준비됨: $Tf (소스 $short 에서 빌드)" 'Green'
}

function Install-Tf {
    Title '1단계: 설치 도구(tf.exe) 준비'
    if (-not (Test-Path $WorkDir)) { New-Item -ItemType Directory -Path $WorkDir | Out-Null }
    if ($TfStub) {
        Copy-Item -Force $TfStub $Tf
        Say "  시험용 tf 사용: $TfStub" 'Green'
        return
    }
    $versionFile = Join-Path $WorkDir 'tf.release'
    $current = if (Test-Path $versionFile) { (Get-Content $versionFile -Raw).Trim() } else { '' }

    $latest = $null
    try {
        if (-not $SkipReleaseCheck) { $latest = Get-LatestTfRelease }
    } catch {
        Warn "GitHub 에서 최신 버전을 확인하지 못했습니다: $($_.Exception.Message)"
    }
    if ($null -eq $latest) {
        if (Test-Path $Tf) {
            Say "  이미 준비된 tf.exe 를 씁니다 ($current)" 'Green'
            return
        }
        Build-TfFromSource
        return
    }
    if ((Test-Path $Tf) -and $current -eq $latest.Tag) {
        Say "  tf.exe 최신 버전 사용 중 ($current)" 'Green'
        return
    }
    Say "  내려받는 중: $($latest.Tag) / $TfAsset"
    $tmp = "$Tf.download"
    Invoke-WebRequest -Uri $latest.Url -OutFile $tmp -UseBasicParsing -Headers @{ 'User-Agent' = 'tossfront-installer' }
    $got = (Get-FileHash -Algorithm SHA256 -Path $tmp).Hash.ToLower()
    if ($latest.Sha) {
        if ($got -ne $latest.Sha) {
            Remove-Item $tmp -Force
            Stop-Installer "받은 tf.exe 의 SHA-256 이 GitHub 에 표시된 값과 다릅니다. 다시 실행해 주세요."
        }
        Say "  SHA-256 확인: $got" 'Green'
    } else {
        Warn "GitHub 가 이 파일의 SHA-256 을 알려 주지 않았습니다. 받은 파일: $got"
        if (-not (Ask-YesNo '  그래도 계속할까요?')) { Remove-Item $tmp -Force; Stop-Installer '사용자가 취소했습니다.' }
    }
    Move-Item -Force $tmp $Tf
    try { Unblock-File -Path $Tf } catch { }
    Set-Content -Path $versionFile -Value $latest.Tag -Encoding ASCII
    Say "  준비됨: $Tf ($($latest.Tag))" 'Green'
}

# tf.exe 를 이 콘솔에서 그대로 실행한다. 결과 코드는 $script:TfCode 에 둔다.
# 반드시 문장으로만 부른다 ( "$x = Invoke-Tf" 나 "| Out-Null" 금지 ). 그래야 출력이 가로채이지 않아
# 줄바꿈 없는 질문("yes 를 입력하세요: ")이 바로 보이고, tf 가 키보드 입력을 직접 받는다.
function Invoke-Tf([string[]]$TfArgs) {
    Write-Log ("실행: tf " + ($TfArgs -join ' '))
    $ErrorActionPreference = 'Continue'
    Push-Location $WorkDir
    try {
        & $Tf @TfArgs
        $script:TfCode = $LASTEXITCODE
    } finally {
        Pop-Location
    }
    Write-Log "종료 코드: $script:TfCode"
}

function Get-TfCheck {
    # Windows PowerShell 5.1 은 Stop 상태에서 외부 프로그램의 stderr 를 오류로 바꿔 멈추므로 여기서만 Continue 로 둔다.
    $ErrorActionPreference = 'Continue'
    Push-Location $WorkDir
    try {
        $out = (& $Tf check 2>&1 | ForEach-Object { "$_" } | Out-String)
    } finally {
        Pop-Location
    }
    return $out
}

# ----------------------------------------------------------------------------- 기기 연결 안내

function Show-Gen1Entry([string]$ModelId) {
    Say ''
    Say "  [$ModelId] MaskROM 연결 방법 (본체 분해 없이 아래쪽 덮개만 엽니다)" 'White'
    Say '   1. 전원선과 micro-USB 를 모두 뽑고, 표시등이 꺼진 뒤 5초 기다립니다.'
    Say "   2. 덮개 안의 BOOT 패드와 VCC_1V8 패드를 핀셋으로 이어(쇼트) 계속 누르고 있습니다."
    Say "      위치 사진: $PadPhotoUrl"
    Say '      GND·쉴드 캔 등 다른 지점으로 대신하지 마세요.'
    Say '   3. 덮개 안의 micro-USB(5핀)를 PC 에 연결합니다.'
    if ($ModelId -eq 'PLF00WH') {
        Say '   4. 전원선을 꽂고, 쇼트를 유지한 채 전원 버튼을 누릅니다. (1세대는 전원선만으로 켜지지 않습니다)'
    } else {
        Say '   4. USB-C 전원선을 꽂습니다. (1.5세대는 전원선만 꽂으면 켜집니다)'
    }
    Warn '덮개 안의 "초기화 버튼" 은 누르지 마세요. 누른 채 켜면 묻지 않고 공장 초기화가 실행됩니다.'
    Say "   이 프로그램이 $($PollSeconds)초마다 연결을 확인합니다. MaskROM 이 잡히면 알려 드립니다."
}

function Show-Gen2Entry {
    Say ''
    Say '  [PLF20WH] EDL 연결 방법' 'White'
    Say '   1. 아래쪽 덮개 안의 micro-USB(5핀)를 PC 에 연결해 둡니다.'
    Say '   2. USB-C 전원선을 뽑고 5초 기다립니다.'
    Say '   3. 덮개 안의 버튼을 누른 채 USB-C 전원선을 꽂고, 2~3초 안에 버튼을 뗍니다. (화면은 꺼진 채)'
    Warn '화면에 "지우는 중" 이 뜨면 공장 초기화가 시작된 것입니다. 그때는 본체를 분해해 내부 BOOT–1V8 패드를 쇼트하는 방법을 쓰세요.'
    Say "      분해·패드 사진: $Gen2PadUrl"
}

# 기기가 원하는 모드로 잡힐 때까지 기다린다. 반환값: 'maskrom' / 'ready' / 'loader' / 'edl'
function Wait-Device([string]$ModelId, [string]$Gen, [bool]$ShowGuide = $true) {
    if ($ShowGuide) {
        if ($Gen -eq 'gen1') { Show-Gen1Entry $ModelId } else { Show-Gen2Entry }
    }
    while ($true) {
        for ($i = 0; $i -lt 60; $i++) {
            $out = Get-TfCheck
            if ($Gen -eq 'gen1') {
                if ($out -match 'Rockchip\): MaskROM \(로더 올라감\)') { Say '  연결됨: MaskROM (로더가 이미 올라가 있음)' 'Green'; return 'ready' }
                if ($out -match 'Rockchip\): MaskROM') {
                    Say '  연결됨: MaskROM' 'Green'
                    Say '  → 이제 핀셋(쇼트)을 떼세요. 다음 단계에서 tf 가 "쇼트를 뗐으면 Enter" 를 물으면 Enter 를 누릅니다.' 'White'
                    return 'maskrom'
                }
                if ($out -match 'Rockchip\): Loader') {
                    if ($ModelId -eq 'PLF00WH') {
                        Warn '순정 Loader 모드로 잡혔습니다. 1세대는 이 경로를 쓰지 않습니다 (ab326 펌웨어의 진입 방식).'
                        Warn '전원과 USB 를 모두 뽑고, 초기화 버튼이 아니라 BOOT–VCC_1V8 쇼트로 다시 연결하세요.'
                        Start-Sleep -Seconds 5
                        continue
                    }
                    Say '  연결됨: Loader 모드' 'Green'
                    return 'loader'
                }
            } else {
                if ($out -match '2세대 EDL') { Say '  연결됨: EDL' 'Green'; return 'edl' }
            }
            if ($i -eq 0) { Say '  기기를 기다리는 중... (그만두려면 Ctrl+C)' 'DarkGray' }
            Start-Sleep -Seconds $PollSeconds
        }
        Warn '2분 동안 기기를 찾지 못했습니다.'
        Say ($out.Trim()) 'DarkGray'
        Say '  - 케이블이 데이터용인지, 다른 USB 포트(메인보드 뒤쪽)인지 확인하세요.'
        Say '  - setup 단계의 USB 드라이버 설치가 끝났는지 확인하세요.'
        if (-not (Ask-YesNo '  다시 기다릴까요?' $true)) { Stop-Installer '기기를 연결하지 못했습니다.' }
        if ($Gen -eq 'gen1') { Show-Gen1Entry $ModelId } else { Show-Gen2Entry }
    }
}

# ----------------------------------------------------------------------------- 1·1.5세대 백업 검사

function Get-Gen1Backups {
    $root = Join-Path $WorkDir 'backups'
    if (-not (Test-Path $root)) { return @() }
    return @(Get-ChildItem -Path $root -Directory |
             Where-Object { $_.Name -notlike '*.partial' -and (Test-Path (Join-Path $_.FullName 'table.txt')) } |
             Sort-Object Name -Descending)
}

function Get-KernelTag([string]$BootImage) {
    if (-not (Test-Path $BootImage)) { return '' }
    $bytes = [IO.File]::ReadAllBytes($BootImage)
    $text = [Text.Encoding]::GetEncoding(28591).GetString($bytes)
    $m = [regex]::Match($text, '4\.19\.\d+-ab\d+')
    if ($m.Success) { return $m.Value }
    return ''
}

# 설치를 계속해도 되는 백업인지 본다. 1세대는 확인된 펌웨어(ab673)만 통과시킨다.
function Test-Gen1Backup([string]$ModelId, [string]$Backup) {
    Title '안전 검사: 백업으로 펌웨어 빌드 확인'
    $uboot = Join-Path $Backup 'uboot.img'
    if (-not (Test-Path $uboot)) { Stop-Installer "백업에 uboot.img 가 없습니다: $Backup" }
    $sha = (Get-FileHash -Algorithm SHA256 -Path $uboot).Hash.ToLower()
    $kernel = Get-KernelTag (Join-Path $Backup 'boot.img')
    Say "  백업 폴더 : $Backup"
    Say "  U-Boot    : $sha"
    if ($kernel) { Say "  커널      : $kernel" } else { Say '  커널      : (boot.img 에서 버전 문자열을 찾지 못함. 압축된 커널일 수 있습니다)' 'DarkGray' }

    if ($ModelId -ne 'PLF00WH') {
        Say '  1.5세대는 tf 가 build 단계에서 서명·vendor 를 직접 검사합니다.' 'Green'
        return
    }
    if ($sha -eq $Uboot326 -or $kernel -like '*-ab326') {
        Say ''
        Say '  이 기기는 PLF00WH ab326 펌웨어입니다.' 'Red'
        Say '  ab326 에는 tf 가 쓰는 673 U-Boot 를 쓰면 안 됩니다(공개 가이드 4절). 여기서 멈춥니다.' 'Red'
        Say "  ab326 은 공개 가이드의 Android 15 경로(Linux PC, 5-B·8절)로 설치된 사례가 있습니다: $GuideUrl"
        Stop-Installer '지원하지 않는 펌웨어(ab326)'
    }
    if ($sha -ne $Uboot673) {
        Say ''
        Say '  알려지지 않은 PLF00WH 펌웨어입니다 (U-Boot 가 ab673·ab326 어느 쪽과도 다름).' 'Red'
        Say '  확인되지 않은 조합에 U-Boot 를 바꿔 쓰면 부팅하지 못할 수 있어 여기서 멈춥니다.' 'Red'
        Say "  백업은 그대로 남아 있습니다. 위 SHA-256 과 커널 값을 가지고 공개 가이드를 참고하세요: $GuideUrl"
        Stop-Installer '확인되지 않은 1세대 펌웨어'
    }
    Say '  통과: PLF00WH ab673. 순정 U-Boot 가 tf 의 서명 U-Boot 와 같은 파일이라 U-Boot 는 사실상 바뀌지 않습니다.' 'Green'
    Warn 'PLF00WH 에 tf 로 LineageOS 18.1 을 설치한 실기 사례는 아직 공개된 것이 없습니다(1.5세대만 확인).'
    Warn '설치 뒤 부팅하지 않으면 이 프로그램의 "순정으로 되돌리기" 로 백업을 다시 쓸 수 있습니다.'
    if (-not (Ask-Exact '  위 내용을 이해했고 계속하려면 "계속" 이라고 입력하세요' '계속')) { Stop-Installer '사용자가 취소했습니다.' }
}

# ----------------------------------------------------------------------------- 흐름

function Invoke-Gen1Install([hashtable]$Model) {
    $id = $Model.Id
    Title "2단계: USB 드라이버·로더 준비 (tf setup gen1)"
    Invoke-Tf @('setup', 'gen1'); if ($TfCode -ne 0) { Stop-Installer 'tf setup gen1 이 실패했습니다. 위 메시지를 확인하세요.' }

    Title '3단계: 순정 펌웨어 백업'
    $backups = Get-Gen1Backups
    $backup = $null
    $connected = $false
    if ($backups.Count -gt 0) {
        Say "  이미 완료된 백업이 있습니다: $($backups[0].FullName)"
        Say '  (설치는 백업한 그 기기에만 됩니다. tf 가 시리얼을 대조합니다)' 'DarkGray'
        if (Ask-YesNo '  이 백업을 다시 쓸까요? (n 이면 새로 백업)' $true) { $backup = $backups[0].FullName }
    }
    if ($null -eq $backup) {
        Wait-Device $id 'gen1' | Out-Null
        Invoke-Tf @('gen1', 'backup')
        if ($TfCode -ne 0) {
            Say ''
            Say '  백업이 실패했습니다. 기기에는 아무것도 쓰지 않았습니다.' 'Yellow'
            Say '  - 전원선과 micro-USB 를 모두 뽑고 5초 뒤 MaskROM 부터 다시 해 보세요.'
            Say '  - 일부 PC(AMD B650 등)에서는 로더 전송이 실패한 사례가 있습니다. 다른 PC나 Mac 을 써 보세요.'
            if ($id -eq 'PLF00WH') {
                Say '  - 1세대 ab326 펌웨어는 공용 로더가 멈추는 것으로 알려져 있어 이 경로로 백업할 수 없습니다.'
                Say "    이 경우 공개 가이드의 ab326 경로(Linux)를 참고하세요: $GuideUrl"
            }
            Stop-Installer 'tf gen1 backup 실패'
        }
        $connected = $true
        $backups = Get-Gen1Backups
        if ($backups.Count -eq 0) { Stop-Installer '완료된 백업 폴더를 찾지 못했습니다.' }
        $backup = $backups[0].FullName
        Warn "백업 폴더($backup)를 USB 메모리 등 다른 곳에도 복사해 두세요. 기기 시리얼이 들어 있으니 공유하지 마세요."
    }

    Test-Gen1Backup $id $backup

    Title '4단계: 설치 이미지 만들기 (기기 연결 불필요, 처음엔 약 580 MB 내려받기)'
    Invoke-Tf @('gen1', 'build', $backup); if ($TfCode -ne 0) {
        Stop-Installer 'tf gen1 build 가 멈췄습니다. 기기에는 아무것도 쓰지 않았습니다. 위 메시지(서명·vendor·fstab 검사)를 확인하세요.'
    }

    Title '5단계: LineageOS 18.1 설치'
    Say '  - 기기의 결제 기능, 앱, 데이터가 모두 지워집니다.'
    Say '  - uboot·vbmeta·boot·super 를 쓰고, 쓴 내용을 다시 읽어 확인합니다.'
    Say '  - 다음에 tf 가 쓸 내용을 보여 주고 yes 입력을 한 번 더 받습니다.'
    if (-not (Ask-YesNo '  설치를 시작할까요?')) { Stop-Installer '사용자가 설치 전에 멈췄습니다. 백업과 이미지는 남아 있습니다.' }
    $out = Get-TfCheck
    if ($out -notmatch 'Rockchip\): (MaskROM|Loader)') {
        if ($connected) { Warn '기기 연결이 끊겼습니다. MaskROM 으로 다시 연결하세요.' }
        Wait-Device $id 'gen1' | Out-Null
    } elseif ($id -eq 'PLF00WH' -and $out -match 'Rockchip\): Loader') {
        Warn '순정 Loader 모드입니다. MaskROM 으로 다시 연결하세요.'
        Wait-Device $id 'gen1' | Out-Null
    } else {
        Say '  기기가 아직 연결돼 있습니다. 이어서 진행합니다.' 'Green'
    }
    Invoke-Tf @('gen1', 'install', $backup); if ($TfCode -ne 0) {
        Say ''
        Say '  설치가 끝까지 되지 않았습니다.' 'Red'
        Say '  MaskROM 으로 다시 연결한 뒤 이 프로그램의 "순정으로 되돌리기" 를 실행하면 백업을 다시 씁니다.'
        Stop-Installer 'tf gen1 install 실패'
    }

    Title '완료'
    Say '  기기가 다시 시작합니다. LineageOS 첫 부팅은 몇 분 걸릴 수 있습니다(1.5세대 약 2분).' 'Green'
    Say '  설정 화면에서 언어와 Wi-Fi 를 설정하세요. Google 앱은 들어 있지 않습니다.'
    Say "  되돌리려면: 이 프로그램 → 순정으로 되돌리기 (백업: $backup)"
}

function Invoke-Gen1Restore([hashtable]$Model) {
    Title '순정으로 되돌리기 (1·1.5세대)'
    $backups = Get-Gen1Backups
    if ($backups.Count -eq 0) { Stop-Installer "$WorkDir\backups 에 완료된 백업이 없습니다." }
    $backup = $backups[0].FullName
    Say "  사용할 백업: $backup"
    Invoke-Tf @('setup', 'gen1'); if ($TfCode -ne 0) { Stop-Installer 'tf setup gen1 실패' }
    Wait-Device $Model.Id 'gen1' | Out-Null
    $restoreArgs = @('gen1', 'restore', $backup)
    if (Ask-YesNo '  userdata 도 지울까요? (먼저 n 으로 해 보고, 순정 화면이 제대로 안 뜨면 y 로 다시)') { $restoreArgs += '--erase-userdata' }
    Invoke-Tf $restoreArgs; if ($TfCode -ne 0) { Stop-Installer 'tf gen1 restore 실패' }
    Title '완료'
    Say '  순정 영역을 다시 썼습니다. 기기가 다시 시작합니다.' 'Green'
}

function Invoke-Gen2Install {
    Title '2단계: 도구·드라이버 준비 (tf setup)'
    Invoke-Tf @('setup'); if ($TfCode -ne 0) { Stop-Installer 'tf setup 이 실패했습니다.' }

    Title '3단계: 순정 UFS 전체 백업 (약 30분, 디스크 약 32 GB)'
    Wait-Device 'PLF20WH' 'gen2' | Out-Null
    Invoke-Tf @('gen2', 'backup'); if ($TfCode -ne 0) {
        Warn '백업이 중간에 끊겼다면 EDL 로 다시 넣은 뒤 이어서 받습니다.'
        if (Ask-YesNo '  이어서 받을까요?' $true) {
            Wait-Device 'PLF20WH' 'gen2' | Out-Null
            Invoke-Tf @('gen2', 'backup', '--resume'); if ($TfCode -ne 0) { Stop-Installer 'tf gen2 backup 실패' }
        } else { Stop-Installer 'tf gen2 backup 실패' }
    }

    Title '4단계: 설치 이미지 만들기 (약 1.2 GB 내려받기)'
    Invoke-Tf @('gen2', 'build'); if ($TfCode -ne 0) { Stop-Installer 'tf gen2 build 가 멈췄습니다. 기기에는 아무것도 쓰지 않았습니다.' }

    Title '5단계: LineageOS 23.2 설치'
    Say '  2세대는 명령 하나가 끝나면 기기가 USB 에서 사라집니다. EDL 로 다시 넣어 주세요.'
    if (-not (Ask-YesNo '  설치를 시작할까요?')) { Stop-Installer '사용자가 설치 전에 멈췄습니다.' }
    Wait-Device 'PLF20WH' 'gen2' | Out-Null
    while ($true) {
        Invoke-Tf @('gen2', 'install')
        if ($TfCode -eq 0) { break }
        Warn '설치가 중간에 멈췄습니다. EDL 로 다시 넣고 같은 명령을 다시 실행하면 이어서 씁니다.'
        if (-not (Ask-YesNo '  다시 시도할까요?' $true)) { Stop-Installer 'tf gen2 install 실패' }
        Wait-Device 'PLF20WH' 'gen2' | Out-Null
    }
    Title '완료'
    Say '  USB-C 전원선을 뽑았다가 다시 꽂으세요(버튼은 누르지 않음). 약 2분 뒤 설정 화면이 뜹니다.' 'Green'
}

function Invoke-Gen2Restore {
    Title '순정으로 되돌리기 (2세대)'
    Invoke-Tf @('setup'); if ($TfCode -ne 0) { Stop-Installer 'tf setup 실패' }
    Wait-Device 'PLF20WH' 'gen2' | Out-Null
    $restoreArgs = @('gen2', 'restore')
    if (Ask-YesNo '  백업 당시 앱·데이터까지 되돌릴까요? (약 20 GB 를 써서 오래 걸립니다)') { $restoreArgs += '--with-userdata' }
    Invoke-Tf $restoreArgs; if ($TfCode -ne 0) { Stop-Installer 'tf gen2 restore 실패' }
    Title '완료'
}

# ----------------------------------------------------------------------------- 시작

Clear-Host
if (-not (Test-Path $WorkDir)) { New-Item -ItemType Directory -Path $WorkDir | Out-Null }
Write-Log '----- 시작 -----'
Title '토스 프론트 올인원 OS 설치 프로그램'
Say '  설치하면 결제 기능과 기기의 앱·데이터가 지워집니다.'
Say '  본인 소유 기기에만 쓰세요. 약정·대여 단말기라면 계약 조건부터 확인하세요.'
Say '  작업 중 생기는 고장은 직접 책임져야 합니다. 시작 전에 이 프로그램이 전체 백업을 받습니다.'
Say "  작업 폴더: $WorkDir"
Write-Host ''
Say '  어떤 작업을 할까요?' 'White'
Say '   1) LineageOS 설치 (백업 → 검사 → 이미지 → 설치)'
Say '   2) 순정으로 되돌리기'
Say '   3) 연결 상태만 확인'
$task = Ask '  번호'
if ($task -notin @('1', '2', '3')) { Stop-Installer '잘못된 선택입니다.' }

Write-Host ''
Say '  기기 모델을 고르세요. (기기 아래 라벨의 모델명. 2세대는 카드리더기가 분리형)' 'White'
Say '   1) PLF00WH  토스 프론트 1세대'
Say '   2) PLF02WH  토스 프론트 1.5세대'
Say '   3) PLF20WH  토스 프론트 2세대'
$pick = Ask '  번호'
if (-not $Models.ContainsKey($pick)) { Stop-Installer '잘못된 선택입니다.' }
$model = $Models[$pick]
Say "  선택: $($model.Id) ($($model.Name))" 'Green'

Install-Tf

switch ($task) {
    '1' { if ($model.Gen -eq 'gen1') { Invoke-Gen1Install $model } else { Invoke-Gen2Install } }
    '2' { if ($model.Gen -eq 'gen1') { Invoke-Gen1Restore $model } else { Invoke-Gen2Restore } }
    '3' {
        if ($model.Gen -eq 'gen1') { Invoke-Tf @('setup', 'gen1') } else { Invoke-Tf @('setup') }
        Wait-Device $model.Id $model.Gen | Out-Null
        Invoke-Tf @('check')
    }
}
Write-Log '----- 끝 -----'
Write-Host ''
Read-Host '창을 닫으려면 Enter 를 누르세요' | Out-Null
