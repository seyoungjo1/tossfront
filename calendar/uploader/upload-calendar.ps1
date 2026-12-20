# 토스 프론트 일정판용 올리기 — dswcal 이 저장한 CustomEventList.json 을 Firebase Realtime Database 에 올린다.
#
#   <path>.json      {data: "<CustomEventList.json 원문>", hash, updatedAt, count}   ← 내용이 바뀌었을 때만
#   <path>Meta.json  {hash, updatedAt, checkedAt, count}                          ← 매번 (몇십 바이트)
#
# 일정판은 Meta 만 1분마다 보고, hash 가 바뀌었을 때만 큰 데이터를 받는다 → 빨리 바뀌고 전송량은 적다.
# 같은 폴더에 tv_upload.bat(TV relay 폴더 올리기)이 있으면 끝에 이어서 부른다 (dswcal 의 '받은 뒤 실행' 칸이 하나뿐이라서).
#
# 쓰기 인증 두 가지:
#   pw     : 본문에 _pw 를 넣는다 (cost-analyzer 와 같은 보안 규칙). 단 _pw 가 데이터에 같이 저장된다 — 읽기가 공개면 보인다.
#   secret : 주소에 ?auth=<데이터베이스 비밀> (Firebase 콘솔 → 프로젝트 설정 → 서비스 계정 → 데이터베이스 비밀). 데이터에 남지 않는다.
# 비밀번호·비밀은 upload-calendar.key 에 Windows DPAPI 로 암호화해 둔다 (이 PC 의 이 Windows 계정에서만 풀림).
# 시험용: 환경 변수 CAL_UPLOAD_SECRET 가 있으면 그것을 쓴다.

$ErrorActionPreference = 'Stop'
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$Quiet = $args -contains '/q'
$Setup = $args -contains '-Setup' -or $args -contains '/setup'
$Force = $args -contains '-Force' -or $args -contains '/force'
$ConfigPath = Join-Path $Here 'upload-calendar.json'
$KeyPath = Join-Path $Here 'upload-calendar.key'
$LastPath = Join-Path $Here '.last-upload'
$LogPath = Join-Path $Here 'upload-calendar.log'
$DataPath = Join-Path $Here 'CustomEventList.json'
if ($env:CAL_UPLOAD_FILE) { $DataPath = $env:CAL_UPLOAD_FILE }
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

function Say([string]$m) {
  Write-Host $m
  try {
    Add-Content -LiteralPath $LogPath -Value ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ' + $m) -Encoding UTF8
    $lines = @(Get-Content -LiteralPath $LogPath -Encoding UTF8)
    if ($lines.Count -gt 400) { Set-Content -LiteralPath $LogPath -Value $lines[-200..-1] -Encoding UTF8 }
  } catch { }
}

function Save-Secret([string]$plain) {
  $sec = ConvertTo-SecureString $plain -AsPlainText -Force
  Set-Content -LiteralPath $KeyPath -Value (ConvertFrom-SecureString $sec) -Encoding ASCII
}
function Get-Secret {
  if ($env:CAL_UPLOAD_SECRET) { return $env:CAL_UPLOAD_SECRET }
  if (-not (Test-Path -LiteralPath $KeyPath)) { return $null }
  $sec = ConvertTo-SecureString ((Get-Content -LiteralPath $KeyPath -Raw).Trim())
  $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
  try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
}

function Load-Config {
  if (-not (Test-Path -LiteralPath $ConfigPath)) { return $null }
  return Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
}

function Run-Setup {
  $old = Load-Config
  $defDb = if ($old) { $old.db } else { '' }
  $defPath = if ($old) { $old.path } else { 'dswcal/calendar' }
  Write-Host ''
  Write-Host '토스 프론트 일정판 올리기 설정 (처음 한 번)'
  $db = Read-Host ("Firebase Realtime Database 주소 (예: https://<프로젝트>-default-rtdb.asia-southeast1.firebasedatabase.app)" + $(if ($defDb) { " [$defDb]" } else { '' }))
  if (-not $db) { $db = $defDb }
  $db = $db.Trim().TrimEnd('/')
  if ($db -notmatch '^https://') { throw 'https:// 로 시작하는 주소를 넣어 주세요' }
  $path = Read-Host "올릴 경로 [$defPath]"
  if (-not $path) { $path = $defPath }
  $path = $path.Trim().Trim('/')
  if ($path -notmatch '^[A-Za-z0-9_\-/]+$') { throw '경로는 영문·숫자·_·-·/ 만 쓸 수 있습니다' }
  Write-Host '쓰기 인증: 1 = _pw 비밀번호 (cost-analyzer 와 같은 규칙)   2 = 데이터베이스 비밀(auth)'
  $m = Read-Host '번호 [1]'
  $mode = if ($m -eq '2') { 'secret' } else { 'pw' }
  $s = Read-Host -AsSecureString ($(if ($mode -eq 'pw') { '_pw 비밀번호' } else { '데이터베이스 비밀' }))
  $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)
  try { $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
  if (-not $plain) { throw '비밀번호가 비었습니다' }
  Save-Secret $plain
  $cfg = [ordered]@{ db = $db; path = $path; mode = $mode; next = 'tv_upload.bat' }
  Set-Content -LiteralPath $ConfigPath -Value ($cfg | ConvertTo-Json) -Encoding UTF8
  Remove-Item -LiteralPath $LastPath -ErrorAction SilentlyContinue
  Write-Host '저장했습니다. 일정판 [설정]의 일정 데이터 주소에는 다음을 넣으세요:'
  Write-Host ("  $db/$path.json")
  Write-Host ''
}

