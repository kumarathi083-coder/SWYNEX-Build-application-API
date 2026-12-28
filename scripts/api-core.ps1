# Core in-memory store, validation, RBAC transition logic, and route dispatcher
# for the SWYNEX Task 02 Application API.

Set-StrictMode -Version Latest

function Test-IsoDateString {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $false }
    if ($Value -notmatch '^\d{4}-\d{2}-\d{2}(T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})?)?$') {
        return $false
    }
    try {
        [void][DateTimeOffset]::Parse($Value, [System.Globalization.CultureInfo]::InvariantCulture)
        return $true
    }
    catch {
        return $false
    }
}

function New-ApplicationStore {
    param([string]$PracticeCsvPath)
    $store = New-Object System.Collections.Generic.List[object]
    $rows = @(Import-Csv -Path $PracticeCsvPath)
    foreach ($r in $rows) {
        $isIso = Test-IsoDateString -Value ([string]$r.submitted_date)
        $warning = if ($isIso) { $null } else { "submitted_date '$($r.submitted_date)' is a non-ISO placeholder; preserved verbatim." }
        $store.Add([PSCustomObject]@{
            application_id        = [string]$r.application_id
            role                  = [string]$r.role
            status                = [string]$r.status
            submitted_date        = [string]$r.submitted_date
            reviewer_role         = [string]$r.reviewer_role
            submitted_date_is_iso = $isIso
            validation_warning    = $warning
            status_history        = @(
                [PSCustomObject]@{
                    from_status   = $null
                    to_status     = [string]$r.status
                    actor_role    = [string]$r.role
                    reason        = "Loaded from supplied practice-data.csv"
                    timestamp_utc = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
                }
            )
        })
    }
    return ,$store
}

function Test-CreatePayload {
    param([object]$Payload)
    $errors = New-Object System.Collections.Generic.List[string]
    $validRoles = @("requester", "agent", "owner")
    $validStatuses = @("pending", "open", "closed")
    $validReviewers = @("recruiter", "viewer")

    $appId = if ($Payload.PSObject.Properties["application_id"]) { [string]$Payload.application_id } else { "" }
    $role = if ($Payload.PSObject.Properties["role"]) { [string]$Payload.role } else { "" }
    $status = if ($Payload.PSObject.Properties["status"]) { [string]$Payload.status } else { "" }
    $submittedDate = if ($Payload.PSObject.Properties["submitted_date"]) { [string]$Payload.submitted_date } else { "" }
    $reviewerRole = if ($Payload.PSObject.Properties["reviewer_role"]) { [string]$Payload.reviewer_role } else { "" }

    if ([string]::IsNullOrWhiteSpace($appId)) {
        $errors.Add("Missing required field: application_id")
    } elseif ($appId -notmatch '^(APPLICATION|SYNTH)-[0-9]{4}$') {
        $errors.Add("Invalid application_id '$appId': must match ^(APPLICATION|SYNTH)-[0-9]{4}$")
    }

    if ([string]::IsNullOrWhiteSpace($role)) {
        $errors.Add("Missing required field: role")
    } elseif ($validRoles -notcontains $role) {
        $errors.Add("Invalid role '$role': must be one of [requester, agent, owner]")
    }

    if ([string]::IsNullOrWhiteSpace($status)) {
        $errors.Add("Missing required field: status")
    } elseif ($validStatuses -notcontains $status) {
        $errors.Add("Invalid status '$status': must be one of [pending, open, closed]")
    }

    if ([string]::IsNullOrWhiteSpace($submittedDate)) {
        $errors.Add("Missing required field: submitted_date")
    }

    if ([string]::IsNullOrWhiteSpace($reviewerRole)) {
        $errors.Add("Missing required field: reviewer_role")
    } elseif ($validReviewers -notcontains $reviewerRole) {
        $errors.Add("Invalid reviewer_role '$reviewerRole': must be one of [recruiter, viewer]")
    }

    return [PSCustomObject]@{
        valid          = ($errors.Count -eq 0)
        errors         = @($errors)
        application_id = $appId
        role           = $role
        status         = $status
        submitted_date = $submittedDate
        reviewer_role  = $reviewerRole
    }
}

