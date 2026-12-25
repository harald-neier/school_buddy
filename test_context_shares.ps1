# Read-only check of contextual lookup for an existing received share.
# Uses only the recipient's normal login; never creates or modifies a share.
$ErrorActionPreference = 'Stop'
$config = Get-Content (Join-Path $PSScriptRoot 'lib/core/cloud_config.dart') -Raw
$url = [regex]::Match($config, "(?m)^const projectUrl = '([^']+)';").Groups[1].Value.TrimEnd('/')
$key = [regex]::Match($config, "(?m)^const publishableKey = '([^']+)';").Groups[1].Value
if ($url -notmatch '^https://[a-zA-Z0-9.-]+$' -or $key -notmatch '^sb_publishable_') {
    throw 'Invalid public cloud configuration.'
}
function Assert-Test([bool]$ok, [string]$message) {
    if (-not $ok) { throw "FAILED: $message" }
    Write-Host "PASS: $message"
}
function Read-Rpc([string]$name, [hashtable]$params) {
    try {
        $result = Invoke-RestMethod -Method Post -Uri "$url/rest/v1/rpc/$name" `
            -Headers $headers -ContentType 'application/json' -Body ($params | ConvertTo-Json -Compress)
        return $result
    } catch {
        if ($_.Exception.Response) { throw "${name}: HTTP $([int]$_.Exception.Response.StatusCode)" }
        throw "${name}: network error"
    }
}
$email = Read-Host 'E-Mail-Adresse'
$password = Read-Host 'Passwort' -AsSecureString
$credential = [System.Management.Automation.PSCredential]::new($email, $password)
$password = $null
try {
    $body = @{email=$credential.UserName; password=$credential.GetNetworkCredential().Password} | ConvertTo-Json -Compress
    $login = Invoke-RestMethod -Method Post -Uri "$url/auth/v1/token?grant_type=password" `
        -Headers @{apikey=$key} -ContentType 'application/json' -Body $body
    $headers = @{apikey=$key; Authorization="Bearer $($login.access_token)"}
    $body = $null; $login = $null; $credential = $null
    Write-Host 'PASS: Recipient login'
    $shares = @(Read-Rpc 'sb_list_note_shares' @{p_mine=$false;p_offset=0;p_limit=100})
    if ($shares.Count -eq 0) { throw 'No incoming shares for this account.' }
    for ($i=0; $i -lt $shares.Count; $i++) {
        Write-Host ("{0}: {1} {2}" -f ($i+1),$shares[$i].note_date,$shares[$i].notebook_name)
    }
    $choice = 0
    if (-not [int]::TryParse((Read-Host 'Choose a share from an automatically managed subject notebook'),[ref]$choice) -or $choice -lt 1 -or $choice -gt $shares.Count) {
        throw 'Invalid choice.'
    }
    $selected = $shares[$choice-1]
    $date = [datetime]::ParseExact([string]$selected.note_date,'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture)
    $day = $date.ToString('yyyy-MM-dd')
    $next = $date.AddDays(1).ToString('yyyy-MM-dd')
    $found = @(Read-Rpc 'sb_list_context_note_shares' @{p_from=$day;p_to=$day} | Where-Object { $_.id -eq $selected.id })
    Assert-Test ($found.Count -eq 1) 'Existing share found for the exact date'
    Assert-Test ($found[0].note_date -eq $day -and $found[0].page_count -gt 0) 'Date and live pages'
    Assert-Test ($found[0].author_name -eq $selected.author_name -and $found[0].class_name -eq $selected.class_name) 'Author and class match the share catalog'
    $plan = @(Read-Rpc 'sb_my_daily_notes' @{target_day=$day})
    $matching = @($plan | Where-Object { $_.subject_id -eq $found[0].subject_id -and $_.year_id -eq $found[0].year_id })
    Assert-Test ($matching.Count -eq 1) 'Subject and school year match the daily plan'
    $other = @(Read-Rpc 'sb_list_context_note_shares' @{p_from=$next;p_to=$next} | Where-Object { $_.id -eq $selected.id })
    Assert-Test ($other.Count -eq 0) 'Share is not returned for the next date'
    $first = $date.AddDays(-30).ToString('yyyy-MM-dd')
    $period = @(Read-Rpc 'sb_list_context_note_shares' @{p_from=$first;p_to=$day} | Where-Object { $_.id -eq $selected.id })
    Assert-Test ($period.Count -eq 1) 'Share also available in period lookup'
    Write-Host 'SUCCESS: contextual share lookup works for this managed notebook.'
} finally {
    $headers = $null; $body = $null; $credential = $null; $login = $null
}
