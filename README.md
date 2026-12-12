# Carnelian Academy

Local-first Enrollment & Billing Management System V1 for a preschool and elementary school of approximately 300 students.

## Current scope

M01-T01 provides the backend API foundation. M01-T02 adds the SQL Server Express / EF Core 8 database foundation (empty DbContext, baseline migration, database health endpoint). M01-T03 adds a React + Vite + TypeScript frontend shell (completed and approved for local development only; PPG-001 remains OPEN and BLOCKING for production). M01-T04 connects the dashboard to the existing health endpoints and adds a Development-only CORS policy (completed and approved for local development only). M01-T05 adds a local verification runner, `scripts/verify-m01.ps1` (remediated after review, awaiting final independent Code Guardian verification). Milestone M01 is **in progress**. Enrollment, billing, payments, authentication, business tables, and frontend business screens are not implemented.

## Structure

```text
backend/
  CarnelianAcademy.sln
  CarnelianAcademy.Api/       ASP.NET Core controllers, configuration, Swagger
    Data/                     EF Core DbContext, connectivity check, migrations
  CarnelianAcademy.Tests/     xUnit integration tests using WebApplicationFactory
frontend/
  carnelian-academy-web/      React + Vite + TypeScript application shell (see "Frontend")
scripts/
  verify-m01.ps1              local verification runner (see "Verification runner")
  tests/verify-m01.Tests.ps1  automated tests for the runner
docs/
  architecture.md
  decisions.md
  milestones/M01.md
```

## Local setup (Windows / PowerShell)

Use Git, SQL Server Express, and the verified local .NET 8 SDK 8.0.428 / runtime 8.0.34 installation described below, with `dotnet-ef` 8.0.34. VS Code with C# tooling is recommended. Node.js and npm are required for the frontend (see "Frontend"). Microsoft support for .NET 8 ended on 10 November 2026; the final servicing release 8.0.34 was released that day. Patching does not restore support. D009 is explicitly **APPROVED: DEVELOPMENT ONLY**: local machines, synthetic/test data only, no production deployment, and no handling of real student or payment records. Migration to a supported LTS .NET runtime is mandatory before production. **PPG-001 remains OPEN and BLOCKING for production readiness** (see [decisions](docs/decisions.md) and [M01](docs/milestones/M01.md)).

| Component | Version / value |
| --- | --- |
| Target framework | .NET 8 (`net8.0`) |
| Microsoft.EntityFrameworkCore.SqlServer | 8.0.34 |
| Microsoft.EntityFrameworkCore.Design | 8.0.34 (development-time only) |
| dotnet-ef CLI | 8.0.34 (global tool; no repository-local tool) |
| Verified x64 SDK / host | 8.0.428 / 8.0.34 |
| Microsoft.NETCore.App / Microsoft.AspNetCore.App | 8.0.34 / 8.0.34 |
| SQL Server instance | `.\SQLEXPRESS` (SQL Server Express) |
| Development database | `CarnelianAcademy_Dev` |

The final remediation installed the official Microsoft x64 SDK ZIP side by side at `%LOCALAPPDATA%\Microsoft\CarnelianDotnet8`, after validating its SHA-512 against Microsoft release metadata. Existing machine-wide SDKs/runtimes and the separate pre-existing .NET 10 installation were preserved. No administrator action or persistent PATH/environment change was made. This task did not install .NET 10/11 or change `TargetFramework`.

Select the patched installation in **each new PowerShell terminal** before running commands. The original default PATH still selects the older machine-wide SDK; `DOTNET_ROOT` alone does not change which `dotnet.exe` PATH selects.

From the repository root:

```powershell
$carnelianDotnetRoot = Join-Path $env:LOCALAPPDATA 'Microsoft\CarnelianDotnet8'
$env:DOTNET_ROOT = $carnelianDotnetRoot
$env:DOTNET_ROOT_X64 = $carnelianDotnetRoot
$env:PATH = "$carnelianDotnetRoot;$env:PATH"
dotnet --info
dotnet --list-runtimes
dotnet ef --version
dotnet restore backend/CarnelianAcademy.sln
dotnet build backend/CarnelianAcademy.sln --no-restore
dotnet test backend/CarnelianAcademy.sln --no-build
dotnet dev-certs https --trust
dotnet run --project backend/CarnelianAcademy.Api --launch-profile https
```