function Invoke-ApiRoute {
    param(
        [string]$Method,
        [string]$Path,
        [hashtable]$Query,
        [string]$Body,
        [System.Collections.Generic.List[object]]$Store
    )

    $Method = $Method.ToUpperInvariant()

    # GET / or GET /api/health
    if ($Method -eq "GET" -and ($Path -eq "/" -or $Path -eq "/api/health")) {
        return [PSCustomObject]@{
            status_code = 200
            body = [PSCustomObject]@{
                service      = "SWYNEX Application API (Simulated Recruitment Portal)"
                status       = "ok"
                record_count = $Store.Count
                source       = "data/original/practice-data.csv (synthetic)"
                endpoints    = @(
                    "GET  /api/health",
                    "GET  /api/applications?status=&role=&reviewer_role=",
                    "GET  /api/applications/{application_id}",
                    "POST /api/applications",
                    "PATCH /api/applications/{application_id}/status"
                )
            }
        }
    }

    # GET /api/applications (LIST with optional filters)
    if ($Method -eq "GET" -and $Path -eq "/api/applications") {
        $items = @($Store)
        if ($Query.ContainsKey("status") -and -not [string]::IsNullOrWhiteSpace($Query["status"])) {
            $items = @($items | Where-Object { $_.status -eq $Query["status"] })
        }
        if ($Query.ContainsKey("role") -and -not [string]::IsNullOrWhiteSpace($Query["role"])) {
            $items = @($items | Where-Object { $_.role -eq $Query["role"] })
        }
        if ($Query.ContainsKey("reviewer_role") -and -not [string]::IsNullOrWhiteSpace($Query["reviewer_role"])) {
            $items = @($items | Where-Object { $_.reviewer_role -eq $Query["reviewer_role"] })
        }
        return [PSCustomObject]@{
            status_code = 200
            body = [PSCustomObject]@{
                count = $items.Count
                data  = $items
            }
        }
    }

    # POST /api/applications (CREATE)
    if ($Method -eq "POST" -and $Path -eq "/api/applications") {
        if ([string]::IsNullOrWhiteSpace($Body)) {
            return [PSCustomObject]@{
                status_code = 400
                body = [PSCustomObject]@{ error = "Empty request body"; details = @("JSON payload is required.") }
            }
        }
        try {
            $payload = $Body | ConvertFrom-Json
        }
        catch {
            return [PSCustomObject]@{
                status_code = 400
                body = [PSCustomObject]@{ error = "Invalid JSON payload"; details = @($_.Exception.Message) }
            }
        }

        $check = Test-CreatePayload -Payload $payload
        if (-not $check.valid) {
            return [PSCustomObject]@{
                status_code = 400
                body = [PSCustomObject]@{ error = "Validation failed"; details = $check.errors }
            }
        }

        $exists = $Store | Where-Object { $_.application_id -eq $check.application_id } | Select-Object -First 1
        if ($exists) {
            return [PSCustomObject]@{
                status_code = 409
                body = [PSCustomObject]@{ error = "Duplicate application_id '$($check.application_id)'" }
            }
        }

        $isIso = Test-IsoDateString -Value $check.submitted_date
        $warning = if ($isIso) { $null } else { "submitted_date '$($check.submitted_date)' is not strict ISO-8601; preserved verbatim." }
        $newRecord = [PSCustomObject]@{
            application_id        = $check.application_id
            role                  = $check.role
            status                = $check.status
            submitted_date        = $check.submitted_date
            reviewer_role         = $check.reviewer_role
            submitted_date_is_iso = $isIso
            validation_warning    = $warning
            status_history        = @(
                [PSCustomObject]@{
                    from_status   = $null
                    to_status     = $check.status
                    actor_role    = $check.role
                    reason        = "Created via POST /api/applications"
                    timestamp_utc = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
                }
            )
        }
        $Store.Add($newRecord)
        return [PSCustomObject]@{
            status_code = 201
            body = [PSCustomObject]@{
                message = "Application created"
                data    = $newRecord
            }
        }
    }

    # GET /api/applications/{id}
    if ($Method -eq "GET" -and $Path -match '^/api/applications/([^/]+)$') {
        $targetId = $Matches[1]
        $rec = $Store | Where-Object { $_.application_id -eq $targetId } | Select-Object -First 1
        if (-not $rec) {
            return [PSCustomObject]@{
                status_code = 404
                body = [PSCustomObject]@{ error = "Application '$targetId' not found" }
            }
        }
        return [PSCustomObject]@{ status_code = 200; body = [PSCustomObject]@{ data = $rec } }
    }

    # PATCH /api/applications/{id}/status (STATUS update with RBAC + audit history)
    if ($Method -eq "PATCH" -and $Path -match '^/api/applications/([^/]+)/status$') {
        $targetId = $Matches[1]
        $rec = $Store | Where-Object { $_.application_id -eq $targetId } | Select-Object -First 1
        if (-not $rec) {
            return [PSCustomObject]@{
                status_code = 404
                body = [PSCustomObject]@{ error = "Application '$targetId' not found" }
            }
        }

        if ([string]::IsNullOrWhiteSpace($Body)) {
            return [PSCustomObject]@{
                status_code = 400
                body = [PSCustomObject]@{ error = "Empty request body" }
            }
        }
        try {
            $payload = $Body | ConvertFrom-Json
        }
        catch {
            return [PSCustomObject]@{
                status_code = 400
                body = [PSCustomObject]@{ error = "Invalid JSON payload" }
            }
        }

        $newStatus = if ($payload.PSObject.Properties["status"]) { [string]$payload.status } else { "" }
        $actorRole = if ($payload.PSObject.Properties["actor_role"]) { [string]$payload.actor_role } else { "" }
        $reason = if ($payload.PSObject.Properties["reason"]) { [string]$payload.reason } else { "" }

        $validStatuses = @("pending", "open", "closed")
        $validActors = @("requester", "agent", "owner", "recruiter", "viewer")

        if ($validStatuses -notcontains $newStatus) {
            return [PSCustomObject]@{
                status_code = 400
                body = [PSCustomObject]@{ error = "Invalid status '$newStatus': must be one of [pending, open, closed]" }
            }
        }
        if ($validActors -notcontains $actorRole) {
            return [PSCustomObject]@{
                status_code = 400
                body = [PSCustomObject]@{ error = "Invalid actor_role '$actorRole': must be one of [requester, agent, owner, recruiter, viewer]" }
            }
        }

        $fromStatus = $rec.status
        if ($actorRole -eq "viewer") {
            return [PSCustomObject]@{
                status_code = 403
                body = [PSCustomObject]@{ error = "Forbidden: viewer role is read-only across all states." }
            }
        }
        if ($fromStatus -eq $newStatus) {
            return [PSCustomObject]@{
                status_code = 400
                body = [PSCustomObject]@{ error = "Application '$targetId' is already in status '$fromStatus'." }
            }
        }
        if ($fromStatus -eq "closed" -and $newStatus -eq "pending") {
            return [PSCustomObject]@{
                status_code = 403
                body = [PSCustomObject]@{ error = "Forbidden: prohibited transition closed -> pending." }
            }
        }

        $rules = @{
            "pending->open"   = @{ actors = @("recruiter", "owner"); needsReason = $false }
            "pending->closed" = @{ actors = @("requester", "agent", "owner", "recruiter"); needsReason = $false }
            "open->pending"   = @{ actors = @("recruiter", "owner"); needsReason = $true }
            "open->closed"    = @{ actors = @("requester", "owner", "recruiter"); needsReason = $false }
            "closed->open"    = @{ actors = @("owner"); needsReason = $true }
        }
        $key = "$fromStatus->$newStatus"
        $rule = $rules[$key]

        if (-not ($rule.actors -contains $actorRole)) {
            return [PSCustomObject]@{
                status_code = 403
                body = [PSCustomObject]@{ error = "Forbidden: actor '$actorRole' cannot perform transition '$key'." }
            }
        }
        if ($rule.needsReason -and [string]::IsNullOrWhiteSpace($reason)) {
            return [PSCustomObject]@{
                status_code = 400
                body = [PSCustomObject]@{ error = "Transition '$key' requires a non-empty audit reason." }
            }
        }

        $entry = [PSCustomObject]@{
            from_status   = $fromStatus
            to_status     = $newStatus
            actor_role    = $actorRole
            reason        = $reason
            timestamp_utc = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
        }
        $rec.status = $newStatus
        $rec.status_history = @($rec.status_history) + @($entry)

        return [PSCustomObject]@{
            status_code = 200
            body = [PSCustomObject]@{
                message    = "Status updated: $fromStatus -> $newStatus"
                transition = $entry
                data       = $rec
            }
        }
    }

    return [PSCustomObject]@{
        status_code = 404
        body = [PSCustomObject]@{ error = "Endpoint not found: $Method $Path" }
    }
}
