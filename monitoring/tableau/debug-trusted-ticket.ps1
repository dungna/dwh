# =============================================================================
# F88 - Debug Tableau Trusted Ticket trên server report.f88.vn
# =============================================================================
# Chạy script này trên Windows Server chạy report.f88.vn
# Run as: Administrator hoặc IIS AppPool identity
#
# Usage:
#   .\debug-trusted-ticket.ps1
#   .\debug-trusted-ticket.ps1 -TableauUrl "https://bi.f88.vn" -TableauUser "report"
# =============================================================================

param(
    [string]$TableauUrl   = "https://bi.f88.vn",
    [string]$TableauUser  = "report",
    [string]$TargetSite   = "",
    [string]$ViewPath     = "/views/QLKDTrackingKPI/ngnhp",
    [switch]$Verbose
)

$separator = "=" * 70

function Write-Section($title) {
    Write-Host ""
    Write-Host $separator -ForegroundColor Cyan
    Write-Host "  $title" -ForegroundColor Cyan
    Write-Host $separator -ForegroundColor Cyan
}

function Write-OK($msg)   { Write-Host "  [OK]  $msg" -ForegroundColor Green }
function Write-FAIL($msg) { Write-Host "  [FAIL] $msg" -ForegroundColor Red }
function Write-WARN($msg) { Write-Host "  [WARN] $msg" -ForegroundColor Yellow }
function Write-INFO($msg) { Write-Host "  [INFO] $msg" -ForegroundColor White }

Add-Type -AssemblyName System.Net.Http
Add-Type -AssemblyName System.Net

$trustedEndpoint = "$TableauUrl/trusted"
$report = @{}

# =============================================================================
# SECTION 1: Thông tin server hiện tại
# =============================================================================
Write-Section "1. THONG TIN SERVER DANG CHAY SCRIPT"