The HTTPS profile runs in Development at `https://localhost:7159` and `http://localhost:5082`. HTTP redirects to HTTPS. Stop the API with Ctrl+C.

If a test/apphost reports "You must install or update .NET", select the patched installation using all three environment assignments above. The pre-existing `DOTNET_ROOT` pointed to a separate .NET 10 installation without .NET 8. Do not fall back to the old machine-wide 8.0.3/8.0.8 runtimes for this task.

## Database

### Connection configuration

The API requires the connection string `ConnectionStrings:CarnelianAcademyDatabase` and fails at startup with a clear error if it is missing. The Development value in `backend/CarnelianAcademy.Api/appsettings.Development.json` uses Windows authentication and contains no credentials:

```text
Server=.\SQLEXPRESS;Database=CarnelianAcademy_Dev;Trusted_Connection=True;TrustServerCertificate=True;
```

`TrustServerCertificate=True` is acceptable only for this local Express instance. If your instance name differs, override the value without editing the file, for example with user secrets or an environment variable:

```powershell
dotnet user-secrets init --project backend/CarnelianAcademy.Api
dotnet user-secrets set "ConnectionStrings:CarnelianAcademyDatabase" "Server=.\MYINSTANCE;Database=CarnelianAcademy_Dev;Trusted_Connection=True;TrustServerCertificate=True;" --project backend/CarnelianAcademy.Api
# or, for the current terminal only:
$env:ConnectionStrings__CarnelianAcademyDatabase = "Server=.\MYINSTANCE;Database=CarnelianAcademy_Dev;Trusted_Connection=True;TrustServerCertificate=True;"
```

List local instances with `Get-Service MSSQL*` (the instance name follows `MSSQL$`). No Production connection string is defined; supply one through deployment configuration, never source control. Migrations are never applied automatically at startup.

### Migrations

Migrations live in `backend/CarnelianAcademy.Api/Data/Migrations`. `InitialBaseline` is intentionally empty: applying it creates the database (if absent) and the `__EFMigrationsHistory` table so future approved schema changes start from a known baseline. EF commands need the Development environment to read the connection string, so pass `-- --environment Development`:

```powershell
# Inspect the target before changing anything
dotnet ef dbcontext info --project backend/CarnelianAcademy.Api -- --environment Development
# Preview the SQL
dotnet ef migrations script --project backend/CarnelianAcademy.Api -- --environment Development
# Apply to the local development database only
dotnet ef database update --project backend/CarnelianAcademy.Api -- --environment Development
# Add a future migration (approved schema changes only)
dotnet ef migrations add <Name> --project backend/CarnelianAcademy.Api --output-dir Data/Migrations -- --environment Development
```

Verify the database and migration history:

```powershell
sqlcmd -S .\SQLEXPRESS -E -C -Q "SELECT MigrationId, ProductVersion FROM CarnelianAcademy_Dev.dbo.__EFMigrationsHistory"
```

## Health endpoints

With the API running, in another PowerShell terminal:

```powershell
Invoke-RestMethod https://localhost:7159/health
Invoke-WebRequest https://localhost:7159/health/database -SkipHttpErrorCheck   # PowerShell 7+
Start-Process https://localhost:7159/swagger
```

`GET /health` is anonymous, performs no database access, and returns HTTP 200 with:

```json
{"status":"Healthy","application":"Carnelian Academy API"}
```

`GET /health/database` is anonymous and performs a real connectivity check (`Database.CanConnectAsync()`). It returns HTTP 200 when the database is reachable:

```json
{"status":"Healthy","database":"Connected"}
```

and HTTP 503 when the server is unreachable or the database does not exist (for example, before `database update`):

```json
{"status":"Unhealthy","database":"Unavailable"}
```

Failure details are written only to the server log; responses never include connection strings, server names, or exception details.

Swagger UI is at `/swagger`; the OpenAPI document is at `/swagger/v1/swagger.json`. Both are available only in Development.

For HTTP-only local troubleshooting, use `--launch-profile http` and `http://localhost:5082/health`. With no HTTPS endpoint configured, redirection cannot occur and the middleware logs a warning. Prefer the HTTPS profile for normal development.

## Tests

