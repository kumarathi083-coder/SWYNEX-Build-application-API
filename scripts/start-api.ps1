<#
.SYNOPSIS
    Starts the SWYNEX Task 02 Application API server (create / list / status endpoints).
.DESCRIPTION
    Zero-dependency Windows PowerShell 5.1 REST API using System.Net.HttpListener.
    Loads data/original/practice-data.csv into an in-memory store (original file untouched).
#>
param(
    [int]$Port = 8081
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot "api-core.ps1")

$PracticeCsv = Join-Path $RepoRoot "data\original\practice-data.csv"
$IndexHtmlPath = Join-Path $RepoRoot "web\index.html"
$ValidationCsvPath = Join-Path $RepoRoot "validation\validation-results.csv"
$Store = New-ApplicationStore -PracticeCsvPath $PracticeCsv

$Prefix = "http://localhost:$Port/"
$Listener = New-Object System.Net.HttpListener
$Listener.Prefixes.Add($Prefix)
$Listener.Start()

Write-Output "SWYNEX Application API running at $Prefix (Loaded $($Store.Count) synthetic records)"
Write-Output "Endpoints: GET / | GET /api/health | GET /api/validation | GET /api/applications | GET /api/applications/{id} | POST /api/applications | PATCH /api/applications/{id}/status"
Write-Output "Press Ctrl+C to stop."

try {
    while ($Listener.IsListening) {
        $context = $Listener.GetContext()
        $req = $context.Request
        $res = $context.Response
        $path = $req.Url.AbsolutePath

        if ($req.HttpMethod -eq "GET" -and ($path -eq "/" -or $path -eq "/index.html") -and (Test-Path $IndexHtmlPath)) {
            $html = Get-Content -Path $IndexHtmlPath -Raw -Encoding UTF8
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($html)
            $res.StatusCode = 200
            $res.ContentType = "text/html; charset=utf-8"
            $res.ContentLength64 = $bytes.Length
            $res.OutputStream.Write($bytes, 0, $bytes.Length)
            $res.OutputStream.Close()
            continue
        }

        if ($req.HttpMethod -eq "GET" -and $path -eq "/api/validation" -and (Test-Path $ValidationCsvPath)) {
            $valRows = @(Import-Csv -Path $ValidationCsvPath)
            $json = $valRows | ConvertTo-Json -Depth 4
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
            $res.StatusCode = 200
            $res.ContentType = "application/json; charset=utf-8"
            $res.ContentLength64 = $bytes.Length
            $res.OutputStream.Write($bytes, 0, $bytes.Length)
            $res.OutputStream.Close()
            continue
        }

        $query = @{}
        foreach ($k in $req.QueryString.AllKeys) {
            if ($k) { $query[$k] = $req.QueryString[$k] }
        }

        $rawBody = ""
        if ($req.HasEntityBody) {
            $reader = New-Object System.IO.StreamReader($req.InputStream, $req.ContentEncoding)
            $rawBody = $reader.ReadToEnd()
        }

        $result = Invoke-ApiRoute -Method $req.HttpMethod -Path $path -Query $query -Body $rawBody -Store $Store
        $json = $result.body | ConvertTo-Json -Depth 8
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)

        $res.StatusCode = $result.status_code
        $res.ContentType = "application/json; charset=utf-8"
        $res.ContentLength64 = $bytes.Length
        $res.OutputStream.Write($bytes, 0, $bytes.Length)
        $res.OutputStream.Close()
    }
}
finally {
    $Listener.Stop()
    $Listener.Close()
}
