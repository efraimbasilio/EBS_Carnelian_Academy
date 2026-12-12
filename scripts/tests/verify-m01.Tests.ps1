#Requires -Version 5.1
<#
.SYNOPSIS
    Automated tests for scripts/verify-m01.ps1.

.DESCRIPTION
    Runs the verification runner against a temporary fake repository with fake node, npm, and
    dotnet executables (compiled locally with Add-Type), so no real build, test, audit, network,
    or SQL Server access happens. Uses only built-in PowerShell; no test framework is required.
    Temporary files are created under the user's temp folder and deleted afterwards.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/tests/verify-m01.Tests.ps1
#>
[CmdletBinding()]
param()

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$RunnerPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'verify-m01.ps1'
$PowerShellExe = Join-Path $PSHOME 'powershell.exe'
$WorkRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('carnelian-verify-tests-' + [guid]::NewGuid().ToString('N'))

$script:Passed = 0
$script:Failed = New-Object System.Collections.ArrayList
$script:AllRuns = New-Object System.Collections.ArrayList
$script:CurrentTest = 'setup'

function Assert-That([bool]$Condition, [string]$Description) {
    if ($Condition) { $script:Passed++ }
    else { [void]$script:Failed.Add("$($script:CurrentTest): $Description") }
}

# ---------------------------------------------------------------------------------------------
# Test doubles
# ---------------------------------------------------------------------------------------------

# One fake executable plays node, npm, and dotnet according to its file name. It appends each
# invocation to FAKE_TOOL_LOG and fails when the invocation starts with a FAKE_TOOL_FAIL entry.
$FakeToolSource = @'
using System;
using System.IO;

public static class FakeTool
{
    static readonly string[] Severities = { "info", "low", "moderate", "high", "critical" };

    // Prints the '|'-separated lines of an environment variable; false when it is not set.
    static bool PrintRaw(string variable)
    {
        string text = Environment.GetEnvironmentVariable(variable);
        if (string.IsNullOrEmpty(text)) { return false; }
        foreach (string outputLine in text.Split('|')) { Console.WriteLine(outputLine); }
        return true;
    }

    // Emulates npm's exit code: 1 when the highest reported severity is at or above the effective
    // audit level. Like npm, --audit-level on the command line wins over npm_config_audit_level.
    static int AuditExitCode(string[] args)
    {
        string exitText = Environment.GetEnvironmentVariable("FAKE_AUDIT_EXIT");
        if (!string.IsNullOrEmpty(exitText)) { return int.Parse(exitText); }
        string severity = Environment.GetEnvironmentVariable("FAKE_AUDIT_SEVERITY");
        if (string.IsNullOrEmpty(severity)) { return 1; }
        string level = null;
        foreach (string arg in args) { if (arg.StartsWith("--audit-level=", StringComparison.Ordinal)) { level = arg.Substring(14); } }
        if (level == null) { level = Environment.GetEnvironmentVariable("npm_config_audit_level"); }
        if (string.IsNullOrEmpty(level)) { level = "info"; }
        if (level == "none") { return 0; }
        return Array.IndexOf(Severities, severity) >= Array.IndexOf(Severities, level) ? 1 : 0;
    }

    public static int Main(string[] args)
    {
        string exe = System.Diagnostics.Process.GetCurrentProcess().MainModule.FileName;
        string name = Path.GetFileNameWithoutExtension(exe).ToLowerInvariant();
        if (name == "npm-fake") { name = "npm"; }
        string line = name + (args.Length > 0 ? " " + string.Join(" ", args) : "");

        string sqlVariable = Environment.GetEnvironmentVariable("CARNELIAN_LOCAL_SQL_TESTS");
        string logLine = line;
        if (name == "dotnet" && args.Length > 0 && args[0] == "test")
        {
            logLine += " [CARNELIAN_LOCAL_SQL_TESTS=" + (sqlVariable ?? "unset") + "]";
        }
        string log = Environment.GetEnvironmentVariable("FAKE_TOOL_LOG");
        if (!string.IsNullOrEmpty(log)) { File.AppendAllText(log, logLine + Environment.NewLine); }

        // Output that must never reach the JSON report.
        Console.WriteLine("fake tool output FAKE-SECRET-OUTPUT Password=Synthetic-Output-Secret");

        string fail = Environment.GetEnvironmentVariable("FAKE_TOOL_FAIL");
        if (!string.IsNullOrEmpty(fail))
        {
            foreach (string pattern in fail.Split(';'))
            {
                if (pattern.Length > 0 && line.StartsWith(pattern, StringComparison.Ordinal))
                {
                    Console.Error.WriteLine("simulated failure");
                    return 1;
                }
            }
        }

        string first = args.Length > 0 ? args[0] : "";
        if (name == "node" && first == "--version")
        {
            // FAKE_MOVE_ON_NODE_VERSION: a folder that disappears after the preflight path checks.
            string vanishing = Environment.GetEnvironmentVariable("FAKE_MOVE_ON_NODE_VERSION");
            if (!string.IsNullOrEmpty(vanishing) && Directory.Exists(vanishing)) { Directory.Move(vanishing, vanishing + "-moved"); }
            Console.WriteLine("v24.23.0");
            return 0;
        }
        if (name == "npm" && first == "--version") { Console.WriteLine("11.16.0"); return 0; }
        if (name == "npm" && line == "npm run test:run")
        {
            // FAKE_VITEST_OUTPUT: replacement output with exit code 0.
            if (!PrintRaw("FAKE_VITEST_OUTPUT")) { Console.WriteLine("      Tests  160 passed (160)"); }
            return 0;
        }
        if (name == "npm" && first == "audit")
        {
            // FAKE_AUDIT_OUTPUT: '|'-separated audit output. The exit code is FAKE_AUDIT_EXIT, else
            // npm's level rule for FAKE_AUDIT_SEVERITY, else 1. FAKE_AUDIT_TARGET limits it to the
            // "full" or the "production" (--omit=dev) audit; by default it applies to both.
            bool production = Array.IndexOf(args, "--omit=dev") >= 0;
            string target = Environment.GetEnvironmentVariable("FAKE_AUDIT_TARGET") ?? "";
            bool applies = target == "" || (target == "production") == production;
            if (applies && PrintRaw("FAKE_AUDIT_OUTPUT")) { return AuditExitCode(args); }
            Console.WriteLine("found 0 vulnerabilities");
            return 0;
        }

        if (name == "dotnet")
        {
            string root = Path.GetDirectoryName(exe);
            if (first == "--version") { Console.WriteLine("8.0.428"); return 0; }
            if (first == "--list-runtimes")
            {
                string version = Environment.GetEnvironmentVariable("FAKE_RUNTIME_VERSION") ?? "8.0.34";
                Console.WriteLine("Microsoft.AspNetCore.App " + version + " [" + root + "\\shared\\Microsoft.AspNetCore.App]");
                Console.WriteLine("Microsoft.NETCore.App " + version + " [" + root + "\\shared\\Microsoft.NETCore.App]");
                return 0;
            }
            if (first == "list")
            {
                if (Environment.GetEnvironmentVariable("FAKE_LIST_FAIL") == "1")
                {
                    // What dotnet prints when an advisory source is unreachable.
                    Console.WriteLine("error: Unable to load the service index for source https://example.invalid/v3/index.json.");
                    return 1;
                }
                // FAKE_LIST_OUTPUT: replacement output with exit code 0.
                if (PrintRaw("FAKE_LIST_OUTPUT")) { return 0; }
                string packages =Environment.GetEnvironmentVariable("FAKE_VULNERABLE") == "1"
                    ? ",\"frameworks\":[{\"framework\":\"net8.0\",\"topLevelPackages\":[],\"transitivePackages\":[{\"id\":\"Example.Package\",\"resolvedVersion\":\"1.0.0\",\"vulnerabilities\":[{\"severity\":\"High\",\"advisoryurl\":\"https://example.invalid/advisory\"}]}]}]"
                    : "";
                string sources = Environment.GetEnvironmentVariable("FAKE_NUGET_NO_REMOTE") == "1"
                    ? "[\"C:/fake/packages\"]"
                    : "[\"https://api.nuget.org/v3/index.json\",\"C:/fake/packages\"]";
                string problems = Environment.GetEnvironmentVariable("FAKE_NUGET_WARNING") == "1"
                    ? ",\"problems\":[{\"project\":\"C:/fake/Api.csproj\",\"level\":\"warning\",\"text\":\"FAKE-DIAGNOSTIC-TEXT advisory data incomplete\"}]"
                    : Environment.GetEnvironmentVariable("FAKE_NUGET_ERROR") == "1"
                        ? ",\"problems\":[{\"project\":\"C:/fake/Api.csproj\",\"level\":\"error\",\"text\":\"FAKE-DIAGNOSTIC-TEXT advisory source failed\"}]"
                        : "";
                Console.WriteLine("{\"version\":1,\"parameters\":\"--vulnerable --include-transitive\",\"sources\":" + sources + problems + ",\"projects\":[{\"path\":\"C:/fake/Api.csproj\"" + packages + "},{\"path\":\"C:/fake/Tests.csproj\"}]}");
                return 0;
            }
            if (first == "test")
            {
                bool filtered = Array.IndexOf(args, "--filter") >= 0;
                if (!filtered)
                {
                    // FAKE_TEST_OUTPUT: replacement output with exit code 0.
                    if (PrintRaw("FAKE_TEST_OUTPUT")) { return 0; }
                    if (Environment.GetEnvironmentVariable("FAKE_TEST_FAIL") == "1")
                    {
                        Console.WriteLine("Failed!  - Failed:     2, Passed:    58, Skipped:     1, Total:    61, Duration: 1 s");
                        return 1;
                    }
                    Console.WriteLine("Passed!  - Failed:     0, Passed:    60, Skipped:     1, Total:    61, Duration: 1 s");
                    return 0;
                }
                if (Environment.GetEnvironmentVariable("FAKE_SQL_FAIL") == "1")
                {
                    Console.WriteLine("Failed!  - Failed:     1, Passed:     0, Skipped:     0, Total:     1, Duration: 1 s");
                    return 1;
                }
                if (sqlVariable != "1" || Environment.GetEnvironmentVariable("FAKE_SQL_SKIP") == "1")
                {
                    Console.WriteLine("Passed!  - Failed:     0, Passed:     0, Skipped:     1, Total:     1, Duration: 1 s");
                    return 0;
                }
                Console.WriteLine("Passed!  - Failed:     0, Passed:     1, Skipped:     0, Total:     1, Duration: 1 s");
                return 0;
            }
        }
        return 0;
    }
}
'@

