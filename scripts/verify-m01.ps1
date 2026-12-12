#Requires -Version 5.1
<#
.SYNOPSIS
    Runs the M01 local quality checks for the frontend and backend and writes a JSON report.

.DESCRIPTION
    Runs, in order and from explicit working directories:

      1. Environment preflight: PowerShell, repository paths, Node.js, npm, and the patched
         .NET 8 installation documented in README.md ("Local setup").
      2. Frontend (frontend/carnelian-academy-web): npm run lint, npm run test:run,
         npm run build, npm audit --audit-level=low, npm audit --omit=dev --audit-level=low.
         The explicit --audit-level=low overrides any npm_config_audit_level or .npmrc setting,
         and any reported vulnerability fails the audit check even if npm exits with 0.
      3. Backend: dotnet restore, dotnet build --no-restore, dotnet test --no-build --no-restore,
         and a NuGet vulnerability scan including transitive packages.
      4. Optional local SQL Server check (only with -IncludeLocalSql): the existing read-only
         LocalSqlServerIntegrationTests test against the local development database.

    The runner stops at the first failed check unless -ContinueOnFailure is given. Even with
    -ContinueOnFailure, a check whose prerequisite did not pass is reported NOT_RUN instead of
    running: backend Build and the NuGet scan need Restore; backend Tests and the optional SQL
    check need Build. So `dotnet test --no-build` never runs against
    stale binaries from an earlier build. It never
    installs software, changes dependencies, runs `npm audit fix`, applies migrations, modifies
    SQL Server data, starts development servers, or commits/pushes. Environment variables it sets
    (DOTNET_ROOT, DOTNET_ROOT_X64, PATH, CARNELIAN_LOCAL_SQL_TESTS) apply only to this PowerShell
    process and are restored before it exits.

    Exit codes:
      0  PASS: every check that ran passed.
      1  FAIL: at least one check failed (including the optional SQL check when requested), or
         the runner stopped because of an unexpected error. After an unexpected error the report
         lists only the stages reached so far and sets unexpectedError to true.
      2  FAIL: environment preflight failed (missing tool, path, or patched .NET runtime).
      3  FAIL: all checks passed, but the JSON report could not be written.

.PARAMETER IncludeLocalSql
    Also run the opt-in, read-only local SQL Server connectivity test. Requires the local
    development database described in README.md. Without this switch the test stays skipped.

.PARAMETER ContinueOnFailure
    Keep running later independent checks after a failed check. Checks that depend on the
    failed check are still NOT_RUN. The overall result is still FAIL.
    Does not apply to environment preflight failures.

.PARAMETER ReportPath
    Where to write the JSON report. Default: artifacts/verification/m01-latest.json under the
    repository root (ignored by Git).

.PARAMETER DotnetRoot
    Patched .NET 8 installation to select. Default: %LOCALAPPDATA%\Microsoft\CarnelianDotnet8.

