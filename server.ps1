# =====================================================================
#  EXPAND - برنامج عروض الأسعار
#  سيرفر صغير بيشتغل على نفس الجهاز فقط (127.0.0.1)، بيفتح البرنامج
#  وبيحفظ العروض كملفات بمجلد "العروض المحفوظة" جوّا مجلد البرنامج.
#  بيطفي حاله لحاله بعد ما تسكّر نافذة البرنامج بكم دقيقة.
# =====================================================================
param([switch]$NoBrowser, [switch]$NoShortcut, [switch]$NoUpdate, [int]$Port = 8765, [int]$JustUpdated = 0)

$ErrorActionPreference = 'Stop'
$AppDir  = $PSScriptRoot
$Root    = Split-Path $AppDir -Parent
$SaveDir = Join-Path $Root 'العروض المحفوظة'
if (-not (Test-Path -LiteralPath $SaveDir)) { New-Item -ItemType Directory -Path $SaveDir | Out-Null }
$Utf8    = New-Object System.Text.UTF8Encoding($false)
$IdleSec = 240     # يطفي بعد 4 دقائق بدون أي طلب (النافذة بتبعت إشارة كل 20 ثانية)

function Open-App([int]$p) {
    if ($NoBrowser) { return }
    $url = "http://127.0.0.1:$p/"
    try { Start-Process -FilePath 'msedge' -ArgumentList "--app=$url" } catch { Start-Process $url }
}

# ---- اختصار بلوغو البرنامج (على سطح المكتب وجوّا مجلد البرنامج) ----
function Update-Shortcuts {
    if ($NoShortcut) { return }
    try {
        $ws  = New-Object -ComObject WScript.Shell
        $ps  = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $arg = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + (Join-Path $AppDir 'server.ps1') + '"'
        $desk = [Environment]::GetFolderPath('Desktop')
        foreach ($lnk in @((Join-Path $Root 'برنامج عروض الأسعار.lnk'), (Join-Path $desk 'عروض الأسعار - EXPAND.lnk'))) {
            $s = $ws.CreateShortcut($lnk)
            $s.TargetPath = $ps; $s.Arguments = $arg; $s.WorkingDirectory = $Root
            $s.IconLocation = (Join-Path $AppDir 'icon.ico') + ',0'
            $s.WindowStyle = 7; $s.Description = 'EXPAND - برنامج عروض الأسعار'
            $s.Save()
        }
    } catch { }
}
Update-Shortcuts

# ---- التحديث التلقائي: بيفحص GitHub كل ما ينفتح البرنامج ----
$UpdateUrl = 'https://raw.githubusercontent.com/Qasrawii986/expand-quotation/main'
if ($env:EXPAND_UPDATE_URL) { $UpdateUrl = $env:EXPAND_UPDATE_URL }   # للتجربة بس
$VerFile   = Join-Path $AppDir 'version.txt'
function Get-LocalVersion { try { return [int]([System.IO.File]::ReadAllText($VerFile).Trim()) } catch { return 0 } }
function Try-Update {
    # برجّع: 0 = ما في تحديث، 1 = تحدّث، 2 = تحدّث وتغيّر server.ps1 (لازم إعادة تشغيل)
    if ($NoUpdate) { return 0 }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $t   = [DateTime]::UtcNow.Ticks
        $man = (Invoke-WebRequest "$UpdateUrl/version.json?t=$t" -UseBasicParsing -TimeoutSec 6).Content | ConvertFrom-Json
        if ([int]$man.version -le (Get-LocalVersion)) { return 0 }
        $tmp = Join-Path $env:TEMP ('expand-update-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp | Out-Null
        $restart = $false
        foreach ($f in $man.files) {
            $name = [string]$f.name
            if ($name -notmatch '^[A-Za-z0-9_.\-]+$') { throw "bad file name" }      # أسماء ملفات بسيطة بس، بدون مسارات
            $out = Join-Path $tmp $name
            Invoke-WebRequest "$UpdateUrl/$name`?t=$t" -UseBasicParsing -TimeoutSec 30 -OutFile $out
            $hash = (Get-FileHash -LiteralPath $out -Algorithm SHA256).Hash.ToLower()
            if ($hash -ne ([string]$f.sha256).ToLower()) { throw "hash mismatch: $name" }   # الملف لازم يوصل كامل وسليم
        }
        foreach ($f in $man.files) {
            $dst = Join-Path $AppDir ([string]$f.name)
            if ($f.name -eq 'server.ps1' -and (Test-Path -LiteralPath $dst) -and
                (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash.ToLower() -ne ([string]$f.sha256).ToLower()) { $restart = $true }
            Copy-Item -LiteralPath (Join-Path $tmp ([string]$f.name)) -Destination $dst -Force
        }
        [System.IO.File]::WriteAllText($VerFile, [string][int]$man.version)
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        if ($restart) { return 2 } else { return 1 }
    } catch { return 0 }      # بلا نت أو أي مشكلة: البرنامج بيشتغل عادي بالنسخة الموجودة
}

# ---- إذا البرنامج شغّال من قبل، افتح نافذة جديدة بس ----
try {
    $r = Invoke-WebRequest "http://127.0.0.1:$Port/api/ping" -UseBasicParsing -TimeoutSec 2
    if ($r.Content -eq 'expand-ok') { Open-App $Port; exit }
} catch { }

# ---- ابحث عن منفذ فاضي ----
$listener = $null
foreach ($p in $Port..($Port + 30)) {
    try { $l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $p); $l.Start(); $listener = $l; $Port = $p; break } catch { }
}
if (-not $listener) { exit 1 }