function New-FakeEnvironment {
    $toolsDir = Join-Path $WorkRoot 'tools'
    $dotnetDir = Join-Path $WorkRoot 'dotnet'
    New-Item -ItemType Directory -Path $toolsDir, $dotnetDir -Force | Out-Null

    # Compile in a child process so this session does not keep the executable loaded and locked.
    $fakeSource = Join-Path $WorkRoot 'FakeTool.cs'
    $fakeExe = Join-Path $WorkRoot 'fake-tool.exe'
    [System.IO.File]::WriteAllText($fakeSource, $FakeToolSource)
    & $PowerShellExe -NoProfile -NonInteractive -Command `
        "Add-Type -Path '$fakeSource' -OutputAssembly '$fakeExe' -OutputType ConsoleApplication" | Out-Null
    if (-not (Test-Path -LiteralPath $fakeExe)) { throw 'Could not compile the fake tool executable.' }
    Copy-Item $fakeExe (Join-Path $toolsDir 'node.exe')
    Copy-Item $fakeExe (Join-Path $toolsDir 'npm-fake.exe')
    Copy-Item $fakeExe (Join-Path $dotnetDir 'dotnet.exe')
    Set-Content -Path (Join-Path $toolsDir 'npm.cmd') -Encoding Ascii -Value @(
        '@"%~dp0npm-fake.exe" %*',
        '@exit /b %ERRORLEVEL%'
    )
    return @{ Tools = $toolsDir; Dotnet = $dotnetDir }
}

function New-FakeRepository([string]$Name, [string[]]$Omit = @()) {
    $root = Join-Path $WorkRoot $Name
    $files = @(
        'frontend/carnelian-academy-web/package.json',
        'frontend/carnelian-academy-web/package-lock.json',
        'backend/CarnelianAcademy.sln',
        'backend/CarnelianAcademy.Tests/CarnelianAcademy.Tests.csproj'
    )
    foreach ($file in $files) {
        if ($Omit -contains $file) { continue }
        $path = Join-Path $root $file
        New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
        Set-Content -Path $path -Value '{}' -Encoding Ascii
    }
    return $root
}

# Runs the runner in a child PowerShell process with a controlled PATH and environment.
function Invoke-Runner {
    param(
        [string]$Repository,
        [string[]]$Arguments = @(),
        [hashtable]$Environment = @{},
        [string]$DotnetRoot = $script:Fake.Dotnet,
        [string]$ReportPath,
        [bool]$IncludeFakeTools = $true,
        # Run under a culture whose time separator is '.', to prove the timestamp is culture-independent.
        [switch]$DotTimeSeparatorCulture
    )
    if (-not $ReportPath) { $ReportPath = Join-Path $WorkRoot ('report-' + [guid]::NewGuid().ToString('N') + '.json') }
    $log = Join-Path $WorkRoot ('log-' + [guid]::NewGuid().ToString('N') + '.txt')

    $pathEntries = @()
    if ($IncludeFakeTools) { $pathEntries += $script:Fake.Tools }
    $pathEntries += (Join-Path $env:SystemRoot 'System32')
    $variables = @{ PATH = ($pathEntries -join ';'); FAKE_TOOL_LOG = $log }
    foreach ($key in $Environment.Keys) { $variables[$key] = $Environment[$key] }

    $saved = @{}
    foreach ($key in $variables.Keys) {
        $saved[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
        [Environment]::SetEnvironmentVariable($key, $variables[$key], 'Process')
    }
    try {
        if ($DotTimeSeparatorCulture) {
            $quote = { param($Value) "'" + $Value.Replace("'", "''") + "'" }
            $command = '$c = [System.Globalization.CultureInfo]::CreateSpecificCulture(''en-US''); ' +
                '$c.DateTimeFormat.TimeSeparator = ''.''; [System.Threading.Thread]::CurrentThread.CurrentCulture = $c; ' +
                '''culture-probe='' + [DateTime]::new(2000, 1, 1, 1, 2, 3).ToString(''HH:mm:ss''); ' +
                ('& {0} -RepositoryRoot {1} -DotnetRoot {2} -ReportPath {3} {4}; exit $LASTEXITCODE' -f (& $quote $RunnerPath),
                    (& $quote $Repository), (& $quote $DotnetRoot), (& $quote $ReportPath), ($Arguments -join ' '))
            $output = & $PowerShellExe -NoProfile -ExecutionPolicy Bypass -Command $command | Out-String
        } else {
            $allArguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $RunnerPath,
                '-RepositoryRoot', $Repository, '-DotnetRoot', $DotnetRoot, '-ReportPath', $ReportPath) + $Arguments
            $output = & $PowerShellExe @allArguments | Out-String
        }
        $exitCode = $LASTEXITCODE
    } finally {
        foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key, $saved[$key], 'Process') }
    }

    $reportText = $null
    $report = $null
    if (Test-Path -LiteralPath $ReportPath -PathType Leaf) {
        $reportText = [System.IO.File]::ReadAllText($ReportPath)
        $report = $reportText | ConvertFrom-Json
    }
    $calls = @()
    if (Test-Path -LiteralPath $log) { $calls = @(Get-Content -LiteralPath $log) }
    $run = @{ ExitCode = $exitCode; Output = $output; Report = $report; ReportText = $reportText; Calls = $calls; Test = $script:CurrentTest }
    [void]$script:AllRuns.Add($run)
    return $run
}

# Structural checks applied to every report the tests produce.
function Assert-ReportIntegrity($Run) {
    $label = "[$($Run.Test)]"
    $report = $Run.Report
    Assert-That ($null -ne $report) "$label report written and valid JSON"
    if ($null -eq $report) { return }
    Assert-That ($report.exitCode -eq $Run.ExitCode) "$label report exitCode matches process exit code ($($report.exitCode) vs $($Run.ExitCode))"
    Assert-That (($report.result -eq 'PASS') -eq ($Run.ExitCode -eq 0)) "$label result PASS only with exit code 0"
    Assert-That ($report.generatedAtUtc -match '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$') "$label UTC timestamp format"
    $checks = @($report.stages | ForEach-Object { $_.checks })
    $expectedKeys = @('name', 'command', 'workingDirectory', 'required', 'result', 'exitCode', 'durationMs', 'message')
    $badShape = @($checks | Where-Object {
            $names = @($_.PSObject.Properties | ForEach-Object { $_.Name })
            @($expectedKeys | Where-Object { $names -notcontains $_ }).Count -gt 0 -or
            @('PASS', 'FAIL', 'SKIPPED', 'NOT_RUN') -notcontains $_.result -or
            ($_.result -in @('SKIPPED', 'NOT_RUN') -and ($null -ne $_.exitCode -or $null -ne $_.durationMs))
        })
    Assert-That ($badShape.Count -eq 0) "$label every check has the expected fields and a valid result"
    $byResult = @{
        passed  = @($checks | Where-Object { $_.result -eq 'PASS' }).Count
        failed  = @($checks | Where-Object { $_.result -eq 'FAIL' }).Count
        skipped = @($checks | Where-Object { $_.result -eq 'SKIPPED' }).Count
        notRun  = @($checks | Where-Object { $_.result -eq 'NOT_RUN' }).Count
    }
    Assert-That ($report.counts.passed -eq $byResult.passed -and $report.counts.failed -eq $byResult.failed -and
        $report.counts.skipped -eq $byResult.skipped -and $report.counts.notRun -eq $byResult.notRun) "$label counts match the checks"
    $expectedFailed = @($report.stages | ForEach-Object { $s = $_; @($s.checks | Where-Object { $_.result -eq 'FAIL' }) | ForEach-Object { '{0}: {1}' -f $s.name, $_.name } })
    Assert-That ((@($report.failedChecks) -join '|') -eq ($expectedFailed -join '|')) "$label failedChecks lists exactly the failed checks"
    $sqlCheck = Get-Check $report 'Local SQL Server (optional)' 'Local SQL Server connectivity test'
    if ($sqlCheck) { Assert-That ($sqlCheck.required -eq $false) "$label optional SQL check is required=false ($($sqlCheck.result))" }
}

function Get-Check($Report, [string]$Stage, [string]$Check) {
    $stageObject = @($Report.stages | Where-Object { $_.name -eq $Stage }) | Select-Object -First 1
    if ($null -eq $stageObject) { return $null }
    return @($stageObject.checks | Where-Object { $_.name -eq $Check }) | Select-Object -First 1
}

function Get-Stage($Report, [string]$Stage) {
    return @($Report.stages | Where-Object { $_.name -eq $Stage })[0]
}

function Get-VerificationCalls($Run) {
    # Drop the version probes made during preflight.
    return @($Run.Calls | Where-Object { $_ -notmatch ' --version$' -and $_ -notmatch ' --list-runtimes$' })
}

$ExpectedDefaultCalls = @(
    'npm run lint',
    'npm run test:run',
    'npm run build',
    'npm audit --audit-level=low',
    'npm audit --omit=dev --audit-level=low',
    'dotnet restore backend/CarnelianAcademy.sln',
    'dotnet build backend/CarnelianAcademy.sln --no-restore',
    'dotnet test backend/CarnelianAcademy.sln --no-build --no-restore [CARNELIAN_LOCAL_SQL_TESTS=unset]',
    'dotnet list backend/CarnelianAcademy.sln package --vulnerable --include-transitive --format json'
)

# ---------------------------------------------------------------------------------------------
# Tests
# ---------------------------------------------------------------------------------------------

try {
    New-Item -ItemType Directory -Path $WorkRoot -Force | Out-Null
    $script:Fake = New-FakeEnvironment
    $repository = New-FakeRepository 'repo'

    $script:CurrentTest = 'Successful run produces PASS and skips SQL by default'
    # The caller's session enables the opt-in SQL test; the default run must not activate it.
    $run = Invoke-Runner -Repository $repository -Environment @{ CARNELIAN_LOCAL_SQL_TESTS = '1' }
    Assert-That ($run.ExitCode -eq 0) "exit code 0 (was $($run.ExitCode))"
    Assert-That ($null -ne $run.Report) 'report written'
    Assert-That ($run.Report.result -eq 'PASS') 'report result PASS'
    Assert-That ($run.Report.schemaVersion -eq 1) 'schema version 1'
    Assert-That ($run.Report.task -eq 'M01-T05') 'task identifier'
    Assert-That ($run.Report.generatedAtUtc -match '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$') 'UTC timestamp'
    Assert-That ($run.Report.tools.node -eq 'v24.23.0' -and $run.Report.tools.npm -eq '11.16.0') 'node and npm versions'
    Assert-That ($run.Report.tools.dotnetSdk -eq '8.0.428' -and $run.Report.tools.netCoreRuntime -eq '8.0.34' -and $run.Report.tools.aspNetCoreRuntime -eq '8.0.34') '.NET versions'
    $verificationCalls = @(Get-VerificationCalls $run)
    Assert-That (($verificationCalls -join '|') -eq ($ExpectedDefaultCalls -join '|')) "commands in order: $($verificationCalls -join ' | ')"
    $sqlStage = Get-Stage $run.Report 'Local SQL Server (optional)'
    Assert-That ($sqlStage.result -eq 'SKIPPED') 'SQL stage SKIPPED'
    Assert-That ((Get-Check $run.Report 'Local SQL Server (optional)' 'Local SQL Server connectivity test').exitCode -eq $null) 'skipped SQL check has no exit code'
    Assert-That ($run.Report.counts.skipped -eq 1 -and $run.Report.counts.failed -eq 0 -and $run.Report.counts.notRun -eq 0) 'counts'
    $tests = (Get-Check $run.Report 'Backend' 'Tests').details.tests
    Assert-That ($tests.passed -eq 60 -and $tests.skipped -eq 1) 'backend test summary parsed'
    Assert-That ((Get-Check $run.Report 'Frontend' 'Unit tests').details.tests.passed -eq 160) 'frontend test summary parsed'
    $scan = (Get-Check $run.Report 'Backend' 'NuGet vulnerability scan').details
    Assert-That ($scan.vulnerablePackages -eq 0 -and $scan.warnings -eq 0 -and $scan.errors -eq 0 -and $scan.remoteSources -eq 1) 'NuGet scan parsed'
    Assert-That ($run.Output -match '\[PASS\] Overall result \(exit code 0\)') 'console overall PASS'
    Assert-That ($run.Output -match '\[SKIPPED\] Local SQL Server connectivity test') 'console shows SQL skipped'

    $script:CurrentTest = 'Report contains no secrets or home-directory paths'
    $secretRun = Invoke-Runner -Repository $repository -Environment @{
        ConnectionStrings__CarnelianAcademyDatabase = 'Server=example;User ID=example;Password=Synthetic-Env-Secret'
        CARNELIAN_SYNTHETIC_TOKEN                   = 'Synthetic-Token-Value'
    }
    Assert-That ($secretRun.ExitCode -eq 0) 'exit code 0'
    foreach ($forbidden in @('Synthetic-Env-Secret', 'Synthetic-Token-Value', 'Synthetic-Output-Secret', 'FAKE-SECRET-OUTPUT',
            'Password', 'Server=', 'C:/fake', $WorkRoot, $WorkRoot.Replace('\', '\\'), $env:USERPROFILE, $env:USERPROFILE.Replace('\', '\\'), $env:USERNAME)) {
        if ($forbidden) {
            Assert-That ($secretRun.ReportText.IndexOf($forbidden, [StringComparison]::OrdinalIgnoreCase) -lt 0) "report must not contain '$forbidden'"
        }
    }

    $script:CurrentTest = 'Required failures produce FAIL, nonzero exit, and stop later checks'
    $failureCases = @(
        @{ Pattern = 'npm run lint'; Stage = 'Frontend'; Check = 'Lint' },
        @{ Pattern = 'npm run test:run'; Stage = 'Frontend'; Check = 'Unit tests' },
        @{ Pattern = 'npm run build'; Stage = 'Frontend'; Check = 'Build' },
        @{ Pattern = 'npm audit'; Stage = 'Frontend'; Check = 'Dependency audit' },
        @{ Pattern = 'npm audit --omit=dev'; Stage = 'Frontend'; Check = 'Production dependency audit' },
        @{ Pattern = 'dotnet restore'; Stage = 'Backend'; Check = 'Restore' },
        @{ Pattern = 'dotnet build'; Stage = 'Backend'; Check = 'Build' },
        @{ Pattern = 'dotnet test'; Stage = 'Backend'; Check = 'Tests' },
        @{ Pattern = 'dotnet list'; Stage = 'Backend'; Check = 'NuGet vulnerability scan'; Last = $true }
    )
    foreach ($case in $failureCases) {
        $run = Invoke-Runner -Repository $repository -Environment @{ FAKE_TOOL_FAIL = $case.Pattern }
        $check = Get-Check $run.Report $case.Stage $case.Check
        Assert-That ($run.ExitCode -eq 1) "$($case.Pattern): exit code 1 (was $($run.ExitCode))"
        Assert-That ($run.Report.result -eq 'FAIL') "$($case.Pattern): report FAIL"
        Assert-That ($check.result -eq 'FAIL' -and $check.exitCode -eq 1) "$($case.Pattern): check FAIL with exit code 1"
        $calls = @(Get-VerificationCalls $run)
        Assert-That ($calls[-1].StartsWith($case.Pattern)) "$($case.Pattern): no command ran after the failure"
        if (-not $case.ContainsKey('Last')) { Assert-That ($run.Report.counts.notRun -gt 0) "$($case.Pattern): later checks NOT_RUN" }
        Assert-That ($run.Output -match '\[FAIL\] Overall result \(exit code 1\)') "$($case.Pattern): console overall FAIL"
    }

    $script:CurrentTest = 'NuGet vulnerabilities fail the scan even with exit code 0'
    $run = Invoke-Runner -Repository $repository -Environment @{ FAKE_VULNERABLE = '1' }
    $check = Get-Check $run.Report 'Backend' 'NuGet vulnerability scan'
    Assert-That ($run.ExitCode -eq 1) "exit code 1 (was $($run.ExitCode))"
    Assert-That ($check.result -eq 'FAIL' -and $check.exitCode -eq 0 -and $check.details.vulnerablePackages -eq 1) 'scan FAIL with 1 vulnerable package'
    Assert-That ($run.ReportText.IndexOf('Example.Package') -lt 0) 'package details not copied into the report'

    $script:CurrentTest = 'ContinueOnFailure runs later checks and keeps FAIL'
    $run = Invoke-Runner -Repository $repository -Arguments @('-ContinueOnFailure') -Environment @{ FAKE_TOOL_FAIL = 'npm run lint' }
    Assert-That ($run.ExitCode -eq 1) "exit code 1 (was $($run.ExitCode))"
    Assert-That ($run.Report.result -eq 'FAIL') 'report FAIL'
    Assert-That ((@(Get-VerificationCalls $run) -join '|') -eq ($ExpectedDefaultCalls -join '|')) 'all commands still ran in order'
    Assert-That ($run.Report.counts.failed -eq 1 -and $run.Report.counts.notRun -eq 0) 'one failure, nothing skipped as NOT_RUN'
    Assert-That ((Get-Check $run.Report 'Backend' 'Tests').result -eq 'PASS') 'later backend tests reported PASS'

    $script:CurrentTest = 'Optional SQL check passes when enabled'
    $run = Invoke-Runner -Repository $repository -Arguments @('-IncludeLocalSql')
    $check = Get-Check $run.Report 'Local SQL Server (optional)' 'Local SQL Server connectivity test'
    Assert-That ($run.ExitCode -eq 0) "exit code 0 (was $($run.ExitCode))"
    Assert-That ($check.result -eq 'PASS' -and $check.details.tests.passed -eq 1) 'SQL check PASS'
    $sqlCalls = @($run.Calls | Where-Object { $_ -like 'dotnet test*' })
    Assert-That ($sqlCalls.Count -eq 2) 'two dotnet test runs'
    Assert-That ($sqlCalls[0] -like '*[[]CARNELIAN_LOCAL_SQL_TESTS=unset]') 'default tests ran without the opt-in variable'
    Assert-That ($sqlCalls[1] -like '*--filter FullyQualifiedName~CarnelianAcademy.Tests.LocalSqlServerIntegrationTests `[CARNELIAN_LOCAL_SQL_TESTS=1]') 'SQL test ran with the opt-in variable and filter'

    $script:CurrentTest = 'Optional SQL failure causes FAIL when enabled'
    $run = Invoke-Runner -Repository $repository -Arguments @('-IncludeLocalSql') -Environment @{ FAKE_SQL_FAIL = '1' }
    Assert-That ($run.ExitCode -eq 1) "exit code 1 (was $($run.ExitCode))"
    Assert-That ((Get-Check $run.Report 'Local SQL Server (optional)' 'Local SQL Server connectivity test').result -eq 'FAIL') 'SQL check FAIL'
    Assert-That ($run.Report.result -eq 'FAIL') 'report FAIL'

    $script:CurrentTest = 'Optional SQL test that was skipped is not reported as passed'
    $run = Invoke-Runner -Repository $repository -Arguments @('-IncludeLocalSql') -Environment @{ FAKE_SQL_SKIP = '1' }
    Assert-That ($run.ExitCode -eq 1) "exit code 1 (was $($run.ExitCode))"
    Assert-That ((Get-Check $run.Report 'Local SQL Server (optional)' 'Local SQL Server connectivity test').result -eq 'FAIL') 'skipped SQL test reported FAIL'

    $script:CurrentTest = 'Missing tools and paths fail preflight clearly'
    $missingCases = @(
        @{ Label = 'Node.js and npm missing'; Run = { Invoke-Runner -Repository $repository -IncludeFakeTools $false }; Check = 'Node.js available'; Text = 'node was not found' },
        @{ Label = 'patched .NET missing'; Run = { Invoke-Runner -Repository $repository -DotnetRoot (Join-Path $WorkRoot 'no-dotnet') }; Check = 'Patched .NET installation present'; Text = 'dotnet.exe not found' },
        @{ Label = 'wrong .NET runtime'; Run = { Invoke-Runner -Repository $repository -Environment @{ FAKE_RUNTIME_VERSION = '8.0.8' } }; Check = 'Microsoft.NETCore.App 8.0.34 selected'; Text = 'was not found in the patched installation' },
        @{ Label = 'frontend project missing'; Run = { Invoke-Runner -Repository (New-FakeRepository 'repo-no-frontend' -Omit @('frontend/carnelian-academy-web/package.json')) }; Check = 'Repository path frontend/carnelian-academy-web/package.json'; Text = 'Not found' },
        @{ Label = 'backend solution missing'; Run = { Invoke-Runner -Repository (New-FakeRepository 'repo-no-backend' -Omit @('backend/CarnelianAcademy.sln')) }; Check = 'Repository path backend/CarnelianAcademy.sln'; Text = 'Not found' },
        @{ Label = 'package-lock.json missing'; Run = { Invoke-Runner -Repository (New-FakeRepository 'repo-no-lock' -Omit @('frontend/carnelian-academy-web/package-lock.json')) }; Check = 'Repository path frontend/carnelian-academy-web/package-lock.json'; Text = 'Not found' },
        @{ Label = 'test project missing'; Run = { Invoke-Runner -Repository (New-FakeRepository 'repo-no-tests' -Omit @('backend/CarnelianAcademy.Tests/CarnelianAcademy.Tests.csproj')) -Arguments @('-IncludeLocalSql', '-ContinueOnFailure') }; Check = 'Repository path backend/CarnelianAcademy.Tests/CarnelianAcademy.Tests.csproj'; Text = 'Not found' }
    )
    foreach ($case in $missingCases) {
        $run = & $case.Run
        $check = Get-Check $run.Report 'Environment preflight' $case.Check
        Assert-That ($run.ExitCode -eq 2) "$($case.Label): exit code 2 (was $($run.ExitCode))"
        Assert-That ($run.Report.result -eq 'FAIL') "$($case.Label): report FAIL"
        Assert-That ($check.result -eq 'FAIL' -and $check.message -like "*$($case.Text)*") "$($case.Label): clear preflight message"
        Assert-That ((Get-Stage $run.Report 'Frontend').result -eq 'NOT_RUN' -and (Get-Stage $run.Report 'Backend').result -eq 'NOT_RUN') "$($case.Label): later stages NOT_RUN"
        Assert-That (@(Get-VerificationCalls $run).Count -eq 0) "$($case.Label): no verification command ran"
    }

    $script:CurrentTest = 'Restore failure with ContinueOnFailure runs no dependent backend check'
    $run = Invoke-Runner -Repository $repository -Arguments @('-ContinueOnFailure', '-IncludeLocalSql') -Environment @{ FAKE_TOOL_FAIL = 'dotnet restore' }
    Assert-That ($run.ExitCode -eq 1 -and $run.Report.result -eq 'FAIL') "exit code 1 and FAIL (was $($run.ExitCode))"
    Assert-That ((Get-Check $run.Report 'Backend' 'Restore').result -eq 'FAIL') 'Restore FAIL'
    foreach ($dependent in @(@('Backend', 'Build'), @('Backend', 'Tests'), @('Backend', 'NuGet vulnerability scan'), @('Local SQL Server (optional)', 'Local SQL Server connectivity test'))) {
        $check = Get-Check $run.Report $dependent[0] $dependent[1]
        Assert-That ($check.result -eq 'NOT_RUN' -and $check.message -like '*Prerequisite failed*' -and $null -eq $check.exitCode) "$($dependent[1]) NOT_RUN: prerequisite failed"
    }
    $calls = @(Get-VerificationCalls $run)
    Assert-That ((@($calls | Where-Object { $_ -like 'npm *' }) -join '|') -eq (@($ExpectedDefaultCalls | Where-Object { $_ -like 'npm *' }) -join '|')) 'independent frontend checks still ran'
    Assert-That (@($calls | Where-Object { $_ -match '^dotnet (build|test|list)' }).Count -eq 0) 'no dotnet build, test, or list ran after the failed restore'
    Assert-That ($run.Report.counts.failed -eq 1 -and $run.Report.counts.notRun -eq 4) 'one failure, four dependent checks NOT_RUN'

    $script:CurrentTest = 'Build failure with ContinueOnFailure never tests stale binaries'
    $run = Invoke-Runner -Repository $repository -Arguments @('-ContinueOnFailure', '-IncludeLocalSql') -Environment @{ FAKE_TOOL_FAIL = 'dotnet build' }
    Assert-That ($run.ExitCode -eq 1 -and $run.Report.result -eq 'FAIL') "exit code 1 and FAIL (was $($run.ExitCode))"
    $tests = Get-Check $run.Report 'Backend' 'Tests'
    Assert-That ($tests.result -eq 'NOT_RUN' -and $tests.message -eq 'Not run: Prerequisite failed (Backend: Build).') "backend Tests NOT_RUN with prerequisite message (was $($tests.result): $($tests.message))"
    $sql = Get-Check $run.Report 'Local SQL Server (optional)' 'Local SQL Server connectivity test'
    Assert-That ($sql.result -eq 'NOT_RUN' -and $sql.required -eq $false -and $sql.message -like '*Prerequisite failed*') 'optional SQL NOT_RUN, required=false'
    Assert-That (@($run.Calls | Where-Object { $_ -like 'dotnet test*' }).Count -eq 0) 'dotnet test never ran'
    Assert-That ((Get-Check $run.Report 'Backend' 'NuGet vulnerability scan').result -eq 'PASS') 'independent NuGet scan still ran'
    Assert-That ($run.ReportText.IndexOf('simulated failure') -lt 0) 'tool error output not in the report'

    $script:CurrentTest = 'Optional SQL metadata stays required=false when NOT_RUN'
    $run = Invoke-Runner -Repository $repository -Arguments @('-IncludeLocalSql') -Environment @{ FAKE_TOOL_FAIL = 'npm run lint' }
    $sql = Get-Check $run.Report 'Local SQL Server (optional)' 'Local SQL Server connectivity test'
    Assert-That ($sql.result -eq 'NOT_RUN' -and $sql.required -eq $false) 'after an earlier failure'
    $run = Invoke-Runner -Repository $repository -Arguments @('-IncludeLocalSql') -Environment @{ FAKE_RUNTIME_VERSION = '8.0.8' }
    $sql = Get-Check $run.Report 'Local SQL Server (optional)' 'Local SQL Server connectivity test'
    Assert-That ($run.ExitCode -eq 2 -and $sql.result -eq 'NOT_RUN' -and $sql.required -eq $false) 'after a preflight failure'

    $script:CurrentTest = 'Failed checks record counts when the output is parseable'
    $run = Invoke-Runner -Repository $repository -Arguments @('-ContinueOnFailure') -Environment @{ FAKE_AUDIT_OUTPUT = '2 vulnerabilities (1 low, 1 critical)|To address all issues, run:|  npm audit fix' }
    $audit = Get-Check $run.Report 'Frontend' 'Dependency audit'
    Assert-That ($run.ExitCode -eq 1 -and $audit.result -eq 'FAIL' -and $audit.exitCode -eq 1 -and $audit.message -eq 'Exit code 1.') 'audit FAIL with exit code 1'
    Assert-That ($audit.details.vulnerabilities -eq 2 -and $audit.details.bySeverity.low -eq 1 -and $audit.details.bySeverity.critical -eq 1) 'multi-line summary counts parsed'
    $run = Invoke-Runner -Repository $repository -Environment @{ FAKE_AUDIT_OUTPUT = '1 critical severity vulnerability' }
    $audit = Get-Check $run.Report 'Frontend' 'Dependency audit'
    Assert-That ($audit.result -eq 'FAIL' -and $audit.details.vulnerabilities -eq 1 -and $audit.details.bySeverity.critical -eq 1) 'single-vulnerability summary parsed'
    $run = Invoke-Runner -Repository $repository -Environment @{ FAKE_AUDIT_OUTPUT = 'found 0 vulnerabilities' }
    $audit = Get-Check $run.Report 'Frontend' 'Dependency audit'
    Assert-That ($run.ExitCode -eq 1 -and $audit.result -eq 'FAIL' -and $audit.details.vulnerabilities -eq 0) 'a zero count never turns a failed exit code into PASS'
    $run = Invoke-Runner -Repository $repository -Environment @{ FAKE_AUDIT_OUTPUT = 'npm error audit endpoint returned an error' }
    $audit = Get-Check $run.Report 'Frontend' 'Dependency audit'
    Assert-That ($audit.result -eq 'FAIL' -and $null -eq $audit.PSObject.Properties['details']) 'unrecognized output records no invented counts'
    $run = Invoke-Runner -Repository $repository -Environment @{ FAKE_TEST_FAIL = '1' }
    $tests = Get-Check $run.Report 'Backend' 'Tests'
    Assert-That ($tests.result -eq 'FAIL' -and $tests.exitCode -eq 1 -and $tests.message -eq 'Exit code 1.') 'backend tests FAIL'
    Assert-That ($tests.details.tests.failed -eq 2 -and $tests.details.tests.passed -eq 58 -and $tests.details.tests.total -eq 61) 'failed test counts recorded'

    $script:CurrentTest = 'NuGet scan is not clean when advisory data may be incomplete'
    $run = Invoke-Runner -Repository $repository -Environment @{ FAKE_LIST_FAIL = '1' }
    $scan = Get-Check $run.Report 'Backend' 'NuGet vulnerability scan'
    Assert-That ($run.ExitCode -eq 1 -and $scan.result -eq 'FAIL' -and $scan.exitCode -eq 1) 'unreachable source (nonzero exit) FAIL'
    $run = Invoke-Runner -Repository $repository -Environment @{ FAKE_NUGET_WARNING = '1' }
    $scan = Get-Check $run.Report 'Backend' 'NuGet vulnerability scan'
    Assert-That ($run.ExitCode -eq 1 -and $scan.result -eq 'FAIL' -and $scan.exitCode -eq 0 -and $scan.details.warnings -eq 1 -and $scan.message -like '*warnings*') 'warning diagnostic FAIL'
    Assert-That ($run.ReportText.IndexOf('FAKE-DIAGNOSTIC-TEXT') -lt 0) 'diagnostic text not in the report'
    $run = Invoke-Runner -Repository $repository -Environment @{ FAKE_NUGET_NO_REMOTE = '1' }
    $scan = Get-Check $run.Report 'Backend' 'NuGet vulnerability scan'
    Assert-That ($run.ExitCode -eq 1 -and $scan.result -eq 'FAIL' -and $scan.details.remoteSources -eq 0) 'no remote advisory source FAIL'

    $script:CurrentTest = 'UTC timestamp is culture-independent'
    $run = Invoke-Runner -Repository $repository -DotTimeSeparatorCulture
    Assert-That ($run.ExitCode -eq 0) "exit code 0 (was $($run.ExitCode))"
    Assert-That ($run.Output -match 'culture-probe=01\.02\.03') 'the test culture was active in the runner process'
    Assert-That ($run.Report.generatedAtUtc -match '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$') "timestamp uses ':' under a '.' time-separator culture (was $($run.Report.generatedAtUtc))"

    $script:CurrentTest = 'npm audit threshold cannot be weakened (CG-R02)'
    # Control: the test double behaves like npm, so without the runner's --audit-level=low a
    # permissive setting would hide a low-severity vulnerability behind exit code 0.
    $fakeNpm = Join-Path $script:Fake.Tools 'npm-fake.exe'
    $controlVariables = @{ FAKE_AUDIT_OUTPUT = '1 low severity vulnerability'; FAKE_AUDIT_SEVERITY = 'low'; npm_config_audit_level = 'critical'; FAKE_TOOL_LOG = $null }
    $savedControl = @{}
    foreach ($key in $controlVariables.Keys) {
        $savedControl[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
        [Environment]::SetEnvironmentVariable($key, $controlVariables[$key], 'Process')
    }
    try {
        & $fakeNpm audit | Out-Null
        $withoutFlag = $LASTEXITCODE
        & $fakeNpm audit '--audit-level=low' | Out-Null
        $withFlag = $LASTEXITCODE
    } finally {
        foreach ($key in $savedControl.Keys) { [Environment]::SetEnvironmentVariable($key, $savedControl[$key], 'Process') }
    }
    Assert-That ($withoutFlag -eq 0 -and $withFlag -eq 1) "control: permissive level exits 0 without the flag, 1 with it ($withoutFlag, $withFlag)"

    $auditTargets = @(
        @{ Target = 'full'; Check = 'Dependency audit'; Other = 'Production dependency audit'; Command = 'npm audit --audit-level=low' },
        @{ Target = 'production'; Check = 'Production dependency audit'; Other = 'Dependency audit'; Command = 'npm audit --omit=dev --audit-level=low' }
    )
    foreach ($target in $auditTargets) {
        $label = $target.Check
        $auditCases = @(
            @{ Label = 'permissive npm_config_audit_level=critical'; Output = '1 low severity vulnerability'; Severity = 'low'; Level = 'critical'
                Result = 'FAIL'; ExitCode = 1; Message = 'Exit code 1.'; Count = 1 },
            @{ Label = 'permissive npm_config_audit_level=none'; Output = '3 vulnerabilities (2 low, 1 moderate)'; Severity = 'moderate'; Level = 'none'
                Result = 'FAIL'; ExitCode = 1; Message = 'Exit code 1.'; Count = 3 },
            @{ Label = 'exit 0 with a low-severity vulnerability'; Output = '1 low severity vulnerability'; Exit = '0'
                Result = 'FAIL'; ExitCode = 0; Message = '1 vulnerability reported.'; Count = 1; Severity = $null; Low = 1 },
            @{ Label = 'exit 0 with moderate vulnerabilities'; Output = '3 vulnerabilities (1 low, 2 moderate)'; Exit = '0'
                Result = 'FAIL'; ExitCode = 0; Message = '3 vulnerabilities reported.'; Count = 3; Moderate = 2 },
            @{ Label = 'exit 1 with vulnerabilities'; Output = '2 vulnerabilities (1 low, 1 high)'; Exit = '1'
                Result = 'FAIL'; ExitCode = 1; Message = 'Exit code 1.'; Count = 2 },
            @{ Label = 'exit 0 with zero vulnerabilities'; Output = 'found 0 vulnerabilities'; Exit = '0'
                Result = 'PASS'; ExitCode = 0; Message = $null; Count = 0 },
            @{ Label = 'exit 0 with unparseable output'; Output = 'npm warn audit the audit endpoint returned no summary'; Exit = '0'
                Result = 'FAIL'; ExitCode = 0; Message = 'Could not read the audit summary.'; Count = $null },
            @{ Label = 'exit 1 with unparseable output'; Output = 'npm error audit endpoint returned an error'; Exit = '1'
                Result = 'FAIL'; ExitCode = 1; Message = 'Exit code 1.'; Count = $null }
        )
        foreach ($case in $auditCases) {
            # The extra line must never reach the report: a package-source URL with a synthetic token.
            $environment = @{ FAKE_AUDIT_TARGET = $target.Target; FAKE_AUDIT_OUTPUT = $case.Output + '|  https://registry.example.invalid/-/npm/v1/security?token=Synthetic-Audit-Token' }
            if ($case.ContainsKey('Exit')) { $environment.FAKE_AUDIT_EXIT = $case.Exit }
            if ($case.ContainsKey('Severity') -and $case.Severity) { $environment.FAKE_AUDIT_SEVERITY = $case.Severity }
            # Windows environment variable names are case-insensitive, so this also covers NPM_CONFIG_AUDIT_LEVEL.
            if ($case.ContainsKey('Level')) { $environment.npm_config_audit_level = $case.Level }
            $run = Invoke-Runner -Repository $repository -Arguments @('-ContinueOnFailure') -Environment $environment
            $audit = Get-Check $run.Report 'Frontend' $target.Check
            $name = "$label, $($case.Label)"
            Assert-That ($audit.command -eq $target.Command) "${name}: command passes --audit-level=low ($($audit.command))"
            Assert-That (@($run.Calls | Where-Object { $_ -eq $target.Command }).Count -eq 1) "${name}: npm invoked with --audit-level=low"
            Assert-That ($audit.result -eq $case.Result) "${name}: result $($case.Result) (was $($audit.result))"
            Assert-That ($audit.exitCode -eq $case.ExitCode) "${name}: command exit code $($case.ExitCode) kept separately (was $($audit.exitCode))"
            Assert-That ($audit.message -eq $case.Message) "${name}: message '$($case.Message)' (was '$($audit.message)')"
            $hasDetails = $null -ne $audit.PSObject.Properties['details']
            if ($null -eq $case.Count) {
                Assert-That (-not $hasDetails) "${name}: no invented counts"
            } else {
                Assert-That ($hasDetails -and $audit.details.vulnerabilities -eq $case.Count) "${name}: $($case.Count) vulnerabilities recorded"
            }
            if ($case.ContainsKey('Low')) { Assert-That ($audit.details.bySeverity.low -eq $case.Low) "${name}: low severity count" }
            if ($case.ContainsKey('Moderate')) { Assert-That ($audit.details.bySeverity.moderate -eq $case.Moderate) "${name}: moderate severity count" }
            $expectedExit = 1
            if ($case.Result -eq 'PASS') { $expectedExit = 0 }
            Assert-That ($run.ExitCode -eq $expectedExit -and $run.Report.result -eq $(if ($expectedExit -eq 0) { 'PASS' } else { 'FAIL' })) "${name}: overall exit code $expectedExit (was $($run.ExitCode))"
            Assert-That ((Get-Check $run.Report 'Frontend' $target.Other).result -eq 'PASS') "${name}: the other audit is unaffected"
            foreach ($forbidden in @('example.invalid', 'Synthetic-Audit-Token', 'token=')) {
                Assert-That ($run.ReportText.IndexOf($forbidden, [StringComparison]::OrdinalIgnoreCase) -lt 0) "${name}: report must not contain '$forbidden'"
            }
        }
    }

    $script:CurrentTest = 'Unreadable or incomplete command output never passes (CG-R03)'
    $run = Invoke-Runner -Repository $repository -Environment @{ FAKE_NUGET_ERROR = '1' }
    $scan = Get-Check $run.Report 'Backend' 'NuGet vulnerability scan'
    Assert-That ($run.ExitCode -eq 1 -and $scan.result -eq 'FAIL' -and $scan.exitCode -eq 0) "NuGet error diagnostic with exit 0: FAIL (was $($scan.result), exit $($scan.exitCode))"
    Assert-That ($scan.details.errors -eq 1 -and $scan.details.warnings -eq 0 -and $scan.message -eq 'The vulnerability scan reported errors.') 'NuGet error diagnostic counted'
    Assert-That ($run.ReportText.IndexOf('FAKE-DIAGNOSTIC-TEXT') -lt 0) 'NuGet error text not in the report'

    $nugetOutputCases = @(
        @{ Label = 'NuGet output without JSON'; Output = 'Build succeeded.|No vulnerable packages were found.'; Message = 'Could not read the vulnerability scan output.' },
        @{ Label = 'NuGet output with malformed JSON'; Output = '{"version":1,"sources":["https://api.nuget.org/v3/index.json"],"projects":['; Message = 'Could not read the vulnerability scan output.' },
        @{ Label = 'NuGet JSON with zero projects'; Output = '{"version":1,"sources":["https://api.nuget.org/v3/index.json"],"projects":[]}'; Message = 'The vulnerability scan reported no projects.' }
    )
    foreach ($case in $nugetOutputCases) {
        $run = Invoke-Runner -Repository $repository -Environment @{ FAKE_LIST_OUTPUT = $case.Output }
        $scan = Get-Check $run.Report 'Backend' 'NuGet vulnerability scan'
        Assert-That ($scan.result -eq 'FAIL' -and $scan.exitCode -eq 0 -and $scan.message -eq $case.Message) "$($case.Label), exit 0: FAIL '$($case.Message)' (was $($scan.result): $($scan.message))"
        Assert-That ($run.ExitCode -eq 1 -and $run.Report.result -eq 'FAIL') "$($case.Label): overall FAIL, exit code 1"
        Assert-That ($null -eq $scan.PSObject.Properties['details']) "$($case.Label): no invented counts"
    }

    $run = Invoke-Runner -Repository $repository -Environment @{ FAKE_TEST_OUTPUT = 'Build succeeded.|Test run finished.' }
    $tests = Get-Check $run.Report 'Backend' 'Tests'
    Assert-That ($tests.result -eq 'FAIL' -and $tests.exitCode -eq 0 -and $tests.message -eq 'Could not read the test summary.') "dotnet test without a summary, exit 0: FAIL (was $($tests.result): $($tests.message))"
    Assert-That ($null -eq $tests.PSObject.Properties['details'] -and $run.ExitCode -eq 1) 'dotnet test without a summary: no counts, exit code 1'

    # Counts too large for Int32 make each evaluator throw while reading otherwise-valid output.
    $evaluatorCases = @(
        @{ Label = 'Vitest evaluator'; Stage = 'Frontend'; Check = 'Unit tests'; Environment = @{ FAKE_VITEST_OUTPUT = '      Tests  1 passed (99999999999)' } },
        @{ Label = 'npm audit evaluator'; Stage = 'Frontend'; Check = 'Dependency audit'; Environment = @{ FAKE_AUDIT_TARGET = 'full'; FAKE_AUDIT_OUTPUT = 'found 99999999999 vulnerabilities'; FAKE_AUDIT_EXIT = '0' } },
        @{ Label = 'dotnet test evaluator'; Stage = 'Backend'; Check = 'Tests'; Environment = @{ FAKE_TEST_OUTPUT = 'Passed!  - Failed:     0, Passed:    99999999999, Skipped:     0, Total:    99999999999, Duration: 1 s' } }
    )
    foreach ($case in $evaluatorCases) {
        $run = Invoke-Runner -Repository $repository -Arguments @('-ContinueOnFailure') -Environment $case.Environment
        $check = Get-Check $run.Report $case.Stage $case.Check
        Assert-That ($check.result -eq 'FAIL' -and $check.exitCode -eq 0 -and $check.message -eq 'The command output could not be evaluated.') "$($case.Label) exception: FAIL (was $($check.result): $($check.message))"
        Assert-That ($null -eq $check.PSObject.Properties['details']) "$($case.Label) exception: no partial counts"
        Assert-That ($run.ExitCode -eq 1 -and $run.Report.result -eq 'FAIL' -and $run.Report.unexpectedError -eq $false) "$($case.Label) exception: overall FAIL, not an unexpected error"
        Assert-That ($run.Report.counts.failed -eq 1 -and $run.Report.counts.notRun -eq 0) "$($case.Label) exception: other checks still ran"
        foreach ($forbidden in @('Int32', 'too large', 'Cannot convert', '99999999999')) {
            Assert-That ($run.ReportText.IndexOf($forbidden, [StringComparison]::OrdinalIgnoreCase) -lt 0) "$($case.Label) exception: report must not contain '$forbidden'"
        }
    }

    $script:CurrentTest = 'Unexpected error gives FAIL without exception details'
    # The frontend folder passes the preflight path check, then disappears before the frontend
    # stage changes into it, so the runner hits an error outside any single check.
    foreach ($variant in @(@{ Name = 'repo-vanishing'; Arguments = @() }, @{ Name = 'repo-vanishing-continue'; Arguments = @('-ContinueOnFailure', '-IncludeLocalSql') })) {
        $label = "[$($variant.Name)]"
        $vanishingRepository = New-FakeRepository $variant.Name
        $frontendFolder = Join-Path $vanishingRepository 'frontend\carnelian-academy-web'
        $run = Invoke-Runner -Repository $vanishingRepository -Arguments $variant.Arguments -Environment @{ FAKE_MOVE_ON_NODE_VERSION = $frontendFolder }
        Assert-That (-not (Test-Path -LiteralPath $frontendFolder)) "$label test double moved the frontend folder"
        Assert-That ($run.ExitCode -ne 0 -and $run.ExitCode -eq 1) "$label nonzero exit code 1 (was $($run.ExitCode))"
        Assert-That ($run.Report.result -eq 'FAIL' -and $run.Report.unexpectedError -eq $true) "$label report FAIL with unexpectedError"
        Assert-That ($run.Output -match 'unexpected error') "$label console explains the failure"
        foreach ($forbidden in @('Exception', 'Cannot find path', 'at line', $variant.Name, 'carnelian-academy-web-moved')) {
            Assert-That ($run.ReportText.IndexOf($forbidden, [StringComparison]::OrdinalIgnoreCase) -lt 0) "$label report must not contain '$forbidden'"
        }
        Assert-That (@(Get-VerificationCalls $run).Count -eq 0) "$label no verification command ran"
        # Executed stages are listed with their recorded checks; stages after the error are omitted.
        $stageNames = @($run.Report.stages | ForEach-Object { $_.name })
        Assert-That (($stageNames -join '|') -eq 'Environment preflight|Frontend') "$label report lists only the stages reached ($($stageNames -join ', '))"
        $preflightStage = Get-Stage $run.Report 'Environment preflight'
        $preflightChecks = @($preflightStage.checks)
        Assert-That ($preflightStage.result -eq 'PASS' -and $preflightChecks.Count -gt 0 -and @($preflightChecks | Where-Object { $_.result -ne 'PASS' }).Count -eq 0) "$label preflight executed and passed"
        $frontendStage = Get-Stage $run.Report 'Frontend'
        Assert-That ($frontendStage.result -eq 'NOT_RUN' -and @($frontendStage.checks).Count -eq 0) "$label interrupted Frontend stage has no recorded checks"
        Assert-That ($null -eq (Get-Stage $run.Report 'Backend') -and $null -eq (Get-Stage $run.Report 'Local SQL Server (optional)')) "$label Backend and SQL stages omitted"
        Assert-That ($run.Report.counts.passed -eq $preflightChecks.Count -and $run.Report.counts.failed -eq 0 -and @($run.Report.failedChecks).Count -eq 0) "$label counts cover only the executed checks"
    }

    $script:CurrentTest = 'Report write failure is reported with exit code 3'
    $blocker = Join-Path $WorkRoot 'not-a-folder'
    Set-Content -Path $blocker -Value 'x'
    $run = Invoke-Runner -Repository $repository -ReportPath (Join-Path $blocker 'report.json')
    Assert-That ($run.ExitCode -eq 3) "exit code 3 (was $($run.ExitCode))"
    Assert-That ($run.Output -match 'The JSON report could not be written') 'console explains the report failure'

    $script:CurrentTest = 'Environment and location are restored in the calling session'
    $before = @{}
    foreach ($name in @('PATH', 'DOTNET_ROOT', 'DOTNET_ROOT_X64', 'CARNELIAN_LOCAL_SQL_TESTS')) {
        $before[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
    }
    $savedPath = $env:PATH
    $savedSql = $env:CARNELIAN_LOCAL_SQL_TESTS
    $savedLog = $env:FAKE_TOOL_LOG
    $locationBefore = (Get-Location).Path
    try {
        $env:PATH = $script:Fake.Tools + ';' + (Join-Path $env:SystemRoot 'System32')
        $env:CARNELIAN_LOCAL_SQL_TESTS = 'caller-value'
        $env:FAKE_TOOL_LOG = Join-Path $WorkRoot 'in-process-log.txt'
        $pathBefore = $env:PATH
        & $RunnerPath -RepositoryRoot $repository -DotnetRoot $script:Fake.Dotnet -ReportPath (Join-Path $WorkRoot 'in-process.json') -IncludeLocalSql 6> $null | Out-Null
        $inProcessExit = $LASTEXITCODE
        Assert-That ($inProcessExit -eq 0) "in-process exit code 0 (was $inProcessExit)"
        Assert-That ($env:PATH -eq $pathBefore) 'PATH restored'
        Assert-That ($env:CARNELIAN_LOCAL_SQL_TESTS -eq 'caller-value') 'CARNELIAN_LOCAL_SQL_TESTS restored'
        Assert-That ([Environment]::GetEnvironmentVariable('DOTNET_ROOT', 'Process') -eq $before['DOTNET_ROOT']) 'DOTNET_ROOT restored'
        Assert-That ([Environment]::GetEnvironmentVariable('DOTNET_ROOT_X64', 'Process') -eq $before['DOTNET_ROOT_X64']) 'DOTNET_ROOT_X64 restored'
        Assert-That ((Get-Location).Path -eq $locationBefore) 'location restored'
    } finally {
        $env:PATH = $savedPath
        $env:CARNELIAN_LOCAL_SQL_TESTS = $savedSql
        $env:FAKE_TOOL_LOG = $savedLog
        Set-Location -LiteralPath $locationBefore
    }

    $script:CurrentTest = 'Every report is structurally consistent'
    foreach ($recorded in @($script:AllRuns | Where-Object { $_.ExitCode -ne 3 })) { Assert-ReportIntegrity $recorded }
    Assert-That ($script:AllRuns.Count -ge 30) "integrity checked across $($script:AllRuns.Count) runs"
} catch {
    [void]$script:Failed.Add("$($script:CurrentTest): unexpected error: $($_.Exception.Message)")
} finally {
    if (Test-Path -LiteralPath $WorkRoot) {
        Remove-Item -LiteralPath $WorkRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ''
foreach ($failure in $script:Failed) { Write-Host "[FAIL] $failure" -ForegroundColor Red }
Write-Host ("verify-m01 tests: {0} assertions passed, {1} failed" -f $script:Passed, $script:Failed.Count)
if ($script:Failed.Count -gt 0) { exit 1 }
exit 0