.PARAMETER RepositoryRoot
    Repository to verify. Default: the parent of this script's folder.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify-m01.ps1

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify-m01.ps1 -IncludeLocalSql
#>
[CmdletBinding()]
param(
    [switch]$IncludeLocalSql,
    [switch]$ContinueOnFailure,
    [string]$ReportPath,
    [string]$DotnetRoot,
    [string]$RepositoryRoot
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------------------------

$ReportSchemaVersion = 1
$TaskId = 'M01-T05'
$RequiredRuntimeVersion = '8.0.34'
$FrontendDirectory = 'frontend/carnelian-academy-web'
$SolutionPath = 'backend/CarnelianAcademy.sln'
$TestProjectPath = 'backend/CarnelianAcademy.Tests/CarnelianAcademy.Tests.csproj'
$LocalSqlVariable = 'CARNELIAN_LOCAL_SQL_TESTS'
$LocalSqlTestFilter = 'FullyQualifiedName~CarnelianAcademy.Tests.LocalSqlServerIntegrationTests'
$DefaultDotnetRootDisplay = '%LOCALAPPDATA%\Microsoft\CarnelianDotnet8'

$ExitPass = 0
$ExitCheckFailed = 1
$ExitPreflightFailed = 2
$ExitReportFailed = 3

# ---------------------------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------------------------

function Get-NormalizedPath([string]$Path) {
    # Resolve relative to the PowerShell location, then upper-case the drive letter. Vitest can
    # load its runner twice when the working directory starts with a lower-case drive letter.
    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $full = [System.IO.Path]::GetFullPath($full)
    if ($full -match '^[a-z]:') {
        $full = $full.Substring(0, 1).ToUpperInvariant() + $full.Substring(1)
    }
    if ($full.Length -gt 3) {
        $full = $full.TrimEnd('\', '/')
    }
    return $full
}

$script:SavedEnvironment = @{}

function Set-ProcessEnvironment([string]$Name, $Value) {
    # $Value is untyped so $null removes the variable instead of becoming an empty string.
    if (-not $script:SavedEnvironment.ContainsKey($Name)) {
        $script:SavedEnvironment[$Name] = [Environment]::GetEnvironmentVariable($Name, 'Process')
    }
    [Environment]::SetEnvironmentVariable($Name, $Value, 'Process')
}

function Restore-ProcessEnvironment {
    foreach ($name in @($script:SavedEnvironment.Keys)) {
        [Environment]::SetEnvironmentVariable($name, $script:SavedEnvironment[$name], 'Process')
    }
    $script:SavedEnvironment.Clear()
}

function Get-ApplicationPath([string]$Name) {
    $command = Get-Command -Name $Name -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($command) { return $command.Source }
    return $null
}

function Get-JsonProperty($Object, [string]$Name) {
    if ($null -eq $Object) { return $null }
    $property = $Object.PSObject.Properties[$Name]
    if ($property) { return $property.Value }
    return $null
}

function ConvertTo-SafeVersion([string]$Text) {
    # Keep only a plain version token, so unexpected tool output never reaches the report.
    if ($Text -and $Text.Trim() -match '^v?\d+(\.\d+){1,3}(-[0-9A-Za-z.]+)?$') { return $Text.Trim() }
    return 'unrecognized'
}

function Get-VersionFromLines([string[]]$Lines) {
    foreach ($line in @($Lines)) {
        $version = ConvertTo-SafeVersion $line
        if ($version -ne 'unrecognized') { return $version }
    }
    return 'unrecognized'
}

function Remove-AnsiEscapes([string]$Text) {
    return ($Text -replace "\x1b\[[0-9;?]*[A-Za-z]", '')
}

# Runs a command without showing its output and returns its exit code and output lines.
function Invoke-Capture([string]$FilePath, [string[]]$Arguments) {
    $ErrorActionPreference = 'Continue'
    try {
        $lines = @(& $FilePath @Arguments 2>$null | ForEach-Object { [string]$_ })
        return @{ ExitCode = $LASTEXITCODE; Lines = $lines; Started = $true }
    } catch {
        return @{ ExitCode = $null; Lines = @(); Started = $false }
    }
}

function Write-Status([string]$Result, [string]$Text) {
    $colors = @{ PASS = 'Green'; FAIL = 'Red'; SKIPPED = 'Yellow'; NOT_RUN = 'DarkGray' }
    $label = $Result.Replace('_', ' ')
    Write-Host ("[{0}] {1}" -f $label, $Text) -ForegroundColor $colors[$Result]
}

# ---------------------------------------------------------------------------------------------
# Result model
# ---------------------------------------------------------------------------------------------

$script:Stages = New-Object System.Collections.ArrayList
# Result of every recorded check, keyed "Stage: Check", for prerequisite decisions.
$script:CheckResults = @{}
$script:StopRemaining = $false
$script:PreflightFailed = $false
$script:UnexpectedError = $false

function New-Stage([string]$Name) {
    Write-Host ''
    Write-Host ("=== {0} ===" -f $Name) -ForegroundColor Cyan
    $stage = [ordered]@{ name = $Name; result = 'NOT_RUN'; checks = (New-Object System.Collections.ArrayList) }
    [void]$script:Stages.Add($stage)
    return $stage
}

function Add-CheckResult {
    param(
        $Stage,
        [string]$Name,
        $Command,
        $WorkingDirectory,
        [bool]$Required,
        [string]$Result,
        $ExitCode,
        $DurationMs,
        $Message,
        $Details
    )
    # Command, WorkingDirectory, and Message are untyped so $null stays null in the report.
    $check = [ordered]@{
        name             = $Name
        command          = $Command
        workingDirectory = $WorkingDirectory
        required         = $Required
        result           = $Result
        exitCode         = $ExitCode
        durationMs       = $DurationMs
        message          = $Message
    }
    if ($null -ne $Details) { $check['details'] = $Details }
    [void]$Stage.checks.Add($check)
    $script:CheckResults[('{0}: {1}' -f $Stage.name, $Name)] = $Result

    $suffix = ''
    if ($null -ne $DurationMs) { $suffix = (' ({0:N1} s)' -f ($DurationMs / 1000.0)) }
    $text = $Name + $suffix
    if ($Message) { $text = $text + ' - ' + $Message }
    Write-Status $Result $text

    if ($Result -eq 'FAIL' -and -not $ContinueOnFailure) { $script:StopRemaining = $true }
}

function Add-PreflightResult($Stage, [string]$Name, [bool]$Passed, $Message, $ExitCode = $null) {
    $result = 'FAIL'
    if ($Passed) { $result = 'PASS' }
    if (-not $Passed) { $script:PreflightFailed = $true }
    Add-CheckResult -Stage $Stage -Name $Name -Command $null -WorkingDirectory $null -Required $true `
        -Result $result -ExitCode $ExitCode -DurationMs $null -Message $Message -Details $null
}

function Add-NotRun($Stage, [string]$Name, [string]$Command, [string]$WorkingDirectory, [string]$Message, [bool]$Required = $true) {
    Add-CheckResult -Stage $Stage -Name $Name -Command $Command -WorkingDirectory $WorkingDirectory -Required $Required `
        -Result 'NOT_RUN' -ExitCode $null -DurationMs $null -Message $Message -Details $null
}

# Runs one external verification command from a repository-relative working directory, streams
# its output to the console, and records the result. $Evaluate may inspect the captured output
# (kept in memory only, never written to the report) to add counts, and may turn an exit-code
# PASS into a FAIL; it can never turn a FAIL into a PASS. $DependsOn lists "Stage: Check" keys
# that must have passed; otherwise the check is NOT_RUN, even with -ContinueOnFailure.
function Invoke-Check {
    param(
        $Stage,
        [string]$Name,
        [string]$FilePath,
        [string[]]$Arguments,
        [string]$DisplayCommand,
        [string]$WorkingDirectory,
        [bool]$Required = $true,
        [scriptblock]$Evaluate,
        [hashtable]$Environment = @{},
        [string[]]$DependsOn = @()
    )

    if ($script:StopRemaining) {
        Add-NotRun $Stage $Name $DisplayCommand $WorkingDirectory 'Not run: an earlier check failed.' $Required
        return
    }

    $failedPrerequisites = @($DependsOn | Where-Object { $script:CheckResults[$_] -ne 'PASS' })
    if ($failedPrerequisites.Count -gt 0) {
        Add-NotRun $Stage $Name $DisplayCommand $WorkingDirectory `
            ('Not run: Prerequisite failed ({0}).' -f ($failedPrerequisites -join ', ')) $Required
        return
    }

    Write-Host ''
    Write-Host ("> {0}   [in {1}]" -f $DisplayCommand, $WorkingDirectory) -ForegroundColor Cyan

    # PowerShell variable names are case-insensitive, so do not reuse $name here ($Name is a parameter).
    $saved = @{}
    foreach ($variableName in $Environment.Keys) {
        $saved[$variableName] = [Environment]::GetEnvironmentVariable($variableName, 'Process')
        [Environment]::SetEnvironmentVariable($variableName, $Environment[$variableName], 'Process')
    }

    $exitCode = $null
    $captured = $null
    $startMessage = $null
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    Push-Location -LiteralPath (Join-Path $RepositoryRoot $WorkingDirectory)
    try {
        & $FilePath @Arguments | Tee-Object -Variable captured | Out-Host
        $exitCode = $LASTEXITCODE
    } catch {
        $startMessage = 'The command could not be started.'
    } finally {
        Pop-Location
        $stopwatch.Stop()
        foreach ($variableName in $saved.Keys) {
            [Environment]::SetEnvironmentVariable($variableName, $saved[$variableName], 'Process')
        }
    }

    $result = 'FAIL'
    $message = $startMessage
    $details = $null
    if ($null -ne $exitCode) {
        if ($exitCode -eq 0) { $result = 'PASS' } else { $message = "Exit code $exitCode." }
    }
    # Evaluate every command that ran, so a failed check still records parseable counts.
    if ($null -ne $exitCode -and $Evaluate) {
        $lines = @($captured | ForEach-Object { Remove-AnsiEscapes ([string]$_) })
        $evaluation = $null
        try {
            $evaluation = & $Evaluate $lines
        } catch {
            # Unparseable output never passes; the exception text is not recorded.
            $evaluation = @{ Failure = 'The command output could not be evaluated.' }
        }
        if ($evaluation) {
            if ($evaluation.ContainsKey('Details')) { $details = $evaluation.Details }
            if ($result -eq 'PASS' -and $evaluation.ContainsKey('Failure') -and $evaluation.Failure) {
                $result = 'FAIL'
                $message = $evaluation.Failure
            }
        }
    }

    Add-CheckResult -Stage $Stage -Name $Name -Command $DisplayCommand -WorkingDirectory $WorkingDirectory `
        -Required $Required -Result $result -ExitCode $exitCode -DurationMs ([int]$stopwatch.ElapsedMilliseconds) `
        -Message $message -Details $details
}

# ---------------------------------------------------------------------------------------------
# Output evaluators (output stays in memory; only counts reach the report)
# ---------------------------------------------------------------------------------------------

function Get-DotnetTestSummary([string[]]$Lines) {
    $summary = $null
    foreach ($line in $Lines) {
        $match = [regex]::Match($line, 'Failed:\s*(\d+),\s*Passed:\s*(\d+),\s*Skipped:\s*(\d+),\s*Total:\s*(\d+)')
        if ($match.Success) {
            if (-not $summary) { $summary = [ordered]@{ passed = 0; failed = 0; skipped = 0; total = 0 } }
            $summary.failed += [int]$match.Groups[1].Value
            $summary.passed += [int]$match.Groups[2].Value
            $summary.skipped += [int]$match.Groups[3].Value
            $summary.total += [int]$match.Groups[4].Value
        }
    }
    return $summary
}

$EvaluateDotnetTests = {
    param([string[]]$Lines)
    $summary = Get-DotnetTestSummary $Lines
    if (-not $summary) { return @{ Failure = 'Could not read the test summary.' } }
    return @{ Details = @{ tests = $summary } }
}

$EvaluateLocalSqlTest = {
    param([string[]]$Lines)
    $summary = Get-DotnetTestSummary $Lines
    if (-not $summary) { return @{ Failure = 'Could not read the test summary.' } }
    $result = @{ Details = @{ tests = $summary } }
    if ($summary.total -lt 1 -or $summary.passed -lt 1 -or $summary.skipped -gt 0 -or $summary.failed -gt 0) {
        $result.Failure = 'The local SQL Server test did not run and pass (it was skipped or not found).'
    }
    return $result
}

$EvaluateVitest = {
    param([string[]]$Lines)
    foreach ($line in $Lines) {
        if ($line -match '^\s*Tests\s+.*\((\d+)\)\s*$') {
            $tests = [ordered]@{ passed = 0; failed = 0; skipped = 0; total = [int]$Matches[1] }
            if ($line -match '(\d+)\s+passed') { $tests.passed = [int]$Matches[1] }
            if ($line -match '(\d+)\s+failed') { $tests.failed = [int]$Matches[1] }
            if ($line -match '(\d+)\s+skipped') { $tests.skipped = [int]$Matches[1] }
            return @{ Details = @{ tests = $tests } }
        }
    }
    return @{}
}

# npm audit summary lines: "found 0 vulnerabilities" (none found), "2 vulnerabilities (1 low,
# 1 critical)" (several), and "1 critical severity vulnerability" (one). This is a fail-safe in
# addition to the exit code (which --audit-level=low already makes strict): a reported
# vulnerability fails the check even if npm exited with 0, and output without a recognized
# summary never passes. Unrecognized output adds no counts.
$EvaluateNpmAudit = {
    param([string[]]$Lines)
    $details = $null
    foreach ($line in $Lines) {
        if ($line -match '^\s*found\s+(\d+)\s+vulnerabilit(?:y|ies)\b') {
            $details = [ordered]@{ vulnerabilities = [int]$Matches[1] }
            break
        }
        if ($line -match '^\s*(\d+)\s+vulnerabilit(?:y|ies)\s*\(([^)]*)\)\s*$') {
            $details = [ordered]@{ vulnerabilities = [int]$Matches[1] }
            $bySeverity = [ordered]@{}
            foreach ($part in ($Matches[2] -split ',')) {
                if ($part.Trim() -match '^(\d+)\s+(info|low|moderate|high|critical)$') { $bySeverity[$Matches[2]] = [int]$Matches[1] }
            }
            if ($bySeverity.Count -gt 0) { $details['bySeverity'] = $bySeverity }
            break
        }
        if ($line -match '^\s*(\d+)\s+(info|low|moderate|high|critical)\s+severity\s+vulnerabilit(?:y|ies)\s*$') {
            $bySeverity = [ordered]@{}
            $bySeverity[$Matches[2]] = [int]$Matches[1]
            $details = [ordered]@{ vulnerabilities = [int]$Matches[1]; bySeverity = $bySeverity }
            break
        }
    }
    if ($null -eq $details) { return @{ Failure = 'Could not read the audit summary.' } }
    $result = @{ Details = $details }
    if ($details.vulnerabilities -gt 0) { $result.Failure = ('{0} vulnerabilit{1} reported.' -f $details.vulnerabilities, $(if ($details.vulnerabilities -eq 1) { 'y' } else { 'ies' })) }
    return $result
}

$EvaluateNuGetScan = {
    param([string[]]$Lines)
    # Ignore any banner text before the JSON document.
    $start = -1
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i].TrimStart().StartsWith('{')) { $start = $i; break }
    }
    if ($start -lt 0) { return @{ Failure = 'Could not read the vulnerability scan output.' } }
    try {
        $json = ($Lines[$start..($Lines.Count - 1)] -join "`n") | ConvertFrom-Json
    } catch {
        return @{ Failure = 'Could not read the vulnerability scan output.' }
    }
    $projects = @(Get-JsonProperty $json 'projects')
    if ($projects.Count -eq 0) { return @{ Failure = 'The vulnerability scan reported no projects.' } }

    $vulnerable = 0
    foreach ($project in $projects) {
        foreach ($framework in @(Get-JsonProperty $project 'frameworks')) {
            if ($null -eq $framework) { continue }
            $packages = @(Get-JsonProperty $framework 'topLevelPackages') + @(Get-JsonProperty $framework 'transitivePackages')
            foreach ($package in $packages) {
                if ($null -ne $package -and @(Get-JsonProperty $package 'vulnerabilities' | Where-Object { $_ }).Count -gt 0) {
                    $vulnerable++
                }
            }
        }
    }
    # Any diagnostic (error or warning) can mean advisory data was not retrieved for every
    # package, so the scan is not reported clean. Diagnostic text is not copied into the report.
    $diagnostics = @(@(Get-JsonProperty $json 'problems') | Where-Object { $_ })
    $errors = @($diagnostics | Where-Object { (Get-JsonProperty $_ 'level') -eq 'error' }).Count
    $warnings = $diagnostics.Count - $errors
    # Advisory data comes from remote package sources; local folder sources provide none.
    $remoteSources = @(@(Get-JsonProperty $json 'sources') | Where-Object { $_ -is [string] -and $_ -match '^https?://' }).Count

    $result = @{ Details = [ordered]@{
            projects = $projects.Count; vulnerablePackages = $vulnerable; errors = $errors; warnings = $warnings
            remoteSources = $remoteSources
        } }
    if ($vulnerable -gt 0) { $result.Failure = "$vulnerable vulnerable package(s) reported." }
    elseif ($errors -gt 0) { $result.Failure = 'The vulnerability scan reported errors.' }
    elseif ($warnings -gt 0) { $result.Failure = 'The vulnerability scan reported warnings; advisory data may be incomplete.' }
    elseif ($remoteSources -eq 0) { $result.Failure = 'The vulnerability scan used no remote package source; advisory data was not retrieved.' }
    return $result
}

# ---------------------------------------------------------------------------------------------
# Report
# ---------------------------------------------------------------------------------------------

function Get-GitInfo {
    $info = [ordered]@{ branch = 'unavailable'; commit = 'unavailable'; workingTreeClean = $null }
    $git = Get-ApplicationPath 'git'
    if (-not $git) { return $info }

    $branch = Invoke-Capture $git @('-C', $RepositoryRoot, 'rev-parse', '--abbrev-ref', 'HEAD')
    if ($branch.ExitCode -eq 0 -and $branch.Lines.Count -gt 0 -and $branch.Lines[0] -match '^[\w./-]+$') {
        $info.branch = $branch.Lines[0]
    }
    $commit = Invoke-Capture $git @('-C', $RepositoryRoot, 'rev-parse', 'HEAD')
    if ($commit.ExitCode -eq 0 -and $commit.Lines.Count -gt 0 -and $commit.Lines[0] -match '^[0-9a-f]{40}$') {
        $info.commit = $commit.Lines[0]
    }
    $status = Invoke-Capture $git @('-C', $RepositoryRoot, 'status', '--porcelain')
    if ($status.ExitCode -eq 0) {
        $info.workingTreeClean = (@($status.Lines | Where-Object { $_ }).Count -eq 0)
    }
    return $info
}

function Get-Summary {
    $counts = [ordered]@{ passed = 0; failed = 0; skipped = 0; notRun = 0 }
    $failedChecks = New-Object System.Collections.ArrayList
    foreach ($stage in $script:Stages) {
        $results = @($stage.checks | ForEach-Object { $_.result })
        if ($results -contains 'FAIL') { $stage.result = 'FAIL' }
        elseif ($results.Count -gt 0 -and @($results | Where-Object { $_ -ne 'SKIPPED' }).Count -eq 0) { $stage.result = 'SKIPPED' }
        elseif ($results -contains 'PASS') { $stage.result = 'PASS' }
        else { $stage.result = 'NOT_RUN' }

        foreach ($check in $stage.checks) {
            switch ($check.result) {
                'PASS' { $counts.passed++ }
                'FAIL' { $counts.failed++; [void]$failedChecks.Add(('{0}: {1}' -f $stage.name, $check.name)) }
                'SKIPPED' { $counts.skipped++ }
                default { $counts.notRun++ }
            }
        }
    }

    $exitCode = $ExitPass
    if ($script:PreflightFailed) { $exitCode = $ExitPreflightFailed }
    elseif ($counts.failed -gt 0 -or $script:UnexpectedError) { $exitCode = $ExitCheckFailed }

    $result = 'PASS'
    if ($exitCode -ne $ExitPass) { $result = 'FAIL' }
    return [ordered]@{
        result          = $result
        exitCode        = $exitCode
        unexpectedError = $script:UnexpectedError
        counts          = $counts
        failedChecks    = @($failedChecks)
    }
}

# ---------------------------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------------------------

$startedAt = [DateTime]::UtcNow
$overallStopwatch = [System.Diagnostics.Stopwatch]::StartNew()
$startLocation = Get-Location

$dotnetRootDisplay = $DefaultDotnetRootDisplay
if ($DotnetRoot) { $dotnetRootDisplay = 'custom (-DotnetRoot)' }
elseif ($env:LOCALAPPDATA) { $DotnetRoot = Join-Path $env:LOCALAPPDATA 'Microsoft\CarnelianDotnet8' }

if (-not $RepositoryRoot) { $RepositoryRoot = Split-Path -Parent $PSScriptRoot }
$RepositoryRoot = Get-NormalizedPath $RepositoryRoot
if (-not $ReportPath) { $ReportPath = Join-Path $RepositoryRoot 'artifacts\verification\m01-latest.json' }
$ReportPath = Get-NormalizedPath $ReportPath

$tools = [ordered]@{
    powershell        = $PSVersionTable.PSVersion.ToString()
    node              = $null
    npm               = $null
    dotnetSdk         = $null
    netCoreRuntime    = $null
    aspNetCoreRuntime = $null
    dotnetInstallation = $dotnetRootDisplay
}

Write-Host ("Carnelian Academy verification ({0})" -f $TaskId) -ForegroundColor Cyan
Write-Host ("Options: IncludeLocalSql={0}, ContinueOnFailure={1}" -f [bool]$IncludeLocalSql, [bool]$ContinueOnFailure)

$finalExitCode = $ExitCheckFailed
try {
    # --- Stage 1: environment preflight --------------------------------------------------------
    $preflight = New-Stage 'Environment preflight'

    Add-PreflightResult $preflight 'PowerShell 5.1 or later' ($PSVersionTable.PSVersion.Major -ge 5) $null

    foreach ($path in @($FrontendDirectory, "$FrontendDirectory/package.json", "$FrontendDirectory/package-lock.json", $SolutionPath, $TestProjectPath)) {
        $exists = Test-Path -LiteralPath (Join-Path $RepositoryRoot $path)
        $message = $null
        if (-not $exists) { $message = "Not found: $path" }
        Add-PreflightResult $preflight "Repository path $path" $exists $message
    }

    $node = Get-ApplicationPath 'node.exe'
    if ($node) {
        $version = Invoke-Capture $node @('--version')
        $tools.node = Get-VersionFromLines $version.Lines
        Add-PreflightResult $preflight 'Node.js available' ($version.ExitCode -eq 0) $null $version.ExitCode
    } else {
        Add-PreflightResult $preflight 'Node.js available' $false 'node was not found on PATH. Install Node.js (see README "Frontend").'
    }

    $npm = Get-ApplicationPath 'npm.cmd'
    if ($npm) {
        $version = Invoke-Capture $npm @('--version')
        $tools.npm = Get-VersionFromLines $version.Lines
        Add-PreflightResult $preflight 'npm available' ($version.ExitCode -eq 0) $null $version.ExitCode
    } else {
        Add-PreflightResult $preflight 'npm available' $false 'npm was not found on PATH. Install Node.js with npm (see README "Frontend").'
    }

    # Select the patched .NET installation for this process only (README "Local setup").
    $dotnet = $null
    if ($DotnetRoot -and (Test-Path -LiteralPath (Join-Path $DotnetRoot 'dotnet.exe'))) {
        $DotnetRoot = Get-NormalizedPath $DotnetRoot
        $dotnet = Join-Path $DotnetRoot 'dotnet.exe'
        Set-ProcessEnvironment 'DOTNET_ROOT' $DotnetRoot
        Set-ProcessEnvironment 'DOTNET_ROOT_X64' $DotnetRoot
        Set-ProcessEnvironment 'PATH' ($DotnetRoot + [IO.Path]::PathSeparator + $env:PATH)
        Add-PreflightResult $preflight 'Patched .NET installation present' $true $null
    } else {
        Add-PreflightResult $preflight 'Patched .NET installation present' $false `
            "dotnet.exe not found in $dotnetRootDisplay. Install the patched .NET 8 SDK as described in README ""Local setup""."
    }

    if ($dotnet) {
        $selected = Get-ApplicationPath 'dotnet.exe'
        Add-PreflightResult $preflight 'Patched dotnet selected on PATH' ($selected -and ($selected -ieq $dotnet)) $null

        $sdk = Invoke-Capture $dotnet @('--version')
        $tools.dotnetSdk = Get-VersionFromLines $sdk.Lines
        Add-PreflightResult $preflight '.NET SDK available' ($sdk.ExitCode -eq 0 -and $tools.dotnetSdk -like '8.0.*') `
            ("SDK " + $tools.dotnetSdk) $sdk.ExitCode

        $runtimes = Invoke-Capture $dotnet @('--list-runtimes')
        foreach ($framework in @('Microsoft.NETCore.App', 'Microsoft.AspNetCore.App')) {
            $expectedLocation = [regex]::Escape((Join-Path $DotnetRoot "shared\$framework"))
            $found = @($runtimes.Lines | Where-Object {
                    $_ -match ('^' + [regex]::Escape($framework) + ' ' + [regex]::Escape($RequiredRuntimeVersion) + ' \[' + $expectedLocation + '\]$')
                }).Count -gt 0
            if ($found) {
                if ($framework -eq 'Microsoft.NETCore.App') { $tools.netCoreRuntime = $RequiredRuntimeVersion }
                else { $tools.aspNetCoreRuntime = $RequiredRuntimeVersion }
            }
            $message = $null
            if (-not $found) { $message = "$framework $RequiredRuntimeVersion was not found in the patched installation." }
            Add-PreflightResult $preflight "$framework $RequiredRuntimeVersion selected" $found $message $runtimes.ExitCode
        }
    }

    if ($script:PreflightFailed) { $script:StopRemaining = $true }
    $notRunMessage = 'Not run: environment preflight failed.'

    # --- Stage 2: frontend ---------------------------------------------------------------------
    $frontend = New-Stage 'Frontend'
    $frontendChecks = @(
        @{ Name = 'Lint'; Arguments = @('run', 'lint'); Evaluate = $null },
        @{ Name = 'Unit tests'; Arguments = @('run', 'test:run'); Evaluate = $EvaluateVitest },
        @{ Name = 'Build'; Arguments = @('run', 'build'); Evaluate = $null },
        # --audit-level=low on the command line takes precedence over npm_config_audit_level and
        # .npmrc, so a permissive user or global setting cannot make npm exit 0 on vulnerabilities.
        @{ Name = 'Dependency audit'; Arguments = @('audit', '--audit-level=low'); Evaluate = $EvaluateNpmAudit },
        @{ Name = 'Production dependency audit'; Arguments = @('audit', '--omit=dev', '--audit-level=low'); Evaluate = $EvaluateNpmAudit }
    )
    foreach ($check in $frontendChecks) {
        $display = 'npm ' + ($check.Arguments -join ' ')
        if ($script:PreflightFailed) { Add-NotRun $frontend $check.Name $display $FrontendDirectory $notRunMessage; continue }
        Invoke-Check -Stage $frontend -Name $check.Name -FilePath $npm -Arguments $check.Arguments `
            -DisplayCommand $display -WorkingDirectory $FrontendDirectory -Evaluate $check.Evaluate
    }

    # --- Stage 3: backend ----------------------------------------------------------------------
    # The opt-in SQL test must stay skipped here, even if the variable is set in the caller's session.
    Set-ProcessEnvironment $LocalSqlVariable $null

    $backend = New-Stage 'Backend'
    # --no-restore and --no-build reuse earlier outputs, so each step needs its prerequisite to
    # have passed in this run; otherwise it would use stale assets or binaries.
    $backendChecks = @(
        @{ Name = 'Restore'; Arguments = @('restore', $SolutionPath); Evaluate = $null; DependsOn = @() },
        @{ Name = 'Build'; Arguments = @('build', $SolutionPath, '--no-restore'); Evaluate = $null; DependsOn = @('Backend: Restore') },
        @{ Name = 'Tests'; Arguments = @('test', $SolutionPath, '--no-build', '--no-restore'); Evaluate = $EvaluateDotnetTests; DependsOn = @('Backend: Build') },
        @{ Name = 'NuGet vulnerability scan'; Arguments = @('list', $SolutionPath, 'package', '--vulnerable', '--include-transitive', '--format', 'json'); Evaluate = $EvaluateNuGetScan; DependsOn = @('Backend: Restore') }
    )
    foreach ($check in $backendChecks) {
        $display = 'dotnet ' + ($check.Arguments -join ' ')
        if ($script:PreflightFailed) { Add-NotRun $backend $check.Name $display '.' $notRunMessage; continue }
        Invoke-Check -Stage $backend -Name $check.Name -FilePath $dotnet -Arguments $check.Arguments `
            -DisplayCommand $display -WorkingDirectory '.' -Evaluate $check.Evaluate -DependsOn $check.DependsOn
    }

    # --- Stage 4: optional local SQL Server check ----------------------------------------------
    $sql = New-Stage 'Local SQL Server (optional)'
    $sqlArguments = @('test', $SolutionPath, '--no-build', '--no-restore', '--filter', $LocalSqlTestFilter)
    $sqlDisplay = "dotnet $($sqlArguments -join ' ')  ($LocalSqlVariable=1)"
    if (-not $IncludeLocalSql) {
        Add-CheckResult -Stage $sql -Name 'Local SQL Server connectivity test' -Command $sqlDisplay -WorkingDirectory '.' `
            -Required $false -Result 'SKIPPED' -ExitCode $null -DurationMs $null -Message 'Not requested; use -IncludeLocalSql.' -Details $null
    } elseif ($script:PreflightFailed) {
        Add-NotRun $sql 'Local SQL Server connectivity test' $sqlDisplay '.' $notRunMessage $false
    } else {
        Invoke-Check -Stage $sql -Name 'Local SQL Server connectivity test' -FilePath $dotnet -Arguments $sqlArguments `
            -DisplayCommand $sqlDisplay -WorkingDirectory '.' -Required $false -Evaluate $EvaluateLocalSqlTest `
            -Environment @{ $LocalSqlVariable = '1' } -DependsOn @('Backend: Build')
    }
} catch {
    # Record a generic failure; exception details and stack traces are not written to the report.
    $script:UnexpectedError = $true
    Write-Host ''
    Write-Status 'FAIL' 'The verification runner stopped because of an unexpected error.'
} finally {
    Restore-ProcessEnvironment
    Set-Location -LiteralPath $startLocation.Path
}

# --- Summary and report ----------------------------------------------------------------------
$overallStopwatch.Stop()
$summary = Get-Summary
$finalExitCode = $summary.exitCode

$report = [ordered]@{
    schemaVersion = $ReportSchemaVersion
    task          = $TaskId
    # Invariant culture: ':' in a custom format string is otherwise the culture's time separator.
    generatedAtUtc = $startedAt.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [System.Globalization.CultureInfo]::InvariantCulture)
    durationMs    = [int]$overallStopwatch.ElapsedMilliseconds
    git           = Get-GitInfo
    options       = [ordered]@{ includeLocalSql = [bool]$IncludeLocalSql; continueOnFailure = [bool]$ContinueOnFailure }
    tools         = $tools
    stages        = @($script:Stages)
    result        = $summary.result
    exitCode      = $summary.exitCode
    unexpectedError = $summary.unexpectedError
    counts        = $summary.counts
    failedChecks  = $summary.failedChecks
}

$reportWritten = $false
try {
    $reportDirectory = Split-Path -Parent $ReportPath
    if (-not (Test-Path -LiteralPath $reportDirectory)) {
        New-Item -ItemType Directory -Path $reportDirectory -Force | Out-Null
    }
    $json = $report | ConvertTo-Json -Depth 8
    [System.IO.File]::WriteAllText($ReportPath, $json, (New-Object System.Text.UTF8Encoding $false))
    $reportWritten = $true
} catch {
    Write-Host ''
    Write-Status 'FAIL' 'The JSON report could not be written. Check -ReportPath and folder permissions.'
    if ($finalExitCode -eq $ExitPass) { $finalExitCode = $ExitReportFailed }
}

Write-Host ''
Write-Host '=== Summary ===' -ForegroundColor Cyan
foreach ($stage in $script:Stages) { Write-Status $stage.result $stage.name }
Write-Host ('Checks: {0} passed, {1} failed, {2} skipped, {3} not run' -f `
        $summary.counts.passed, $summary.counts.failed, $summary.counts.skipped, $summary.counts.notRun)
if ($reportWritten) {
    $displayPath = $ReportPath
    if ($ReportPath.StartsWith($RepositoryRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
        $displayPath = $ReportPath.Substring($RepositoryRoot.Length + 1)
    }
    Write-Host "Report: $displayPath"
}

$overall = 'PASS'
if ($finalExitCode -ne $ExitPass) { $overall = 'FAIL' }
Write-Status $overall ("Overall result (exit code {0})" -f $finalExitCode)
exit $finalExitCode
