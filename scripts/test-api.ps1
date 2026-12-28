<#
.SYNOPSIS
    Executes automated validation suite (T01-T05) against the Task 02 Application API
    and writes output/working-output.* and validation/* evidence files.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot "api-core.ps1")

$PracticeCsv = Join-Path $RepoRoot "data\original\practice-data.csv"
$SyntheticPath = Join-Path $RepoRoot "data\synthetic\synthetic-api-cases.json"
$OutputDir = Join-Path $RepoRoot "output"
$ValidationDir = Join-Path $RepoRoot "validation"

New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
New-Item -ItemType Directory -Path $ValidationDir -Force | Out-Null

$Store = New-ApplicationStore -PracticeCsvPath $PracticeCsv
$Cases = Get-Content -Path $SyntheticPath -Raw | ConvertFrom-Json

$Log = New-Object System.Collections.Generic.List[string]
$Log.Add("=== SWYNEX Task 02 Application API Validation Evidence Log ===")
$Log.Add("Run Timestamp (UTC): $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))")
$Log.Add("PowerShell Version: $($PSVersionTable.PSVersion)")
$Log.Add("Initial records loaded from practice-data.csv: $($Store.Count)")
$Log.Add("")

$Results = New-Object System.Collections.Generic.List[object]

# T01: Normal input — LIST + CREATE valid synthetic record + GET by ID
$listAll = Invoke-ApiRoute -Method "GET" -Path "/api/applications" -Query @{} -Body "" -Store $Store
$listPending = Invoke-ApiRoute -Method "GET" -Path "/api/applications" -Query @{ status = "pending" } -Body "" -Store $Store
$createValidJson = $Cases.create_valid.payload | ConvertTo-Json -Compress
$createValid = Invoke-ApiRoute -Method "POST" -Path "/api/applications" -Query @{} -Body $createValidJson -Store $Store
$getCreated = Invoke-ApiRoute -Method "GET" -Path "/api/applications/SYNTH-0001" -Query @{} -Body "" -Store $Store
$t01Pass = ($listAll.status_code -eq 200) -and ($listAll.body.count -eq 24) -and ($listPending.body.count -eq 10) -and ($createValid.status_code -eq 201) -and ($getCreated.status_code -eq 200) -and ($getCreated.body.data.submitted_date_is_iso -eq $true)
$t01Exp = "GET list returns 24 records (10 pending); POST valid SYNTH-0001 returns 201; GET SYNTH-0001 returns 200 with ISO date flag true."
$t01Obs = "GET list HTTP=$($listAll.status_code) count=$($listAll.body.count) (pending=$($listPending.body.count)); POST SYNTH-0001 HTTP=$($createValid.status_code); GET SYNTH-0001 HTTP=$($getCreated.status_code) iso=$($getCreated.body.data.submitted_date_is_iso)."
$Results.Add([PSCustomObject]@{ test_id = "T01"; test_case = "Normal input (list + create + get)"; expected = $t01Exp; observed = $t01Obs; pass_fail = if ($t01Pass) { "PASS" } else { "FAIL" }; evidence = "output/working-output.json; validation/test-evidence.log [T01]" })
$Log.Add("[T01] Normal input (list + create + get) -> $(if ($t01Pass) { 'PASS' } else { 'FAIL' })")
$Log.Add("  Expected: $t01Exp")
$Log.Add("  Observed: $t01Obs")
$Log.Add("")

# T02: Missing or empty input
$emptyPost = Invoke-ApiRoute -Method "POST" -Path "/api/applications" -Query @{} -Body "" -Store $Store
$missingFieldJson = $Cases.create_missing_field.payload | ConvertTo-Json -Compress
$missingPost = Invoke-ApiRoute -Method "POST" -Path "/api/applications" -Query @{} -Body $missingFieldJson -Store $Store
$t02Pass = ($emptyPost.status_code -eq 400) -and ($missingPost.status_code -eq 400)
$t02Exp = "Empty POST body and missing submitted_date (SYNTH-0002) both rejected with HTTP 400 without silent replacement."
$t02Obs = "Empty body HTTP=$($emptyPost.status_code) ('$($emptyPost.body.error)'); SYNTH-0002 HTTP=$($missingPost.status_code) details='$($missingPost.body.details -join '; ')'."
$Results.Add([PSCustomObject]@{ test_id = "T02"; test_case = "Missing or empty input"; expected = $t02Exp; observed = $t02Obs; pass_fail = if ($t02Pass) { "PASS" } else { "FAIL" }; evidence = "data/synthetic/synthetic-api-cases.json; validation/test-evidence.log [T02]" })
$Log.Add("[T02] Missing or empty input -> $(if ($t02Pass) { 'PASS' } else { 'FAIL' })")
$Log.Add("  Expected: $t02Exp")
$Log.Add("  Observed: $t02Obs")
$Log.Add("")

# T03: Constraint violation (invalid enum, invalid ID format, duplicate ID)
$badStatusJson = $Cases.create_constraint_violation.payloads[0] | ConvertTo-Json -Compress
$badStatusRes = Invoke-ApiRoute -Method "POST" -Path "/api/applications" -Query @{} -Body $badStatusJson -Store $Store
$badIdJson = $Cases.create_constraint_violation.payloads[1] | ConvertTo-Json -Compress
$badIdRes = Invoke-ApiRoute -Method "POST" -Path "/api/applications" -Query @{} -Body $badIdJson -Store $Store
$dupRes = Invoke-ApiRoute -Method "POST" -Path "/api/applications" -Query @{} -Body $createValidJson -Store $Store
$t03Pass = ($badStatusRes.status_code -eq 400) -and ($badIdRes.status_code -eq 400) -and ($dupRes.status_code -eq 409)
$t03Exp = "Invalid status ('archived') -> 400; invalid ID ('bad-id') -> 400; duplicate SYNTH-0001 -> 409."
$t03Obs = "archived HTTP=$($badStatusRes.status_code) ($($badStatusRes.body.details -join '; ')); bad-id HTTP=$($badIdRes.status_code) ($($badIdRes.body.details -join '; ')); duplicate HTTP=$($dupRes.status_code) ($($dupRes.body.error))."
$Results.Add([PSCustomObject]@{ test_id = "T03"; test_case = "Constraint violation & duplicate ID"; expected = $t03Exp; observed = $t03Obs; pass_fail = if ($t03Pass) { "PASS" } else { "FAIL" }; evidence = "data/synthetic/synthetic-api-cases.json; validation/test-evidence.log [T03]" })
$Log.Add("[T03] Constraint violation & duplicate ID -> $(if ($t03Pass) { 'PASS' } else { 'FAIL' })")
$Log.Add("  Expected: $t03Exp")
$Log.Add("  Observed: $t03Obs")
$Log.Add("")

# T04: Status endpoint RBAC checks (allow recruiter, deny viewer)
$s1 = $Cases.status_updates[0]
$s2 = $Cases.status_updates[1]
$r1 = Invoke-ApiRoute -Method "PATCH" -Path "/api/applications/$($s1.application_id)/status" -Query @{} -Body ($s1.payload | ConvertTo-Json -Compress) -Store $Store
$r2 = Invoke-ApiRoute -Method "PATCH" -Path "/api/applications/$($s2.application_id)/status" -Query @{} -Body ($s2.payload | ConvertTo-Json -Compress) -Store $Store
$t04Pass = ($r1.status_code -eq 200) -and ($r1.body.data.status -eq "open") -and ($r2.status_code -eq 403)
$t04Exp = "recruiter advances SYNTH-0001 pending->open (HTTP 200); viewer denied open->closed (HTTP 403)."
$t04Obs = "recruiter HTTP=$($r1.status_code) msg='$($r1.body.message)'; viewer HTTP=$($r2.status_code) err='$($r2.body.error)'."
$Results.Add([PSCustomObject]@{ test_id = "T04"; test_case = "Status endpoint RBAC enforcement"; expected = $t04Exp; observed = $t04Obs; pass_fail = if ($t04Pass) { "PASS" } else { "FAIL" }; evidence = "data/synthetic/synthetic-api-cases.json; validation/test-evidence.log [T04]" })
$Log.Add("[T04] Status endpoint RBAC enforcement -> $(if ($t04Pass) { 'PASS' } else { 'FAIL' })")
$Log.Add("  Expected: $t04Exp")
$Log.Add("  Observed: $t04Obs")
$Log.Add("")

# T05: Prohibited transition & audit-reason guard
$s3 = $Cases.status_updates[2]
$s4 = $Cases.status_updates[3]
$s5 = $Cases.status_updates[4]
$r3 = Invoke-ApiRoute -Method "PATCH" -Path "/api/applications/$($s3.application_id)/status" -Query @{} -Body ($s3.payload | ConvertTo-Json -Compress) -Store $Store
$r4 = Invoke-ApiRoute -Method "PATCH" -Path "/api/applications/$($s4.application_id)/status" -Query @{} -Body ($s4.payload | ConvertTo-Json -Compress) -Store $Store
$r5 = Invoke-ApiRoute -Method "PATCH" -Path "/api/applications/$($s5.application_id)/status" -Query @{} -Body ($s5.payload | ConvertTo-Json -Compress) -Store $Store
$t05Pass = ($r3.status_code -eq 403) -and ($r4.status_code -eq 400) -and ($r5.status_code -eq 200) -and ($r5.body.data.status -eq "open")
$t05Exp = "closed->pending denied (403); owner closed->open without reason denied (400); owner closed->open with reason allowed (200)."
$t05Obs = "closed->pending HTTP=$($r3.status_code); no-reason reopen HTTP=$($r4.status_code); valid reopen HTTP=$($r5.status_code) msg='$($r5.body.message)'."
$Results.Add([PSCustomObject]@{ test_id = "T05"; test_case = "Prohibited transition & audit reason guard"; expected = $t05Exp; observed = $t05Obs; pass_fail = if ($t05Pass) { "PASS" } else { "FAIL" }; evidence = "data/synthetic/synthetic-api-cases.json; validation/test-evidence.log [T05]" })
$Log.Add("[T05] Prohibited transition & audit reason guard -> $(if ($t05Pass) { 'PASS' } else { 'FAIL' })")
$Log.Add("  Expected: $t05Exp")
$Log.Add("  Observed: $t05Obs")
$Log.Add("")

# Save working outputs (post-test snapshot: 24 original + SYNTH-0001 created & updated)
$Store | ConvertTo-Json -Depth 8 | Set-Content -Path (Join-Path $OutputDir "working-output.json") -Encoding UTF8
$flatCsv = $Store | ForEach-Object {
    [PSCustomObject]@{
        application_id        = $_.application_id
        role                  = $_.role
        status                = $_.status
        submitted_date        = $_.submitted_date
        reviewer_role         = $_.reviewer_role
        submitted_date_is_iso = $_.submitted_date_is_iso
        validation_warning    = $_.validation_warning
        history_count         = @($_.status_history).Count
    }
}
$flatCsv | Export-Csv -Path (Join-Path $OutputDir "working-output.csv") -NoTypeInformation -Encoding UTF8

$Results | Export-Csv -Path (Join-Path $ValidationDir "validation-results.csv") -NoTypeInformation -Encoding UTF8
$Log | Set-Content -Path (Join-Path $ValidationDir "test-evidence.log") -Encoding UTF8

Write-Output "API validation completed -> output/working-output.json & validation/validation-results.csv"
$Results | Format-Table test_id, test_case, pass_fail -AutoSize

$failed = @($Results | Where-Object { $_.pass_fail -ne "PASS" }).Count
if ($failed -gt 0) {
    throw "$failed API validation test(s) failed."
}