# ---- جرّب التحديث قبل ما تفتح النافذة ----
if (-not $JustUpdated) {
    $u = Try-Update
    if ($u -eq 2) {
        # server.ps1 نفسه تغيّر: شغّل النسخة الجديدة وسكّر هاي
        $listener.Stop()
        $ps  = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $arg = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + (Join-Path $AppDir 'server.ps1') + '" -JustUpdated ' + (Get-LocalVersion) + ' -Port ' + $Port
        if ($NoBrowser) { $arg += ' -NoBrowser' }
        if ($NoShortcut) { $arg += ' -NoShortcut' }
        Start-Process -FilePath $ps -ArgumentList $arg -WindowStyle Hidden
        exit
    }
    if ($u -eq 1) { $JustUpdated = Get-LocalVersion }
}

# ---------------------------------------------------------------------
function Send($stream, [string]$code, [string]$type, [byte[]]$bytes) {
    $hdr = "HTTP/1.1 $code`r`nContent-Type: $type`r`nContent-Length: $($bytes.Length)`r`nCache-Control: no-store`r`nConnection: close`r`n`r`n"
    $h = [System.Text.Encoding]::ASCII.GetBytes($hdr)
    $stream.Write($h, 0, $h.Length)
    if ($bytes.Length) { $stream.Write($bytes, 0, $bytes.Length) }
    $stream.Flush()
}
function SendText($stream, [string]$code, [string]$text, [string]$type = 'text/plain; charset=utf-8') {
    Send $stream $code $type $Utf8.GetBytes($text)
}
function Clean-Name([string]$name) {
    foreach ($c in [System.IO.Path]::GetInvalidFileNameChars()) { $name = $name.Replace([string]$c, ' ') }
    $name = ($name -replace '\s+', ' ').Trim()
    if (-not $name.ToLower().EndsWith('.json')) { $name += '.json' }
    return $name
}
function Files-Of([string]$no) {
    Get-ChildItem -LiteralPath $SaveDir -Filter '*.json' -File | Where-Object { $_.Name.StartsWith("$no - ") -or $_.Name -eq "$no.json" }
}