`dotnet test backend/CarnelianAcademy.sln` runs integration tests in memory. Endpoint tests replace the database connectivity check or use a synthetic unreachable connection string, so no SQL Server is needed. One opt-in test checks the real local database (read-only) after migrations are applied:

```powershell
$env:CARNELIAN_LOCAL_SQL_TESTS = "1"
dotnet test backend/CarnelianAcademy.sln
Remove-Item Env:CARNELIAN_LOCAL_SQL_TESTS
```

Without the variable, that test is reported as skipped.

## Verification runner (M01-T05)

`scripts/verify-m01.ps1` runs every M01 quality check in one command and writes a JSON report. Use it before asking for a review and before committing.

Prerequisites: Windows PowerShell 5.1 (included with Windows) or later; Node.js and npm (see "Frontend"); the patched .NET 8 installation at `%LOCALAPPDATA%\Microsoft\CarnelianDotnet8` (see "Local setup"); network access for `npm audit` and the NuGet vulnerability scan. Run `npm install` once in `frontend/carnelian-academy-web` first. The runner does not need administrator rights. It installs nothing.

From the repository root, in any PowerShell terminal:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify-m01.ps1                   # default checks
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify-m01.ps1 -IncludeLocalSql  # also the local SQL Server test
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify-m01.ps1 -ContinueOnFailure
```

`-ExecutionPolicy Bypass` applies only to that one PowerShell process. You do not need to select the patched .NET installation first: the runner sets `DOTNET_ROOT`, `DOTNET_ROOT_X64`, and `PATH` for its own process only and restores them before it exits. It also corrects a lower-case drive letter in the working directory, so the Vitest issue described under "Frontend" does not occur.

The runner works in four stages, in this order. It stops at the first failed check unless you pass `-ContinueOnFailure`.

| Stage | Checks |
| --- | --- |
| Environment preflight | PowerShell version; frontend folder, `package.json`, `package-lock.json`, solution, and test project exist; `node` and `npm` on PATH; `dotnet.exe` in the patched installation, selected first on PATH, SDK 8.0.x, and Microsoft.NETCore.App / Microsoft.AspNetCore.App 8.0.34 from that installation |
| Frontend (in `frontend/carnelian-academy-web`) | `npm run lint`, `npm run test:run`, `npm run build`, `npm audit --audit-level=low`, `npm audit --omit=dev --audit-level=low` |
| Backend (in the repository root) | `dotnet restore backend/CarnelianAcademy.sln`, `dotnet build ... --no-restore`, `dotnet test ... --no-build --no-restore`, `dotnet list ... package --vulnerable --include-transitive --format json` |
| Local SQL Server (optional) | Only with `-IncludeLocalSql`: the existing read-only `LocalSqlServerIntegrationTests` test with `CARNELIAN_LOCAL_SQL_TESTS=1` |

Default and SQL behavior:

- By default the SQL stage is reported as `SKIPPED`. The runner clears `CARNELIAN_LOCAL_SQL_TESTS` for its backend tests, even if your terminal has it set, so the default run never uses SQL Server.
- With `-IncludeLocalSql`, the runner uses the existing Development connection string. It does not create or change databases and does not apply migrations. The check fails if the test fails, or if it was skipped or not found.

The runner never runs `npm audit fix`, changes dependencies, applies migrations, starts development servers, or commits or pushes.

Each check prints `[PASS]`, `[FAIL]`, `[SKIPPED]`, or `[NOT RUN]`. `NOT RUN` means the check did not run: an earlier failure stopped the run (`Not run: an earlier check failed.`), or a prerequisite did not pass (`Not run: Prerequisite failed (...)`). The overall result is `PASS` only if every check that ran passed. A failure in the optional SQL check, when requested, makes the result `FAIL`.

With `-ContinueOnFailure`, later independent checks still run, but the overall result stays `FAIL`. Checks that depend on a failed check never run, even with `-ContinueOnFailure`:

- Backend Build and the NuGet scan need Restore.
- Backend Tests and the optional SQL check need Build.

So `dotnet test --no-build` can never report a `PASS` against binaries left over from an earlier build. A preflight failure always stops the run.

The NuGet scan fails if any package is vulnerable, even though `dotnet list package` itself exits with 0. It also fails if the command exits non-zero (for example, an unreachable package source), if it reports any error or warning diagnostic, or if it used no remote (`http`/`https`) package source. In each of those cases the advisory data may be incomplete, so the scan is never reported clean.

Both npm audits pass `--audit-level=low` explicitly. A command-line option takes precedence over `npm_config_audit_level` and any `.npmrc` setting, so a permissive user or global audit level cannot make npm exit with 0 while vulnerabilities exist. As a second safeguard, an audit check fails if npm reports any vulnerability, even when npm exits with 0, and fails if its output has no recognizable summary line. The report keeps the command's exit code separately from the check result, so you can see which rule failed the check.

| Exit code | Meaning |
| --- | --- |
| 0 | PASS: every check that ran passed |
| 1 | FAIL: at least one check failed, or the runner stopped because of an unexpected error |
| 2 | FAIL: environment preflight failed (missing tool, path, or patched .NET runtime) |
| 3 | FAIL: all checks passed, but the JSON report could not be written |

The report is written to `artifacts/verification/m01-latest.json`, which Git ignores. Use `-ReportPath` to write it elsewhere. Each run overwrites it. The report contains a schema version, the UTC timestamp, task `M01-T05`, the Git branch and commit, whether the working tree was clean, tool versions, and each stage and check. Each check records its result, exit code, and duration. When the command's output can be read, it also records test or vulnerability counts, for failed checks as well as passed ones. npm audit counts include a per-severity breakdown when npm prints one. A count that cannot be read is left out, never guessed. Counts never change a failed exit code into `PASS`. The timestamp is formatted culture-independently. The report deliberately contains no command output, environment variable values, connection strings, or absolute paths. Inspect it with:

```powershell
$report = Get-Content artifacts/verification/m01-latest.json -Raw | ConvertFrom-Json
$report.result; $report.counts
$report.stages | ForEach-Object { $_.checks } | Format-Table name, result, exitCode, durationMs
```

Run the runner's own tests with `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/tests/verify-m01.Tests.ps1`. The tests use a temporary fake repository and fake `node`, `npm`, and `dotnet` executables compiled locally with `Add-Type`. They make no real builds, network calls, or SQL Server connections. They cover command order, stop and continue behavior, prerequisite handling after Restore or Build failures, the optional SQL check's metadata, failure counts, the npm audit threshold (permissive `npm_config_audit_level` values, vulnerabilities reported with exit code 0 or 1, and unreadable output, for both audits), NuGet error and warning diagnostics, NuGet output without valid JSON or with no projects, test output without a summary, evaluator exceptions, missing tools and paths, unexpected errors and which stages the report then contains, culture-independent timestamps, report write failures, environment restoration, and the structure of every report produced.

Limitations:

- Windows only (Windows PowerShell 5.1 or later).
- The audits need network access. An unreachable registry or NuGet source reports `FAIL`, not `PASS`.
- Any NuGet warning or error diagnostic fails the vulnerability scan, even a harmless one, because advisory data may be incomplete.
- An unexpected runner error (outside any single check) stops the run. The report then lists only the stages reached so far; later stages are left out of the report. `unexpectedError` is `true`, the overall result stays `FAIL`, and the exit code is 1.
- The runner checks the patched .NET installation path and the 8.0.34 runtimes. It does not verify the SDK download checksum again.
- No browser, HTTPS certificate, or end-to-end checks are included; see "Frontend/API integration" for the manual checks.
- It is not a CI pipeline. GitHub Actions and deployment are out of scope for M01-T05.

Future milestones can reuse the pattern: copy the script, or add stages to it, keeping explicit working directories, recorded exit codes, opt-in switches for checks that need local services, and a report with counts only.

## Configuration and security

ASP.NET Core loads `appsettings.json`, then `appsettings.{Environment}.json`, user secrets (Development), environment variables, and command-line overrides. Launch profiles set Development locally; deployments should use Production. Production uses generic Problem Details for unhandled exceptions and HSTS; configure HTTPS endpoints/certificates for deployment. Restrict `AllowedHosts` to deployment hostnames before exposing the service beyond the local machine.

Do not put secrets, credentials, student data, or local certificates in source control. Use Windows authentication locally; if SQL authentication is ever required, store its credentials in user secrets or environment variables. Authentication and authorization policy design remain future work.

## Frontend

`frontend/carnelian-academy-web` is an independently buildable React single-page application. M01-T03 provides the application shell (header, responsive sidebar, dashboard placeholder) and typed API configuration. M01-T04 adds a System connectivity panel that calls `GET /health` and `GET /health/database` (see "Frontend/API integration"); the frontend still builds and its tests run without a backend. It is a development preview: no authentication, no real student or financial data, and no production deployment (D009; PPG-001 remains OPEN and BLOCKING).

| Component | Version |
| --- | --- |
| Node.js | 24.23.0 verified; supported range `^22.13.0` or `^24.0.0` (`engines` in package.json) |
| npm | 11.16.0 verified |
| React / React DOM | 19.3.1 |
| Vite / @vitejs/plugin-react | 8.3.8 / 6.3.0 |
| TypeScript | 6.0.3 (TypeScript 7 is not yet supported by typescript-eslint) |
| ESLint / typescript-eslint | 10.15.0 / 8.73.0 |
| Vitest / jsdom | 5.1.1 / 29.1.1 (jsdom 30+ requires Node 24.15 or later) |
| React Testing Library / jest-dom / user-event | 16.3.3 / 8.0.0 / 14.6.13 |

Setup and commands (run inside `frontend/carnelian-academy-web`):

```powershell
Set-Location frontend/carnelian-academy-web
npm install            # installs the versions locked in package-lock.json (use `npm ci` for a clean install)
npm run dev            # development server at http://localhost:5173 (fixed port; fails if 5173 is busy)
npm run lint           # ESLint with type-aware TypeScript rules
npm run test           # Vitest in watch mode
npm run test:run       # Vitest once, then exit
npm run build          # type-check (tsc -b) and production build to dist/
npm run preview        # serve the built dist/ locally
```

The dev server listens on localhost only. Stop it with Ctrl+C.

On Windows, run Vitest from a terminal whose working directory uses an upper-case drive letter (`C:\...`). If the current directory is reported as `c:\...` (as some VS Code terminals do), Vitest can load its runner twice and every suite fails with "failed to find the current suite" or "Cannot read properties of undefined (reading 'config')". Fix the current terminal with:

```powershell
Set-Location ($PWD.Path.Substring(0,1).ToUpper() + $PWD.Path.Substring(1))
```

### API base URL

The frontend reads the API location from `VITE_API_BASE_URL` through `src/config/env.ts`. Copy the example file and adjust it if your API runs elsewhere:

```powershell
Copy-Item .env.example .env.local
# .env.local (ignored by Git):
# VITE_API_BASE_URL=https://localhost:7159
```

The value must be an absolute `http` or `https` URL without credentials, query string, or fragment; a trailing slash is removed. A base path is preserved (`https://localhost:7159/api` calls `https://localhost:7159/api/health`). It is validated when first used, with a clear `ConfigurationError` if it is missing or malformed. Every `VITE_` variable is embedded in the browser bundle, so never put tokens or secrets in it. No production address is configured. Vite reads `.env.local` only when the dev server or build starts; restart `npm run dev` after changing it.

