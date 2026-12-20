# Ollama 모델 정리 프로그램
#
# 이 PC 에서만 열리는 작은 웹 서버(localhost)를 띄우고 브라우저로 index.html 을 연다.
# 모델 목록과 삭제는 Ollama 의 공식 API(/api/tags, /api/delete)로 한다. 파일을 직접 지우지 않는다.
# 다른 웹사이트가 삭제 요청을 보내지 못하도록, 페이지에 넣은 일회용 토큰이 있어야 API 가 동작한다.
#
# Windows PowerShell 5.1 에서 돌도록 PowerShell 7 전용 문법은 쓰지 않는다. UTF-8(BOM) 으로 저장한다.

param(
    [int]$Port = 8765,
    [switch]$NoBrowser,       # 시험용: 브라우저를 열지 않는다
    [string]$OllamaUrl = ''
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }

if (-not $OllamaUrl) {
    $OllamaUrl = 'http://127.0.0.1:11434'
    if ($env:OLLAMA_HOST) {
        $h = $env:OLLAMA_HOST -replace '^0\.0\.0\.0', '127.0.0.1'
        $OllamaUrl = if ($h -match '^https?://') { $h } else { "http://$h" }
    }
}
$OllamaUrl = $OllamaUrl.TrimEnd('/')
$Token = [guid]::NewGuid().ToString('N')
$Utf8 = New-Object System.Text.UTF8Encoding($false)
$Html = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'index.html'), $Utf8).Replace('{{TOKEN}}', $Token)

function Get-ModelsDir {
    if ($env:OLLAMA_MODELS) { return $env:OLLAMA_MODELS }
    $home_ = if ($env:USERPROFILE) { $env:USERPROFILE } else { $env:HOME }
    return (Join-Path (Join-Path $home_ '.ollama') 'models')
}

