param(
    [string]$Api = 'http://127.0.0.1:8086',
    [switch]$Interactive
)

$ErrorActionPreference = 'Stop'
$Api = $Api.TrimEnd('/')
$root = Split-Path -Parent $PSScriptRoot
$directory = Join-Path $root 'screenshots/powershell'
$script:sectionStarted = $false
if (-not $Interactive) {
    [void][IO.Directory]::CreateDirectory($directory)
}

function Start-DemoSection([string]$Name, [string]$Title) {
    $setup = 'PS hw6> $api = ''{0}''{2}PS hw6> $status = ''{1}''{2}' -f $Api, $status, "`n"
    if ($Interactive) {
        if ($script:sectionStarted) {
            Write-Host 'Take a screenshot, then press Enter for the next group' -ForegroundColor Yellow
            [void](Read-Host)
            if (-not [Console]::IsOutputRedirected) { Clear-Host }
        }
        $script:sectionStarted = $true
        Write-Host "`n$Title" -ForegroundColor Cyan
        Write-Host $setup
        return
    }
    $script:log = Join-Path $directory "$Name.log"
    [IO.File]::WriteAllText($script:log, "PowerShell $($PSVersionTable.PSVersion)`n`n$setup`n")
}

function Invoke-CapturedCurl([int]$ExpectedStatus, [scriptblock]$Command) {
    $prompt = 'PS hw6> ' + $Command.ToString().Trim()
    Write-Host $prompt -ForegroundColor Cyan
    $response = & $Command
    if ($LASTEXITCODE -ne 0) { throw "curl.exe exited with $LASTEXITCODE" }
    $output = $response -join "`n"
    if (-not $Interactive) {
        [IO.File]::AppendAllText($script:log, "$prompt`n$output`n`n")
    }
    Write-Host "$($output.Trim())`n"
    if ($output -notmatch "(?m)^HTTP $ExpectedStatus$") {
        throw "Expected HTTP $ExpectedStatus. The actual response is shown above."
    }
}

$status = '\nHTTP %{http_code}\n'
$temporary = [System.Collections.Generic.List[string]]::new()
$demoPaths = @('/members/69001', '/tools/69002', '/loans/69003', '/members/69004')
foreach ($path in $demoPaths) {
    $code = curl.exe -sS --max-time 5 -o NUL -w '%{http_code}' "$Api$path"
    if ($LASTEXITCODE -ne 0) {
        throw "Cannot reach the REST API at $Api. Start it with docker compose up -d --wait part2."
    }
    if ($code -ne '404') {
        throw "Expected an available demonstration ID at $path. HTTP status: $code"
    }
}

try {
    Start-DemoSection '01_members_crud' '[1/5] Members CRUD'
    Invoke-CapturedCurl 201 { '{"id":69001,"name":"Alex"}' | curl.exe -sS -w $status -H 'Content-Type: application/json' --data-binary '@-' "$api/members" }
    $temporary.Add('/members/69001')
    Invoke-CapturedCurl 200 { curl.exe -sS -w $status "$api/members/69001" }
    Invoke-CapturedCurl 200 { '{"name":"Alex Morgan"}' | curl.exe -sS -w $status -X PUT -H 'Content-Type: application/json' --data-binary '@-' "$api/members/69001" }
    Invoke-CapturedCurl 204 { curl.exe -sS -w $status -X DELETE "$api/members/69001" }
    [void]$temporary.Remove('/members/69001')
    Invoke-CapturedCurl 404 { curl.exe -sS -w $status "$api/members/69001" }

    Start-DemoSection '02_tools_crud' '[2/5] Tools CRUD'
    Invoke-CapturedCurl 201 { '{"id":69002,"name":"Drill","category":"woodworking","loan_days":7}' | curl.exe -sS -w $status -H 'Content-Type: application/json' --data-binary '@-' "$api/tools" }
    $temporary.Add('/tools/69002')
    Invoke-CapturedCurl 200 { curl.exe -sS -w $status "$api/tools/69002" }
    Invoke-CapturedCurl 200 { '{"name":"Bench drill","category":"woodworking","loan_days":5}' | curl.exe -sS -w $status -X PUT -H 'Content-Type: application/json' --data-binary '@-' "$api/tools/69002" }
    Invoke-CapturedCurl 204 { curl.exe -sS -w $status -X DELETE "$api/tools/69002" }
    [void]$temporary.Remove('/tools/69002')
    Invoke-CapturedCurl 404 { curl.exe -sS -w $status "$api/tools/69002" }

    Start-DemoSection '03_loans_crud' '[3/5] Loans CRUD'
    Invoke-CapturedCurl 201 { '{"id":69003,"member_id":1,"tool_id":101,"days":3}' | curl.exe -sS -w $status -H 'Content-Type: application/json' --data-binary '@-' "$api/loans" }
    $temporary.Add('/loans/69003')
    Invoke-CapturedCurl 200 { curl.exe -sS -w $status "$api/loans/69003" }
    Invoke-CapturedCurl 200 { '{"member_id":1,"tool_id":102,"days":4}' | curl.exe -sS -w $status -X PUT -H 'Content-Type: application/json' --data-binary '@-' "$api/loans/69003" }
    Invoke-CapturedCurl 204 { curl.exe -sS -w $status -X DELETE "$api/loans/69003" }
    [void]$temporary.Remove('/loans/69003')
    Invoke-CapturedCurl 404 { curl.exe -sS -w $status "$api/loans/69003" }

    Start-DemoSection '04_filter_and_relations' '[4/5] Filtering and related records'
    Invoke-CapturedCurl 200 { curl.exe -sS -w $status "$api/tools?category=woodworking&limit=2" }
    Invoke-CapturedCurl 200 { curl.exe -sS -w $status "$api/members/1/loans?limit=2" }

    Start-DemoSection '05_validation' '[5/5] Validation and conflicts'
    Invoke-CapturedCurl 400 { '{"id":69004}' | curl.exe -sS -w $status -H 'Content-Type: application/json' --data-binary '@-' "$api/members" }
    Invoke-CapturedCurl 400 { '{"id":69003,"member_id":1,"tool_id":101,"days":8}' | curl.exe -sS -w $status -H 'Content-Type: application/json' --data-binary '@-' "$api/loans" }
    Invoke-CapturedCurl 404 { curl.exe -sS -w $status "$api/loans/69003" }
    Invoke-CapturedCurl 409 { '{"id":1}' | curl.exe -sS -w $status -H 'Content-Type: application/json' --data-binary '@-' "$api/members" }
} finally {
    foreach ($path in $temporary) {
        $code = curl.exe -sS --max-time 5 -X DELETE -o NUL -w '%{http_code}' "$Api$path"
        if ($LASTEXITCODE -ne 0 -or $code -notin @('204', '404')) {
            Write-Warning "Could not remove temporary demonstration record at $path. HTTP status: $code"
        }
    }
}