`VITE_API_TIMEOUT_MS` is optional and sets the per-request timeout in milliseconds. If it is omitted or empty, the default of 20,000 milliseconds is used; this exceeds SqlClient's default 15-second connect timeout, so a slow database check can still return its 503 contract. A value that is explicitly supplied must be a whole number from 1000 to 120000; any other value is rejected with a `ConfigurationError` and no request is sent.

### Frontend/API integration (M01-T04)

The dashboard's **System connectivity** panel checks the backend on page load and when **Refresh status** is pressed. There is no polling and no automatic retry.

| Service | Status | Meaning |
| --- | --- | --- |
| Backend API | Checking | `GET /health` is in progress. |
| Backend API | Connected | `GET /health` returned HTTP 200 with the exact health contract. |
| Backend API | Unavailable | Network/CORS/certificate failure, timeout, unexpected HTTP status, invalid JSON, or an unexpected body. |
| Backend API | Configuration error | `VITE_API_BASE_URL` or `VITE_API_TIMEOUT_MS` is missing or invalid; no request is sent. |
| Database | Connected / Unavailable | The API's own report: HTTP 200 `Connected` or HTTP 503 `Unavailable`. Also Unavailable if the database check fails after the API answered. |
| Database | Not checked | The API was unavailable or not configured, so the database was **not** verified either way. |