function Handle($client) {
    $client.ReceiveTimeout = 3000
    $stream = $client.GetStream()
    $buf = New-Object byte[] 65536
    $ms  = New-Object System.IO.MemoryStream
    $headEnd = -1
    while ($headEnd -lt 0) {
        $n = $stream.Read($buf, 0, $buf.Length)
        if ($n -le 0) { return }
        $ms.Write($buf, 0, $n)
        $headEnd = [System.Text.Encoding]::ASCII.GetString($ms.ToArray()).IndexOf("`r`n`r`n")
        if ($ms.Length -gt 1MB) { return }
    }
    $all   = $ms.ToArray()
    $head  = [System.Text.Encoding]::ASCII.GetString($all, 0, $headEnd)
    $lines = $head -split "`r`n"
    $parts = $lines[0] -split ' '
    $method = $parts[0]; $path = ($parts[1] -split '\?')[0]
    $hdrs = @{}
    foreach ($ln in $lines[1..($lines.Length - 1)]) { $i = $ln.IndexOf(':'); if ($i -gt 0) { $hdrs[$ln.Substring(0, $i).Trim().ToLower()] = $ln.Substring($i + 1).Trim() } }

    # يقبل بس طلبات من نفس الجهاز ومن البرنامج نفسه
    $hostOk = $hdrs['host'] -in @("127.0.0.1:$Port", "localhost:$Port")
    if (-not $hostOk) { SendText $stream '403 Forbidden' 'forbidden'; return }

    $len  = 0; if ($hdrs['content-length']) { $len = [int]$hdrs['content-length'] }
    $body = New-Object System.IO.MemoryStream
    $body.Write($all, $headEnd + 4, $all.Length - $headEnd - 4)
    while ($body.Length -lt $len) { $n = $stream.Read($buf, 0, $buf.Length); if ($n -le 0) { break }; $body.Write($buf, 0, $n) }
    $text = $Utf8.GetString($body.ToArray())

    if ($method -eq 'POST' -and $hdrs['x-expand'] -ne '1') { SendText $stream '403 Forbidden' 'forbidden'; return }

    try {
    switch ("$method $path") {
        'GET /' {
            Send $stream '200 OK' 'text/html; charset=utf-8' ([System.IO.File]::ReadAllBytes((Join-Path $AppDir 'EXPAND_Quotation.html'))); break }
        'GET /api/ping' { SendText $stream '200 OK' 'expand-ok'; break }
        'GET /api/version' {
            SendText $stream '200 OK' ('{"version":' + (Get-LocalVersion) + ',"updated":' + $(if ($JustUpdated) { 'true' } else { 'false' }) + '}') 'application/json; charset=utf-8'
            $script:JustUpdated = 0; break }
        'GET /api/list' {
            $items = New-Object System.Collections.Generic.List[string]
            foreach ($f in (Get-ChildItem -LiteralPath $SaveDir -Filter '*.json' -File)) {
                try {
                    $json = [System.IO.File]::ReadAllText($f.FullName, $Utf8)
                    $null = $json | ConvertFrom-Json          # تأكد إنه الملف سليم
                    $items.Add('{"file":' + (ConvertTo-Json $f.Name -Compress) + ',"q":' + $json + '}')
                } catch { }
            }
            SendText $stream '200 OK' ('[' + ($items -join ',') + ']') 'application/json; charset=utf-8'; break }
        'POST /api/save' {
            $req  = $text | ConvertFrom-Json
            $no   = [string]$req.no
            $name = Clean-Name ([string]$req.name)
            [System.IO.File]::WriteAllText((Join-Path $SaveDir $name), [string]$req.content, $Utf8)
            # إذا تغيّر اسم العميل، احذف الملف القديم لنفس العرض
            Files-Of $no | Where-Object { $_.Name -ne $name } | Remove-Item -Force
            SendText $stream '200 OK' 'ok'; break }
        'POST /api/delete' {
            $req = $text | ConvertFrom-Json
            Files-Of ([string]$req.no) | Remove-Item -Force
            SendText $stream '200 OK' 'ok'; break }
        'POST /api/open-folder' { Start-Process explorer.exe -ArgumentList "`"$SaveDir`""; SendText $stream '200 OK' 'ok'; break }
        default { SendText $stream '404 Not Found' 'not found' }
    }
    } catch { SendText $stream '500 Internal Server Error' $_.Exception.Message }
}

Open-App $Port
$last = Get-Date
try {
    while ($true) {
        if (-not $listener.Pending()) {
            Start-Sleep -Milliseconds 40
            if (((Get-Date) - $last).TotalSeconds -gt $IdleSec) { break }
            continue
        }
        $client = $listener.AcceptTcpClient()
        try { Handle $client } catch { } finally { $client.Close() }
        $last = Get-Date
    }
} finally { $listener.Stop() }
