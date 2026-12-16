param([Parameter(Mandatory=$true)][string]$SupabaseUrl,[Parameter(Mandatory=$true)][string]$ApiKey)
$ErrorActionPreference = 'Stop'
$email = Read-Host 'Standardbenutzer E-Mail'
$secret = Read-Host 'School-Buddy-Passwort' -AsSecureString
$cred = [PSCredential]::new($email,$secret)
try {
 $session = Invoke-RestMethod -Method Post -Uri "$SupabaseUrl/auth/v1/token?grant_type=password" -Headers @{apikey=$ApiKey} -ContentType 'application/json' -Body (@{email=$email;password=$cred.GetNetworkCredential().Password}|ConvertTo-Json)
} finally { Remove-Variable secret,cred -ErrorAction SilentlyContinue }
$headers = @{apikey=$ApiKey;Authorization="Bearer $($session.access_token)"}
$status = Invoke-RestMethod -Method Post -Uri "$SupabaseUrl/rest/v1/rpc/sb_access_status" -Headers $headers -ContentType 'application/json' -Body '{}'
if ($status.admin -or $status.blocked) { throw 'Nicht gesperrter Standardbenutzer erforderlich' }
$id = [guid]::NewGuid().ToString()
$tests = @(
 @{method='Post';path='rpc/sb_admin_org';body=@{}},
 @{method='Post';path='rpc/sb_admin_members';body=@{target=$id}},
 @{method='Post';path='rpc/sb_admin_invite';body=@{target=$id;enabled=$true}},
 @{method='Post';path='rpc/sb_admin_remove_member';body=@{target=$id;member=$session.user.id}}
)
foreach ($table in @('sb_invites','sb_memberships','sb_schools','sb_years','sb_classes','sb_class_history')) { $tests += @{method='Get';path="${table}?select=*"} }
$failed=0
foreach ($t in $tests) {
 $args=@{Method=$t.method;Uri="$SupabaseUrl/rest/v1/$($t.path)";Headers=$headers;ErrorAction='Stop'}
 if ($t.method -eq 'Post') { $args.ContentType='application/json';$args.Body=($t.body|ConvertTo-Json -Compress) }
 try { $null=Invoke-RestMethod @args; Write-Host "FAIL $($t.path): allowed" -ForegroundColor Red; $failed++ }
 catch { if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 403) { Write-Host "PASS $($t.path): 403" -ForegroundColor Green } else { Write-Host "FAIL $($t.path): $($_.Exception.Message)" -ForegroundColor Red; $failed++ } }
}
if ($failed) { throw "$failed tests failed" }