function Get-Disk([string]$Path) {
    try {
        $p = $Path
        while ($p -and -not (Test-Path $p)) { $p = Split-Path $p -Parent }
        if (-not $p) { $p = [IO.Path]::GetTempPath() }
        $root = [IO.Path]::GetPathRoot((Resolve-Path $p).Path)
        $d = New-Object IO.DriveInfo($root)
        return @{ name = $d.Name.TrimEnd('\'); free = $d.AvailableFreeSpace; total = $d.TotalSize }
    } catch { return $null }
}

function Test-Ollama {
    try { $null = Invoke-RestMethod -Uri "$OllamaUrl/api/tags" -TimeoutSec 3; return $true } catch { return $false }
}

# Ollama 서버가 꺼져 있으면 켠다 (트레이 앱이 꺼져 있는 경우)
function Start-OllamaIfNeeded {
    if (Test-Ollama) { return $true }
    $exe = $null
    $c = Get-Command ollama -ErrorAction SilentlyContinue
    if ($c) { $exe = $c.Source }
    elseif ($env:LOCALAPPDATA -and (Test-Path "$env:LOCALAPPDATA\Programs\Ollama\ollama.exe")) { $exe = "$env:LOCALAPPDATA\Programs\Ollama\ollama.exe" }
    if (-not $exe) { return $false }
    Write-Host '  Ollama 가 꺼져 있어서 켭니다...'
    try {
        if ($IsLinux -or $IsMacOS) { Start-Process -FilePath $exe -ArgumentList 'serve' | Out-Null }
        else { Start-Process -FilePath $exe -ArgumentList 'serve' -WindowStyle Hidden | Out-Null }
    } catch { return $false }
    for ($i = 0; $i -lt 20; $i++) { Start-Sleep -Milliseconds 500; if (Test-Ollama) { return $true } }
    return $false
}

function Get-State {
    $dir = Get-ModelsDir
    $state = @{ ollama = $false; models = @(); modelsDir = $dir; disk = (Get-Disk $dir); error = '' }
    try {
        $tags = Invoke-RestMethod -Uri "$OllamaUrl/api/tags" -TimeoutSec 10
        $state.ollama = $true
        $list = @()
        foreach ($m in @($tags.models)) {
            if ($null -eq $m) { continue }
            $d = $m.details
            $list += @{
                name     = [string]$m.name
                size     = [double]$m.size
                modified = [string]$m.modified_at
                family   = if ($d) { [string]$d.family } else { '' }
                params   = if ($d) { [string]$d.parameter_size } else { '' }
                quant    = if ($d) { [string]$d.quantization_level } else { '' }
            }
        }
        $state.models = $list
    } catch {
        $state.error = 'Ollama 에 연결하지 못했습니다 (' + $OllamaUrl + '). Ollama 앱을 켠 뒤 새로고침하세요.'
    }
    return $state
}

function Remove-Models($names) {
    $results = @()
    foreach ($n in @($names)) {
        $name = [string]$n
        if (-not $name -or $name.Length -gt 300) { continue }
        try {
            $body = @{ model = $name; name = $name } | ConvertTo-Json -Compress
            $null = Invoke-RestMethod -Uri "$OllamaUrl/api/delete" -Method Delete -Body ([Text.Encoding]::UTF8.GetBytes($body)) -ContentType 'application/json' -TimeoutSec 120
            $results += @{ name = $name; ok = $true }
            Write-Host "  지움: $name" -ForegroundColor Green
        } catch {
            $results += @{ name = $name; ok = $false; error = $_.Exception.Message }
            Write-Host "  실패: $name ($($_.Exception.Message))" -ForegroundColor Yellow
        }
    }
    return @{ results = $results }
}

function Send([System.Net.HttpListenerResponse]$res, [int]$code, [string]$type, [string]$text) {
    $bytes = $Utf8.GetBytes($text)
    $res.StatusCode = $code
    $res.ContentType = $type
    $res.Headers['Cache-Control'] = 'no-store'
    $res.Headers['X-Content-Type-Options'] = 'nosniff'
    $res.ContentLength64 = $bytes.Length
    $res.OutputStream.Write($bytes, 0, $bytes.Length)
    $res.OutputStream.Close()
}

# ----------------------------------------------------------------------------- 시작

Write-Host ''
Write-Host '  Ollama 모델 정리 프로그램' -ForegroundColor Cyan
if (-not (Start-OllamaIfNeeded)) { Write-Host '  Ollama 를 찾거나 켜지 못했습니다. 화면에서 상태를 확인하세요.' -ForegroundColor Yellow }

$listener = $null
for ($p = $Port; $p -lt $Port + 20; $p++) {
    $l = New-Object System.Net.HttpListener
    $l.Prefixes.Add("http://localhost:$p/")
    try { $l.Start(); $listener = $l; $Port = $p; break } catch { $l.Close() }
}
if (-not $listener) { Write-Host '  웹 화면을 띄울 포트를 찾지 못했습니다.' -ForegroundColor Red; Read-Host 'Enter' | Out-Null; exit 1 }

$url = "http://localhost:$Port/"
Write-Host "  화면 주소: $url"
Write-Host '  이 창을 닫으면 정리 프로그램이 끝납니다.' -ForegroundColor DarkGray
if (-not $NoBrowser) { try { Start-Process $url } catch { Write-Host "  브라우저를 열지 못했습니다. 주소창에 $url 을 입력하세요." } }

try {
    while ($listener.IsListening) {
        $ctx = $listener.GetContext()
        $req = $ctx.Request; $res = $ctx.Response
        try {
            $path = $req.Url.AbsolutePath
            # 다른 사이트에서 온 요청 막기: localhost 로 들어온 요청만, API 는 토큰이 있어야 한다
            if ($req.Url.Host -ne 'localhost') { Send $res 403 'text/plain; charset=utf-8' 'forbidden'; continue }
            if ($path -eq '/' -and $req.HttpMethod -eq 'GET') { Send $res 200 'text/html; charset=utf-8' $Html; continue }
            if ($path.StartsWith('/api/')) {
                if ($req.Headers['X-Token'] -ne $Token) { Send $res 403 'application/json' '{"error":"token"}'; continue }
                if ($path -eq '/api/state' -and $req.HttpMethod -eq 'GET') {
                    Send $res 200 'application/json; charset=utf-8' (Get-State | ConvertTo-Json -Depth 6 -Compress); continue
                }
                if ($path -eq '/api/delete' -and $req.HttpMethod -eq 'POST') {
                    $reader = New-Object IO.StreamReader($req.InputStream, $Utf8)
                    $body = $reader.ReadToEnd() | ConvertFrom-Json
                    Send $res 200 'application/json; charset=utf-8' (Remove-Models $body.names | ConvertTo-Json -Depth 6 -Compress); continue
                }
            }
            Send $res 404 'text/plain; charset=utf-8' 'not found'
        } catch {
            try { Send $res 500 'application/json; charset=utf-8' (@{ error = $_.Exception.Message } | ConvertTo-Json -Compress) } catch { }
        }
    }
} finally {
    $listener.Stop(); $listener.Close()
}