function Put-Json([string]$url, $obj) {
  $json = $obj | ConvertTo-Json -Depth 5 -Compress
  $bytes = [Text.Encoding]::UTF8.GetBytes($json)
  $wait = 2
  for ($i = 1; $i -le 3; $i++) {
    try {
      $r = Invoke-WebRequest -UseBasicParsing -Method Put -Uri $url -Body $bytes -ContentType 'application/json; charset=utf-8' -TimeoutSec 60
      return $r.StatusCode
    } catch {
      $code = $null
      try { $code = [int]$_.Exception.Response.StatusCode } catch { }
      if ($code -eq 401 -or $code -eq 403) { throw "Firebase 가 쓰기를 거절했습니다 ($code) — 비밀번호와 보안 규칙(이 경로의 쓰기 허용)을 확인하세요" }
      if ($i -eq 3) { throw "올리지 못했습니다: $($_.Exception.Message)" }
      Start-Sleep -Seconds $wait; $wait *= 2
    }
  }
}

function Call-Next($cfg) {
  $name = if ($cfg -and $cfg.next) { [string]$cfg.next } else { 'tv_upload.bat' }
  $p = Join-Path $Here $name
  if (-not (Test-Path -LiteralPath $p)) { return 0 }
  Say "이어서 $name 실행"
  & cmd.exe /d /c "call `"$p`" /q"
  $rc = $LASTEXITCODE
  Say "$name 끝 (종료 코드 $rc)"
  return $rc
}

$rc = 0
$cfg = $null
try {
  $cfg = Load-Config
  if ($Setup -or -not $cfg -or -not (Get-Secret)) {
    if ($Quiet) { throw '설정이 없습니다. upload-calendar.bat 을 한 번 더블클릭해 Firebase 주소와 비밀번호를 넣어 주세요' }
    Run-Setup
    $cfg = Load-Config
  }
  if (-not (Test-Path -LiteralPath $DataPath)) { throw "같은 폴더에 CustomEventList.json 이 없습니다: $DataPath" }
  $raw = [IO.File]::ReadAllText($DataPath, [Text.Encoding]::UTF8)
  if ($raw.Length -gt 0 -and $raw[0] -eq [char]0xFEFF) { $raw = $raw.Substring(1) }
  try { $doc = $raw | ConvertFrom-Json } catch { throw 'CustomEventList.json 이 JSON 이 아닙니다 (로그인 화면이 저장됐을 수 있습니다) — 올리지 않습니다' }
  if ($null -eq $doc.viewentry) { throw 'CustomEventList.json 에 viewentry 가 없습니다 — 올리지 않습니다' }
  $count = @($doc.viewentry).Count
  $hash = (Get-FileHash -LiteralPath $DataPath -Algorithm SHA256).Hash.ToLower()
  $now = [long]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
  $secret = Get-Secret
  $base = $cfg.db.TrimEnd('/') + '/' + $cfg.path.Trim('/')
  $q = if ($cfg.mode -eq 'secret') { '?auth=' + [Uri]::EscapeDataString($secret) } else { '' }
  $last = if (Test-Path -LiteralPath $LastPath) { (Get-Content -LiteralPath $LastPath -Raw).Trim() } else { '' }
  $lastHash, $lastAt = ($last + '|').Split('|')[0..1]
  $updatedAt = $now
  if ($Force -or $lastHash -ne $hash) {
    $body = [ordered]@{ data = $raw; hash = $hash; updatedAt = $now; count = $count }
    if ($cfg.mode -ne 'secret') { $body = [ordered]@{ _pw = $secret } + $body }
    Put-Json ($base + '.json' + $q) $body | Out-Null
    Set-Content -LiteralPath $LastPath -Value ($hash + '|' + $now) -Encoding ASCII
    Say ("일정 $count 건을 올렸습니다 ({0:N0} 바이트)" -f [Text.Encoding]::UTF8.GetByteCount($raw))
  } else {
    if ($lastAt) { $updatedAt = [long]$lastAt }
    Say "일정 내용이 그대로라 큰 데이터는 올리지 않았습니다 ($count 건)"
  }
  $meta = [ordered]@{ hash = $hash; updatedAt = $updatedAt; checkedAt = $now; count = $count }
  if ($cfg.mode -ne 'secret') { $meta = [ordered]@{ _pw = $secret } + $meta }
  Put-Json ($base + 'Meta.json' + $q) $meta | Out-Null
} catch {
  Say ('중단: ' + $_.Exception.Message)
  $rc = 1
}
$n = Call-Next $cfg
if ($rc -eq 0 -and $n -ne 0) { $rc = $n }
exit $rc
