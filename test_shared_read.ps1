# Read-only probe for an existing class share, using the recipient's normal login.
# No service-role key, no changes to shares, no image files or tokens saved.
$ErrorActionPreference = 'Stop'
$config = Get-Content (Join-Path $PSScriptRoot 'lib/core/cloud_config.dart') -Raw
$url = [regex]::Match($config, "(?m)^const projectUrl = '([^']+)';").Groups[1].Value.TrimEnd('/')
$key = [regex]::Match($config, "(?m)^const publishableKey = '([^']+)';").Groups[1].Value
if ($url -notmatch '^https://[a-zA-Z0-9.-]+$' -or $key -notmatch '^sb_publishable_') {
    throw 'Invalid public cloud configuration.'
}
function HttpStatus($Failure) {
    if ($null -ne $Failure.Exception.Response) { return [int]$Failure.Exception.Response.StatusCode }
    return 'network error'
}
function Read-Rpc([string]$Name, [hashtable]$Parameters) {
    try {
        $result = Invoke-RestMethod -Method Post -Uri "$url/rest/v1/rpc/$Name" `
            -Headers $headers -ContentType 'application/json' -Body ($Parameters | ConvertTo-Json -Compress)
        return $result
    } catch { throw "${Name}: HTTP $(HttpStatus $_)" }
}
$email = Read-Host 'E-Mail-Adresse'
$password = Read-Host 'Passwort' -AsSecureString
$credential = [System.Management.Automation.PSCredential]::new($email, $password)
$password = $null
try {
    $body = @{email=$credential.UserName; password=$credential.GetNetworkCredential().Password} | ConvertTo-Json -Compress
    try {
        $login = Invoke-RestMethod -Method Post -Uri "$url/auth/v1/token?grant_type=password" `
            -Headers @{apikey=$key} -ContentType 'application/json' -Body $body
    } catch { throw "Login: HTTP $(HttpStatus $_)" }
    if (-not $login.access_token) { throw 'Login returned no access token.' }
    $headers = @{apikey=$key; Authorization="Bearer $($login.access_token)"}
    $body = $null; $credential = $null; $login = $null
    Write-Host 'PASS: Recipient login'
    $shares = @(Read-Rpc 'sb_list_note_shares' @{p_mine=$false; p_offset=0; p_limit=100})
    if ($shares.Count -eq 0) { throw 'No incoming shares for this account.' }
    for ($i=0; $i -lt $shares.Count; $i++) {
        Write-Host ("{0}: {1} {2} ({3} page(s))" -f ($i+1),$shares[$i].note_date,$shares[$i].notebook_name,$shares[$i].page_count)
    }
    $choice = 0
    if (-not [int]::TryParse((Read-Host 'Choose the existing share'),[ref]$choice) -or $choice -lt 1 -or $choice -gt $shares.Count) { throw 'Invalid choice.' }
    $detail = Read-Rpc 'sb_read_shared_note' @{p_share=$shares[$choice-1].id}
    if (@($detail.pages).Count -eq 0 -or $null -eq $detail.pages[0]) { throw 'No shared page.' }
    Write-Host 'PASS: Share manifest'
    $page = $detail.pages[0]
    $guidPattern = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
    if ($page.page_id -notmatch "^${guidPattern}$" -or $page.storage_path -notmatch "^${guidPattern}/pages/$([regex]::Escape([string]$page.page_id))\.(jpg|jpeg|png|webp)$") { throw 'IMG-invalidPath: unexpected page path.' }
    Write-Host 'PASS: Canonical page path'
    $nonce = [guid]::NewGuid().ToString()
    try {
        $image = Invoke-WebRequest -UseBasicParsing -Method Get -MaximumRedirection 0 `
            -Uri "$url/storage/v1/object/authenticated/notebook-pages/$($page.storage_path)?cacheNonce=$nonce" -Headers $headers
    } catch { throw "Storage GET: HTTP $(HttpStatus $_)" }
    if ($image.StatusCode -ne 200 -or $image.RawContentLength -le 0 -or $image.RawContentLength -gt 20MB) { throw 'IMG-size: unexpected response.' }
    Write-Host "PASS: Storage GET HTTP $($image.StatusCode), $($image.RawContentLength) bytes"
    Write-Host 'SUCCESS: existing share and its first image can be read by the recipient.'
} finally { $headers = $null; $body = $null; $credential = $null; $login = $null; $image = $null; $detail = $null; $shares = $null }
