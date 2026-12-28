# Optional live integration check, only with three dedicated test accounts
# and a NEW dummy note containing at least two synchronized image pages.
param(
    [Parameter(Mandatory = $true)][string]$ProjectUrl,
    [Parameter(Mandatory = $true)][string]$PublishableKey,
    [switch]$CommunitySafety
)
$ErrorActionPreference = 'Stop'
$ProjectUrl = $ProjectUrl.TrimEnd('/')
if (-not $ProjectUrl.StartsWith('https://')) { throw 'Use an HTTPS Supabase project URL.' }

function New-TestSession([string]$Label) {
    Write-Host "$Label (test account)"
    $email = Read-Host 'E-Mail-Adresse'
    $password = Read-Host 'Passwort' -AsSecureString
    if ([string]::IsNullOrWhiteSpace($email) -or $password.Length -eq 0) { throw 'Cancelled.' }
    $credential = [System.Management.Automation.PSCredential]::new($email,$password)
    $body = @{
        email = $credential.UserName
        password = $credential.GetNetworkCredential().Password
    } | ConvertTo-Json -Compress
    try {
        $login = Invoke-RestMethod -Method Post -Uri "$ProjectUrl/auth/v1/token?grant_type=password" `
            -Headers @{ apikey = $PublishableKey } -ContentType 'application/json' -Body $body
        if (-not $login.access_token -or -not $login.user.id) { throw 'Test login failed.' }
        return @{
            Id = [string]$login.user.id
            Headers = @{ apikey = $PublishableKey; Authorization = "Bearer $($login.access_token)" }
        }
    } finally { $body = $null; $credential = $null; $password.Dispose() }
}

function Invoke-SbRpc($Session, [string]$Name, [hashtable]$Parameters = @{}) {
    $result = Invoke-RestMethod -Method Post -Uri "$ProjectUrl/rest/v1/rpc/$Name" `
        -Headers $Session.Headers -ContentType 'application/json' `
        -Body ($Parameters | ConvertTo-Json -Depth 10 -Compress)
    return $result
}
function Get-SbRows($Session, [string]$Query) {
    $result = Invoke-RestMethod -Method Get -Uri "$ProjectUrl/rest/v1/$Query" -Headers $Session.Headers
    return $result
}
function Test-Assert([bool]$Condition, [string]$Description) {
    if (-not $Condition) { throw "FAILED: $Description" }
    Write-Host "PASS: $Description" -ForegroundColor Green
}
function Test-Denied([scriptblock]$Action, [string]$Description) {
    $denied = $false
    try { $null = & $Action }
    catch {
        if ($null -eq $_.Exception.Response) { throw }
        $status = [int]$_.Exception.Response.StatusCode
        if ($status -notin @(400,401,403,404)) { throw }
        $denied = $true
    }
    Test-Assert $denied $Description
}
function Get-TestImage($Session, [string]$Path) {
    $null = Invoke-WebRequest -UseBasicParsing -Method Get `
        -Uri "$ProjectUrl/storage/v1/object/authenticated/notebook-pages/${Path}?cacheNonce=$([guid]::NewGuid())" -Headers $Session.Headers
}
function Select-TestRow($Rows, [string]$Prompt, [scriptblock]$Label) {
    if ($Rows.Count -eq 0) { throw 'No suitable test data.' }
    for ($i=0; $i -lt $Rows.Count; $i++) {
        $line = & $Label $Rows[$i]
        Write-Host ("{0}: {1}" -f ($i+1),$line)
    }
    $pick = 0
    if (-not [int]::TryParse((Read-Host $Prompt), [ref]$pick) -or $pick -lt 1 -or $pick -gt $Rows.Count) {
        throw 'Invalid selection.'
    }
    return $Rows[$pick-1]
}

Write-Host 'Use only disposable test accounts and a new dummy note. The script creates and then revokes a real class share.'
$owner = New-TestSession 'Owner'
$member = New-TestSession 'Classmate'
$outsider = New-TestSession 'Member of another class'
$operator = $null
if ($CommunitySafety) {
    $operator = New-TestSession 'Operator (admin, not a member of the shared class)'
    Test-Assert (@($owner.Id,$member.Id,$outsider.Id) -notcontains $operator.Id) 'Distinct operator account'
    $status = Invoke-SbRpc $operator 'sb_access_status'
    Test-Assert ($status.admin -eq $true -and $status.blocked -ne $true) 'Operator is active administrator'
}

Test-Assert (@(@($owner.Id,$member.Id,$outsider.Id) | Select-Object -Unique).Count -eq 3) 'Three different accounts'
$ownerClasses = @(Invoke-SbRpc $owner 'sb_share_classes')
$memberClasses = @(Invoke-SbRpc $member 'sb_share_classes')
$outsiderClasses = @(Invoke-SbRpc $outsider 'sb_share_classes')
$eligible = @($ownerClasses | Where-Object { $_.id -in $memberClasses.id -and $_.id -notin $outsiderClasses.id })
$target = Select-TestRow $eligible 'Select the shared test class' { param($r) "$($r.name) / $($r.year) / $($r.school)" }
Test-Assert ($outsiderClasses.Count -gt 0) 'Outsider belongs to at least one other active class'

$entries = @(Get-SbRows $owner 'entries?select=id,title,date&deleted_at=is.null&order=date.desc&limit=50')
$entry = Select-TestRow $entries 'Select a NEW dummy note with two or more images' { param($r) "$($r.date) $($r.title)" }
$pages = @(Get-SbRows $owner "pages?select=id,storage_path,position&entry_id=eq.$($entry.id)&deleted_at=is.null&order=position.asc,id.asc")
Test-Assert ($pages.Count -ge 2) 'Dummy note includes at least two synchronized pages'
$one = $pages[0]
$private = $pages[1]
Get-TestImage $owner $one.storage_path
Get-TestImage $owner $private.storage_path
Test-Denied { Get-TestImage $member $one.storage_path } 'Before publication the classmate cannot download the image'
Test-Denied { Get-TestImage $member $private.storage_path } 'Second image is initially private'

if ((Read-Host 'Confirm this is a NEW unshared dummy note and publish ONLY its first image (type TEST)') -cne 'TEST') {
    throw 'Cancelled.'
}

$shareId = $null
try {
    $params = @{ p_entry = [string]$entry.id; p_class = [string]$target.id; p_year = [string]$target.year_id; p_pages = @([string]$one.id) }
    Test-Denied { Invoke-SbRpc $member 'sb_publish_note' $params } 'Classmate cannot publish somebody else''s note'
    Test-Denied { Invoke-SbRpc $outsider 'sb_publish_note' $params } 'Outsider cannot publish to the test class'
    # Explicitly accept the rules for the disposable test account only.
    $null = Invoke-SbRpc $owner 'sb_accept_community_terms' @{ p_version = 1 }
    $shareId = [string](Invoke-SbRpc $owner 'sb_publish_note' $params)
    $shareId = $shareId.Trim('"')
    if (-not $shareId) { throw 'Publication returned no share ID. Check My Shares manually.' }

    $detail = Invoke-SbRpc $member 'sb_read_shared_note' @{ p_share = $shareId }
    Test-Assert (@($detail.pages).Count -eq 1 -and $detail.pages[0].page_id -eq $one.id) 'Only the selected page is in the manifest'
    $incoming = @(Invoke-SbRpc $member 'sb_list_note_shares' @{ p_mine = $false; p_offset = 0; p_limit = 100 })
    Test-Assert ($shareId -in $incoming.id) 'Classmate sees the share in the catalogue'
    Get-TestImage $member $one.storage_path
    Write-Host 'PASS: Classmate can download the selected image' -ForegroundColor Green
    Test-Denied { Get-TestImage $member $private.storage_path } 'Unselected image remains private'
    Test-Denied { Get-TestImage $outsider $one.storage_path } 'Outsider cannot download a shared image'
    Test-Denied { Invoke-SbRpc $outsider 'sb_read_shared_note' @{p_share=$shareId} } 'Outsider cannot open the share by ID'

    $foreign = @(Get-SbRows $member "pages?select=id&id=eq.$($one.id)")
    Test-Assert ($foreign.Count -eq 0) 'Private page table stays inaccessible to the classmate'
    Test-Denied {
        Invoke-RestMethod -Method Post -Uri "$ProjectUrl/storage/v1/object/sign/notebook-pages/$($one.storage_path)" `
          -Headers $member.Headers -ContentType 'application/json' -Body '{"expiresIn":60}'
    } 'Classmate cannot mint a signed URL'
    $null = Invoke-SbRpc $member 'sb_revoke_note_share' @{ p_share=$shareId }
    $null = Invoke-SbRpc $member 'sb_read_shared_note' @{ p_share=$shareId }
    Write-Host 'PASS: Classmate cannot revoke the owner''s share' -ForegroundColor Green

    if ($CommunitySafety) {
        $operatorClasses = @(Invoke-SbRpc $operator 'sb_share_classes')
        Test-Assert ($target.id -notin $operatorClasses.id) 'Operator is not a class member'
        Test-Denied { Get-TestImage $operator $one.storage_path } 'Operator cannot read unreported share'
        $reportParams = @{
            p_kind='share'; p_source=$shareId; p_subject='content'; p_reason='other'
            p_detail='School Buddy disposable integration test'; p_revision=$detail.shared_at
        }
        Test-Denied { Invoke-SbRpc $outsider 'sb_report_community_content' $reportParams } 'Outsider cannot report by guessed ID'
        $reportId = [string](Invoke-SbRpc $member 'sb_report_community_content' $reportParams)
        $reportId = $reportId.Trim('"')
        Test-Assert ([bool]$reportId) 'Report recorded'
        $retry = [string](Invoke-SbRpc $member 'sb_report_community_content' $reportParams)
        Test-Assert ($retry.Trim('"') -eq $reportId) 'Report retry idempotent'
        Test-Denied { Invoke-SbRpc $member 'sb_admin_read_report_pages' @{p_report=$reportId} } 'Student cannot preview report'
        $preview = @(Invoke-SbRpc $operator 'sb_admin_read_report_pages' @{p_report=$reportId})
        Test-Assert ($preview.Count -eq 1 -and $preview[0].page_id -eq $one.id) 'Operator sees exact reported share only'
        Get-TestImage $operator $one.storage_path
        Test-Denied { Get-TestImage $operator $private.storage_path } 'Operator cannot read private unshared image'
        $null = Invoke-SbRpc $member 'sb_block_community_member' @{p_kind='share';p_source=$shareId}
        try {
            Test-Denied { Invoke-SbRpc $member 'sb_read_shared_note' @{p_share=$shareId} } 'Blocked manifest'
            Test-Denied { Get-TestImage $member $one.storage_path } 'Blocked actual Storage GET'
            Get-TestImage $owner $one.storage_path
        } finally {
            $null = Invoke-SbRpc $member 'sb_unblock_community_member' @{p_member=$owner.Id}
        }
        Get-TestImage $member $one.storage_path
        Test-Denied { Invoke-SbRpc $member 'sb_admin_review_community_report' @{p_report=$reportId;p_action='removed'} } 'Student cannot moderate'
        $null = Invoke-SbRpc $operator 'sb_admin_review_community_report' @{p_report=$reportId;p_action='removed'}
        Test-Denied { Get-TestImage $member $one.storage_path } 'Removed image denied to recipient'
        Test-Denied { Get-TestImage $operator $one.storage_path } 'Closed report image denied to operator'
        Test-Denied { Invoke-SbRpc $owner 'sb_publish_note' $params } 'Removed note cannot be re-shared in same context'
        Get-TestImage $owner $one.storage_path
        Write-Host 'PASS: safety moderation and real Storage GET; dummy report retained for audit.' -ForegroundColor Green
        $shareId = $null
        return
    }

    $null = Invoke-SbRpc $owner 'sb_revoke_note_share' @{ p_share=$shareId }
    Test-Denied { Invoke-SbRpc $member 'sb_read_shared_note' @{ p_share=$shareId } } 'Manifest is denied after revocation'
    Test-Denied { Get-TestImage $member $one.storage_path } 'Authenticated download is denied after revocation'
    Get-TestImage $owner $one.storage_path
    Write-Host 'PASS: Owner retains access to original image' -ForegroundColor Green
    $shareId = $null
    Write-Host 'All sharing API checks passed.' -ForegroundColor Green
} finally {
    if ($shareId) {
        try { $null = Invoke-SbRpc $owner 'sb_revoke_note_share' @{ p_share=$shareId } }
        catch { Write-Warning 'Cleanup not confirmed. Revoke the dummy share in My Shares manually.' }
    }
}