$serverName   = $env:COMPUTERNAME
$serverIP     = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notmatch "^127\." -and $_.PrefixOrigin -ne "WellKnown" } | Select-Object -ExpandProperty IPAddress) -join ", "
$osVersion    = (Get-WmiObject Win32_OperatingSystem).Caption
$dotnetVer    = [System.Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()
$psVersion    = $PSVersionTable.PSVersion

Write-INFO "Hostname   : $serverName"
Write-INFO "IP(s)      : $serverIP"
Write-INFO "OS         : $osVersion"
Write-INFO ".NET CLR   : $dotnetVer"
Write-INFO "PowerShell : $psVersion"
Write-INFO "Run as     : $([System.Security.Principal.WindowsIdentity]::GetCurrent().Name)"

$report["server_hostname"] = $serverName
$report["server_ips"]      = $serverIP

# =============================================================================
# SECTION 2: DNS resolution của bi.f88.vn
# =============================================================================
Write-Section "2. DNS RESOLUTION: $TableauUrl"

try {
    $uri        = [System.Uri]$TableauUrl
    $hostname   = $uri.Host
    $dnsResult  = [System.Net.Dns]::GetHostEntry($hostname)
    $resolvedIPs = $dnsResult.AddressList | ForEach-Object { $_.ToString() }
    Write-INFO "Hostname  : $hostname"
    Write-INFO "Resolves to:"
    $resolvedIPs | ForEach-Object { Write-INFO "  -> $_" }
    $report["dns_resolved"] = $resolvedIPs -join ", "

    # Kiểm tra Cloudflare
    $cfRanges = @("104.16.", "104.17.", "104.18.", "104.19.", "104.20.", "104.21.", "104.22.", "104.23.", "104.24.", "104.25.", "172.64.", "172.65.", "172.66.", "172.67.", "172.68.")
    $isCF = $resolvedIPs | Where-Object { foreach ($range in $cfRanges) { if ($_ -like "$range*") { return $true } } }
    if ($isCF) {
        Write-WARN "$hostname dang dung Cloudflare proxy (IP: $($resolvedIPs -join ', '))"
        Write-WARN "→ Server nay se thay IP Cloudflare khi nhan request, khong phai IP that cua report server"
        $report["behind_cloudflare"] = "YES"
    } else {
        Write-OK "$hostname KHONG qua Cloudflare proxy"
        $report["behind_cloudflare"] = "NO"
    }
} catch {
    Write-FAIL "DNS resolution failed: $_"
    $report["dns_error"] = $_.Exception.Message
}

# =============================================================================
# SECTION 3: Kiem tra TCP connectivity
# =============================================================================
Write-Section "3. TCP CONNECTIVITY -> $TableauUrl :443"

try {
    $tcpClient = New-Object System.Net.Sockets.TcpClient
    $asyncResult = $tcpClient.BeginConnect($hostname, 443, $null, $null)
    $success = $asyncResult.AsyncWaitHandle.WaitOne(5000)
    if ($success -and $tcpClient.Connected) {
        Write-OK "TCP port 443 OPEN - co the ket noi"
        $tcpClient.Close()
        $report["tcp_443"] = "OPEN"
    } else {
        Write-FAIL "TCP port 443 CLOSED hoac timeout (5s)"
        $report["tcp_443"] = "CLOSED"
    }
} catch {
    Write-FAIL "TCP connect error: $($_.Exception.Message)"
    $report["tcp_443"] = "ERROR: $($_.Exception.Message)"
}

# =============================================================================
# SECTION 4: Kiem tra SSL Certificate cua bi.f88.vn
# =============================================================================
Write-Section "4. SSL CERTIFICATE: $hostname"

try {
    $tcpClient2  = New-Object System.Net.Sockets.TcpClient($hostname, 443)
    $netStream   = $tcpClient2.GetStream()
    $sslStream   = New-Object System.Net.Security.SslStream(
        $netStream, $false,
        [System.Net.Security.RemoteCertificateValidationCallback]{ param($s,$c,$ch,$e) return $true }
    )
    $sslStream.AuthenticateAsClient($hostname)
    $remoteCert  = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($sslStream.RemoteCertificate)

    Write-INFO "Subject    : $($remoteCert.Subject)"
    Write-INFO "Issuer     : $($remoteCert.Issuer)"
    Write-INFO "Valid from : $($remoteCert.NotBefore)"
    Write-INFO "Valid to   : $($remoteCert.NotAfter)"
    Write-INFO "Thumbprint : $($remoteCert.Thumbprint)"
    Write-INFO "SSL Proto  : $($sslStream.SslProtocol)"

    $selfSigned = ($remoteCert.Subject -eq $remoteCert.Issuer)
    $now        = Get-Date
    $expired    = ($remoteCert.NotAfter -lt $now)
    $notYet     = ($remoteCert.NotBefore -gt $now)
    $expiresDays = ($remoteCert.NotAfter - $now).Days

    if ($selfSigned) {
        Write-FAIL "SELF-SIGNED certificate → .NET se reject neu khong bypass SSL!"
        $report["cert_selfsigned"] = "YES"
    } else {
        Write-OK "Certificate duoc ky boi CA: $($remoteCert.Issuer)"
        $report["cert_selfsigned"] = "NO"
    }

    if ($expired) {
        Write-FAIL "Certificate da HET HAN ($($remoteCert.NotAfter)) → SSL handshake se fail!"
        $report["cert_expired"] = "YES"
    } elseif ($notYet) {
        Write-FAIL "Certificate CHUA CO HIEU LUC ($($remoteCert.NotBefore))"
        $report["cert_expired"] = "NOT_YET"
    } else {
        Write-OK "Certificate con hieu luc, het han sau $expiresDays ngay ($($remoteCert.NotAfter))"
        $report["cert_expired"] = "NO"
        $report["cert_days_remaining"] = $expiresDays
    }

    # Kiem tra chain trust
    $chain = New-Object System.Security.Cryptography.X509Certificates.X509Chain
    $chainValid = $chain.Build($remoteCert)
    if ($chainValid) {
        Write-OK "Certificate chain VALID - server nay trust CA nay"
        $report["cert_chain_trusted"] = "YES"
    } else {
        Write-FAIL "Certificate chain INVALID!"
        $chain.ChainStatus | ForEach-Object {
            Write-FAIL "  Chain error: $($_.StatusInformation.Trim())"
        }
        $report["cert_chain_trusted"] = "NO - " + ($chain.ChainStatus | ForEach-Object { $_.StatusInformation.Trim() }) -join "; "
    }

    $sslStream.Close(); $tcpClient2.Close()

} catch {
    Write-FAIL "SSL cert check failed: $($_.Exception.Message)"
    if ($_.Exception.InnerException) {
        Write-FAIL "Inner: $($_.Exception.InnerException.Message)"
    }
    $report["cert_check_error"] = $_.Exception.Message
}

# =============================================================================
# SECTION 5: Test goi /trusted STRICT SSL (khong bypass)
# =============================================================================
Write-Section "5. TEST /trusted STRICT SSL (khong bypass - day la dieu server HIEN DANG LAM)"

$t0 = Get-Date
try {
    $handlerStrict = New-Object System.Net.Http.HttpClientHandler
    # KHONG set ServerCertificateCustomValidationCallback = strict mode
    $clientStrict  = New-Object System.Net.Http.HttpClient($handlerStrict)
    $clientStrict.Timeout = [TimeSpan]::FromSeconds(10)

    $bodyContent = New-Object System.Net.Http.StringContent(
        "username=$TableauUser&target_site=$TargetSite",
        [System.Text.Encoding]::UTF8,
        "application/x-www-form-urlencoded"
    )
    $responseStrict = $clientStrict.PostAsync($trustedEndpoint, $bodyContent).Result
    $ticketStrict   = $responseStrict.Content.ReadAsStringAsync().Result
    $elapsed        = (Get-Date) - $t0

    Write-INFO "HTTP Status : $($responseStrict.StatusCode)"
    Write-INFO "Elapsed     : $($elapsed.TotalMilliseconds) ms"
    Write-INFO "Response    : $ticketStrict"

    if ($ticketStrict -eq "-1") {
        Write-FAIL "Ticket = -1 → IP cua server nay ($serverIP) KHONG co trong wgserver.trusted_hosts"
        Write-FAIL "NGUYEN NHAN CHINH: them IP nay vao trusted_hosts tren TSM"
        $report["strict_ssl_ticket"] = "-1 (IP not whitelisted)"
    } elseif ($ticketStrict -match "^[a-zA-Z0-9+/=_-]+$" -and $ticketStrict.Length -gt 20) {
        Write-OK "Ticket hop le: $ticketStrict"
        Write-OK "Strict SSL OK, IP duoc whitelist"
        $report["strict_ssl_ticket"] = "VALID: $ticketStrict"
    } else {
        Write-FAIL "Ticket bat thuong: $ticketStrict"
        Write-FAIL "Day co the la error message bi nhung vao ticket!"
        $report["strict_ssl_ticket"] = "INVALID: $ticketStrict"
    }
} catch {
    $elapsed = (Get-Date) - $t0
    Write-FAIL "Exception sau $($elapsed.TotalMilliseconds) ms: $($_.Exception.Message)"
    if ($_.Exception.InnerException) {
        Write-FAIL "Inner: $($_.Exception.InnerException.Message)"
        if ($_.Exception.InnerException.InnerException) {
            Write-FAIL "Inner2: $($_.Exception.InnerException.InnerException.Message)"
        }
    }
    # Kiem tra co phai SSL error khong
    $errMsg = $_.Exception.ToString()
    if ($errMsg -match "SSL|TLS|trust|certificate|handshake") {
        Write-FAIL "→ DAY CHINH LA BUG: SSL/TLS error khi goi /trusted"
        Write-FAIL "→ Error nay duoc 'usef' lam ticket → dua vao iframe URL"
        $report["strict_ssl_error"] = "SSL_ERROR: $($_.Exception.Message)"
    }
    $report["strict_ssl_exception"] = $_.Exception.Message
}

# =============================================================================
# SECTION 6: Test goi /trusted BYPASS SSL
# =============================================================================
Write-Section "6. TEST /trusted BYPASS SSL (kiem tra neu fix nhu nay thi het loi)"

try {
    $handlerBypass = New-Object System.Net.Http.HttpClientHandler
    $handlerBypass.ServerCertificateCustomValidationCallback = [System.Net.Http.HttpClientHandler]::DangerousAcceptAnyServerCertificateValidator
    $clientBypass  = New-Object System.Net.Http.HttpClient($handlerBypass)
    $clientBypass.Timeout = [TimeSpan]::FromSeconds(10)

    $bodyContent2 = New-Object System.Net.Http.StringContent(
        "username=$TableauUser&target_site=$TargetSite",
        [System.Text.Encoding]::UTF8,
        "application/x-www-form-urlencoded"
    )
    $t1 = Get-Date
    $responseBypass = $clientBypass.PostAsync($trustedEndpoint, $bodyContent2).Result
    $ticketBypass   = $responseBypass.Content.ReadAsStringAsync().Result
    $elapsed2       = (Get-Date) - $t1

    Write-INFO "HTTP Status : $($responseBypass.StatusCode)"
    Write-INFO "Elapsed     : $($elapsed2.TotalMilliseconds) ms"
    Write-INFO "Response    : $ticketBypass"

    if ($ticketBypass -eq "-1") {
        Write-FAIL "Ticket = -1 → IP van khong whitelist du da bypass SSL"
        Write-FAIL "Them IP '$serverIP' vao wgserver.trusted_hosts tren TSM"
        $report["bypass_ssl_ticket"] = "-1"
    } elseif ($ticketBypass -match "^[a-zA-Z0-9+/=_-]+$" -and $ticketBypass.Length -gt 20) {
        Write-OK "Bypass SSL → Ticket HOP LE: $ticketBypass"
        Write-OK "FIX: Them DangerousAcceptAnyServerCertificateValidator vao HttpClientHandler trong code iERP"
        Write-OK "HOAC: Import cert cua bi.f88.vn vao Trusted Root tren server nay"
        $report["bypass_ssl_ticket"] = "VALID: $ticketBypass"

        # Thu dung ticket nay de verify
        Write-INFO "=> Thu dung ticket vua lay..."
        Start-Sleep -Milliseconds 500
        $viewUrl = "$TableauUrl/trusted/$ticketBypass$ViewPath"
        try {
            $testResp = $clientBypass.GetAsync($viewUrl).Result
            Write-INFO "Redeem ticket - HTTP: $($testResp.StatusCode) ($($testResp.RequestMessage.RequestUri))"
            if ($testResp.IsSuccessStatusCode -or $testResp.StatusCode -eq "Redirect") {
                Write-OK "Ticket hop le, co the embed dashboard!"
            }
        } catch {
            Write-WARN "Redeem ticket error: $($_.Exception.Message)"
        }
    } else {
        Write-FAIL "Response bat thuong: $ticketBypass"
        $report["bypass_ssl_ticket"] = "UNKNOWN: $ticketBypass"
    }
} catch {
    Write-FAIL "Exception: $($_.Exception.Message)"
    $report["bypass_ssl_exception"] = $_.Exception.Message
}

# =============================================================================
# SECTION 7: Kiem tra Trusted Root CA store tren server nay
# =============================================================================
Write-Section "7. TRUSTED ROOT CA STORE (kiem tra bi.f88.vn issuer co trong store khong)"

try {
    $store = New-Object System.Security.Cryptography.X509Certificates.X509Store("Root", "LocalMachine")
    $store.Open("ReadOnly")

    # Tìm Sectigo (issuer của bi.f88.vn)
    $sectigoCerts = $store.Certificates | Where-Object { $_.Subject -match "Sectigo|COMODO" }
    if ($sectigoCerts) {
        Write-OK "Tim thay Sectigo CA trong Trusted Root store ($($sectigoCerts.Count) cert):"
        $sectigoCerts | ForEach-Object { Write-INFO "  - $($_.Subject) (expires $($_.NotAfter))" }
    } else {
        Write-WARN "Khong tim thay Sectigo CA trong LocalMachine Trusted Root"
        Write-WARN "Day co the la nguyen nhan SSL trust failure!"
    }

    # Tìm intermediate CA
    $store2 = New-Object System.Security.Cryptography.X509Certificates.X509Store("CA", "LocalMachine")
    $store2.Open("ReadOnly")
    $sectigoInter = $store2.Certificates | Where-Object { $_.Subject -match "Sectigo" }
    if ($sectigoInter) {
        Write-OK "Tim thay Sectigo Intermediate CA: $($sectigoInter.Count) cert"
    } else {
        Write-WARN "Khong co Sectigo Intermediate CA trong store"
    }
    $store.Close(); $store2.Close()

} catch {
    Write-FAIL "CA store check error: $($_.Exception.Message)"
}

# =============================================================================
# SECTION 8: Kiem tra .NET version (anh huong den SSL behavior)
# =============================================================================
Write-Section "8. .NET FRAMEWORK VERSION"

$dotnetVersions = Get-ChildItem "HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP" -Recurse -ErrorAction SilentlyContinue |
    Get-ItemProperty -Name Version, Release -ErrorAction SilentlyContinue |
    Where-Object { $_.PSChildName -match "^(?!S)\p{L}" } |
    Select-Object PSChildName, Version, Release

$dotnetVersions | ForEach-Object {
    Write-INFO "$($_.PSChildName) : v$($_.Version)"
}

# .NET 4.7.2+ mo dau TLS 1.2 mac dinh
$dotnet472 = $dotnetVersions | Where-Object { $_.Release -ge 461808 }
if ($dotnet472) {
    Write-OK ".NET >= 4.7.2 → TLS 1.2 la default (tot)"
} else {
    Write-WARN ".NET < 4.7.2 → TLS 1.2 co the phai enable thu cong"
    Write-WARN "→ Them dong nay vao code: ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;"
}

# =============================================================================
# SECTION 9: TLS protocol support
# =============================================================================
Write-Section "9. TLS PROTOCOL TEST"

foreach ($proto in @("Tls","Tls11","Tls12","Tls13")) {
    try {
        $tcpTest = New-Object System.Net.Sockets.TcpClient($hostname, 443)
        $netStreamTest = $tcpTest.GetStream()
        $sslTest = New-Object System.Net.Security.SslStream(
            $netStreamTest, $false,
            [System.Net.Security.RemoteCertificateValidationCallback]{ return $true }
        )
        $protocolEnum = [System.Security.Authentication.SslProtocols]$proto
        $sslTest.AuthenticateAsClient($hostname, $null, $protocolEnum, $false)
        Write-OK "$proto : SUPPORTED"
        $sslTest.Close(); $tcpTest.Close()
    } catch {
        Write-WARN "$proto : NOT supported ($($_.Exception.InnerException?.Message ?? $_.Exception.Message))"
    }
}

# =============================================================================
# SECTION 10: Kiem tra IIS application pool
# =============================================================================
Write-Section "10. IIS APPLICATION POOL (neu co IIS)"

try {
    Import-Module WebAdministration -ErrorAction Stop
    $sites = Get-Website | Where-Object { $_.Name -match "report|f88" }
    if ($sites) {
        $sites | ForEach-Object {
            Write-INFO "Site: $($_.Name) | State: $($_.State) | Port: $($_.Bindings.Collection.bindingInformation)"
            $pool = Get-WebConfiguration "system.applicationHost/applicationPools/add[@name='$($_.applicationPool)']"
            Write-INFO "  Pool: $($_.applicationPool) | .NET: $($pool.managedRuntimeVersion) | Identity: $($pool.processModel.userName)"
        }
    } else {
        Write-INFO "Khong tim thay IIS site ten 'report' hoac 'f88'"
        Get-Website | ForEach-Object { Write-INFO "  Found site: $($_.Name)" }
    }
} catch {
    Write-INFO "IIS module khong co hoac khong co quyen: $($_.Exception.Message)"
}

# =============================================================================
# SECTION 11: Source code hint - Tim file chua logic GetTicket
# =============================================================================
Write-Section "11. TIM SOURCE CODE CHUA LOGIC TRUSTED TICKET"

$searchPaths = @("C:\inetpub", "D:\inetpub", "C:\apps", "D:\apps", "C:\websites", "D:\websites")
$found = @()
foreach ($path in $searchPaths) {
    if (Test-Path $path) {
        Write-INFO "Scanning $path ..."
        $files = Get-ChildItem $path -Recurse -Include "*.cs","*.vb","*.config","*.aspx","*.cshtml" -ErrorAction SilentlyContinue |
            Select-String -Pattern "trusted|GetTicket|tableau.*ticket|ticket.*tableau" -CaseSensitive:$false -List |
            Select-Object -ExpandProperty Path -Unique
        $files | ForEach-Object {
            Write-INFO "  Found: $_"
            $found += $_
        }
    }
}
if ($found.Count -eq 0) {
    Write-WARN "Khong tim thay file source code trong cac path pho bien"
    Write-WARN "Thu tim thu cong trong thu muc cai dat cua iERP"
}

# =============================================================================
# TONG KET
# =============================================================================
Write-Section "TONG KET & KHUYEN NGHI"

Write-Host ""
Write-Host "  SERVER IP CUA BAN: $serverIP" -ForegroundColor Yellow
Write-Host "  (Day la IP Tableau Server se thay khi report.f88.vn goi /trusted)" -ForegroundColor Yellow
Write-Host ""

$strictOk  = $report["strict_ssl_ticket"] -match "VALID"
$bypassOk  = $report["bypass_ssl_ticket"] -match "VALID"
$sslError  = $report.ContainsKey("strict_ssl_error") -or $report.ContainsKey("strict_ssl_exception")

if ($strictOk) {
    Write-OK "Strict SSL OK + Ticket hop le → Moi thu binh thuong"
    Write-WARN "Nhung dashboard van loi → Kiem tra source code co cache ticket khong"
} elseif ($sslError -and $bypassOk) {
    Write-FAIL "CHAN DOAN: SSL trust failure khi goi /trusted voi strict mode"
    Write-FAIL "  - Strict SSL: FAIL (loi SSL → string loi duoc dung lam ticket)"  
    Write-FAIL "  - Bypass SSL: OK (ticket hop le)"
    Write-Host ""
    Write-Host "  CACH SUA (chon 1 trong 2):" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  Option A - Sua code (nhanh nhat):" -ForegroundColor Green
    Write-Host "    Tim file DashboardTableauController.cs hoac tuong tu"
    Write-Host "    Them truoc khi goi PostAsync:"
    Write-Host '    var handler = new HttpClientHandler();'
    Write-Host '    handler.ServerCertificateCustomValidationCallback = HttpClientHandler.DangerousAcceptAnyServerCertificateValidator;'
    Write-Host '    var client = new HttpClient(handler);'
    Write-Host ""
    Write-Host "  Option B - Import cert (chuan hon):" -ForegroundColor Green
    Write-Host "    certutil -addstore `"Root`" bi_f88_vn_sectigo_root.cer"
    Write-Host "    (Download Sectigo Public Server Authentication CA Root tu sectigo.com)"
    Write-Host ""
    Write-Host "  QUAN TRONG - Them error handling vao code:" -ForegroundColor Red
    Write-Host "    if (ticket == null || ticket == `"-1`" || ticket.Contains(`" `"))"
    Write-Host "        throw new Exception(`"Could not get trusted ticket: `" + ticket);"
} elseif ($report["bypass_ssl_ticket"] -eq "-1" -and (-not $strictOk)) {
    Write-FAIL "CA HAI MODE DEU FAIL: IP '$serverIP' khong co trong wgserver.trusted_hosts"
    Write-Host ""
    Write-Host "  CACH SUA:" -ForegroundColor Yellow
    Write-Host "    Tren Tableau Server (bi.f88.vn), chay:"
    Write-Host "    tsm configuration set -k wgserver.trusted_hosts -v `"$serverIP`""
    Write-Host "    tsm pending-changes apply"
} else {
    Write-WARN "Ket qua khong ro rang, xem chi tiet tung section o tren"
}

Write-Host ""
Write-Host "  LUON KIEM TRA THEM: error handling trong GetTrustedTicket()" -ForegroundColor Yellow
Write-Host "  Code hien tai co the dang lam nhu sau (BUG):" -ForegroundColor Yellow
Write-Host "    string ticket = httpClient.PostAsync(...).Result.Content.ReadAsStringAsync().Result;" -ForegroundColor Gray
Write-Host "    // Khong check ticket co hop le khong!" -ForegroundColor Gray
Write-Host "    string url = tableauServer + `"/trusted/`" + ticket + `"/views/...`";" -ForegroundColor Gray
Write-Host ""

# =============================================================================
# Export report
# =============================================================================
$reportPath = "$env:TEMP\tableau_debug_$(Get-Date -Format 'yyyyMMdd_HHmmss').txt"
$report.GetEnumerator() | Sort-Object Key | ForEach-Object { "$($_.Key) = $($_.Value)" } | Out-File $reportPath
Write-INFO "Report saved to: $reportPath"
Write-Host ""