Messages are fixed text; exception details, URLs, and response bodies are never displayed.

Local startup (two terminals; select the patched .NET 8 installation first, see "Local setup"):

```powershell
# Terminal 1 - API (HTTPS profile, Development)
dotnet run --project backend/CarnelianAcademy.Api --launch-profile https

# Terminal 2 - frontend
Set-Location frontend/carnelian-academy-web
Copy-Item .env.example .env.local   # once; VITE_API_BASE_URL=https://localhost:7159
npm run dev                         # open http://localhost:5173
```

HTTPS certificate: the browser must trust the ASP.NET Core development certificate, otherwise `fetch` fails and the panel shows the API as Unavailable ("could not be reached ... development HTTPS certificate is trusted"). Check and trust it with the official .NET tooling:

```powershell
dotnet dev-certs https --check --trust   # exit code 0 when a trusted certificate exists
dotnet dev-certs https --trust           # adds it to the current user's trusted roots (Windows shows a confirmation dialog)
```

Restart the browser after trusting. Do not disable certificate validation. For HTTP-only troubleshooting, run the API with `--launch-profile http` and set `VITE_API_BASE_URL=http://localhost:5082`; do not point the frontend at `http://localhost:5082` while the HTTPS profile is running, because that profile redirects HTTP to HTTPS and the client refuses redirects.

#### Development CORS

The browser treats `http://localhost:5173` and `https://localhost:7159` as different origins, so the API allows the frontend through a CORS policy that exists **only in the Development environment** (decision D012, **APPROVED — LOCAL DEVELOPMENT** by the repository owner):

- Allowed origins come from `Cors:DevelopmentFrontendOrigins` in `appsettings.Development.json` (committed value: `http://localhost:5173`). To override it locally, set an environment variable in the terminal that starts the API. Environment variables take precedence over `appsettings.Development.json`, and `__` stands for the `:` separator, with `__0`, `__1`, and so on for each list entry:

  ```powershell
  $env:Cors__DevelopmentFrontendOrigins__0 = "http://localhost:5174"
  dotnet run --project backend/CarnelianAcademy.Api --launch-profile https
  ```

  The variable applies only to that terminal session; remove it with `Remove-Item Env:Cors__DevelopmentFrontendOrigins__0`. The API project has no `UserSecretsId`, so `dotnet user-secrets` is not a supported way to override this setting.
- Each origin must be `http`/`https` on `localhost`, `127.0.0.1`, or `[::1]`, with no path, query, fragment, credentials, or wildcard. A port and a trailing slash are optional. An invalid entry stops the API at startup without echoing the value. LAN addresses and other hosts are rejected.
- The policy exposes GET responses to configured origins and handles OPTIONS preflights requesting GET. Actual non-GET responses receive no allow-origin header. The policy grants no credential permission or wildcard origin. CORS governs browser response access. Server-side routing and authorization remain separate.
- The Development policy is inactive in Production and other non-Development environments, even if the setting is present.

See [architecture](docs/architecture.md), [decisions](docs/decisions.md), and [M01 status](docs/milestones/M01.md).


## M01-T02 status

Status: **COMPLETED — APPROVED FOR LOCAL DEVELOPMENT** (2026-11-20; final Code Guardian result PASS WITH WARNINGS). M01 remains in progress. Not approved for production: PPG-001 remains OPEN and BLOCKING.

- D008 remains approved: preserve the existing HTTP 503 `{"status":"Unhealthy","database":"Unavailable"}` contract. No endpoint changes were authorized or made.
- D009 is explicitly approved for development only under the restrictions above. PPG-001 stays open and blocking for production readiness.
- D010: the owner accepts the remaining deprecated transitive dependency risks for local development with synthetic/test data only. See the complete deprecated-package inventory and historical security remediation inventory in [decisions](docs/decisions.md). Deprecation is not a confirmed security vulnerability. Actual runtime usage and impact of Microsoft.Identity.Client, Azure.Identity, and related libraries remain unverified; investigate replacement or risk resolution before production. No package changes/overrides were made for this deferral. xUnit v3 migration is deferred as separate maintenance work.
- D006 (SQL Server Express / EF Core foundation) and D007 (explicit migrations, empty `InitialBaseline`) are **APPROVED — LOCAL DEVELOPMENT**.

Current regression results and runtime-resolution evidence are recorded in [M01 verification](docs/milestones/M01.md). No migration was created or applied during final remediation.
