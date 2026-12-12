# Architecture decisions

## D001 - .NET 8 controller-based API

Status: accepted for M01-T01.
Use ASP.NET Core Web API with controllers, built-in DI, nullable reference types, and environment-specific configuration. This matches the agreed stack and gives future endpoints a consistent location without adding speculative layers.

## D002 - One backend solution, two projects

Status: accepted for M01-T01.
Keep the API and xUnit integration tests in backend/CarnelianAcademy.sln. WebApplicationFactory exercises HTTP behavior in memory and does not need a running database. A public partial Program exposes the entry point to the test host.

## D003 - Development-only Swagger

Status: accepted for M01-T01.
Use Swashbuckle for OpenAPI and Swagger UI in Development. Hide documentation outside Development. Use built-in Problem Details and exception handling in non-development environments to avoid exposing exception details.

## D004 - Anonymous process health

Status: accepted for M01-T01.
GET /health returns the specified status/application JSON without authentication. It checks that the API is responding, not database readiness. Do not introduce database dependencies for this endpoint.

## D005 - Defer persistence and frontend

Status: persistence portion superseded by D006 (M01-T02); frontend still deferred.
SQL Server Express with EF Core and React + Vite + TypeScript remain the intended technologies. M01-T01 added no EF packages, connection strings, migrations, frontend scaffolding, or business modules. Authentication design is also deferred.

## D006 - EF Core 8 with SQL Server Express

Status: **APPROVED — LOCAL DEVELOPMENT** (repository owner; recorded 2026-11-20 at M01-T02 closure). The SQL Server Express and EF Core database foundation is accepted for local development. Production use remains blocked by PPG-001 (D009).
Use EF Core 8.0.34 (`Microsoft.EntityFrameworkCore.SqlServer`, plus `Microsoft.EntityFrameworkCore.Design` as a private development-time asset); `Microsoft.EntityFrameworkCore.Tools` is not needed. M01-T02 initially used 8.0.10 to match the installed CLI; it was updated to the latest EF Core 8 patch, 8.0.34, during security remediation (D010). The global `dotnet-ef` CLI was 8.0.10 before final remediation; the verified final tool inventory is recorded below. A single `CarnelianAcademyDbContext` with no business entities is registered through DI. The connection string `CarnelianAcademyDatabase` is required and validated at startup; Development uses `.\SQLEXPRESS` with Windows authentication and no stored credentials.

## D007 - Explicit migrations with an empty baseline

Status: **APPROVED — LOCAL DEVELOPMENT** (repository owner; recorded 2026-11-20 at M01-T02 closure). Explicit EF Core migrations and the empty `InitialBaseline` migration (`20261119153726_InitialBaseline`) are accepted; preserve the migration history.
Migrations are applied only by explicit `dotnet ef database update` after verifying the target; never automatically at startup. `InitialBaseline` is intentionally empty and records the starting point in `__EFMigrationsHistory`. Placeholder business tables are not created.

## D008 - Separate database health endpoint

Status: **approved by the owner (2026-11-19)**, including the 503 response body.
GET /health stays a database-independent process check (D004). GET /health/database performs a real `CanConnectAsync()` check through `IDatabaseConnectivityCheck`, returning 200 `{"status":"Healthy","database":"Connected"}` or 503. The 503 body `{"status":"Unhealthy","database":"Unavailable"}` was proposed by the developer, because the original task did not specify one, and was approved by the owner; it mirrors the success shape and discloses no details. Failure details are logged server-side only. The endpoint is anonymous like /health; restricting it is part of future authentication design. Request cancellation is propagated as `OperationCanceledException`, not reported as 503 (see architecture, Persistence).

## D009 - Temporary .NET 8 development exception

Status: **APPROVED: DEVELOPMENT ONLY** (explicit owner confirmation recorded 2026-11-19). PPG-001 remains **OPEN and BLOCKING for production readiness**.

Context: Microsoft support for .NET 8 (LTS) ended on 10 November 2026. .NET 8 runtimes and EF Core 8 packages no longer receive security fixes. Before final remediation, the active machine-wide x64 host was 8.0.8 with Microsoft.NETCore.App 8.0.3/8.0.8 and Microsoft.AspNetCore.App 8.0.3. See the final remediation inventory below; patching does not restore platform support.

Exception terms:

- Continued use of .NET 8 (`net8.0`) and EF Core 8 is restricted to local development on developer machines.
- Only synthetic or test data may be used. No real student, guardian, enrollment, billing, or payment records may be stored or processed while the exception applies.
- The application must not be deployed to production, a shared server, or any network-exposed environment under this exception.
- Before production deployment or processing any real student/payment records, the solution must move to a supported LTS .NET version with compatible EF Core, ASP.NET Core, Swashbuckle, and test packages, and the regression testing below must pass. This is open pre-production gate **PPG-001** in `docs/milestones/M01.md`.
- Until then, use the latest available .NET 8 SDK/runtime patch locally.

Original dependency advisory review (2026-11-19, before remediation; `dotnet list package --vulnerable --include-transitive` against nuget.org). These advisories were remediated by D010:

| Package (transitive) | Resolved | Severity | Advisories | Introduced by | Projects |
| --- | --- | --- | --- | --- | --- |
| System.Formats.Asn1 | 5.0.0 | High | GHSA-447r-wph3-92pm | System.Security.Cryptography.Cng 5.0.0 ← Microsoft.Data.SqlClient 5.1.5 ← EF Core SqlServer 8.0.10 | Api, Tests |
| Azure.Identity | 1.10.3 | Moderate | GHSA-wvxc-855f-jvrv, GHSA-m5vv-6r4h-3vj9 | Microsoft.Data.SqlClient 5.1.5 | Api, Tests |
| Microsoft.Identity.Client | 4.56.0 | Low / Moderate | GHSA-x674-v45j-fwxw, GHSA-m5vv-6r4h-3vj9 | Microsoft.Data.SqlClient 5.1.5, Azure.Identity 1.10.3 | Api, Tests |
| System.Net.Http | 4.3.0 | High | GHSA-7jgj-8wvc-jh57 | NETStandard.Library 1.6.1 ← xunit 2.5.3 (pre-existing since M01-T01) | Tests only |
| System.Text.RegularExpressions | 4.3.0 | High | GHSA-cmhx-cq75-c4mj | NETStandard.Library 1.6.1 ← xunit 2.5.3 (pre-existing since M01-T01) | Tests only |

The scan covers NuGet packages only, not the installed .NET runtime. Each advisory's exploitability in this application was not assessed.

Required before closing PPG-001: target a supported LTS .NET version; update EF Core and all packages to compatible supported versions; rerun the vulnerability scan with no unresolved High advisories (or documented owner disposition); regenerate or verify the EF migration snapshot; run the full automated suite, the opt-in local SQL Server test, and the live health endpoint checks; update documentation; obtain independent Code Guardian review.

## D010 - M01-T02 NuGet security remediation

Status: prior package security remediation implemented 2026-11-19; final independent Code Guardian review result (2026-11-20): PASS WITH WARNINGS. **Deprecated dependency deferral: RISK ACCEPTED FOR DEVELOPMENT** by the repository owner (2026-11-19). This explicit approval covers the development-only deprecation deferral; it does not invent approval of other pending decisions.

Remediation updated direct dependencies only, within their current major versions, and stays on .NET 8. No direct references were added to override transitive packages.

| Direct package | Project | Before | After | Reason |
| --- | --- | --- | --- | --- |
| Microsoft.EntityFrameworkCore.SqlServer | Api | 8.0.10 | 8.0.34 | Latest EF Core 8 patch. Brings Microsoft.Data.SqlClient 5.1.9 (from 5.1.5) and declares System.Formats.Asn1 8.0.2 directly. |
| Microsoft.EntityFrameworkCore.Design | Api | 8.0.10 | 8.0.34 | Kept consistent with the SqlServer provider. |
| xunit | Tests | 2.5.3 | 2.9.3 | Same major version. No longer depends on NETStandard.Library 1.6.1. |

Resulting transitive resolution (from `obj/project.assets.json`):

| Previously vulnerable package | Before | After | Why |
| --- | --- | --- | --- |
| System.Formats.Asn1 | 5.0.0 | 8.0.2 | Declared directly by EF Core SqlServer 8.0.34. |
| Azure.Identity | 1.10.3 | 1.12.1 | Via Microsoft.Data.SqlClient 5.1.9. |
| Microsoft.Identity.Client | 4.56.0 | 4.76.0 | Via Microsoft.Data.SqlClient 5.1.9 and Azure.Identity 1.12.1. |
| System.Net.Http | 4.3.0 | not in graph | NETStandard.Library 1.6.1 no longer referenced by xunit 2.9.3. |
| System.Text.RegularExpressions | 4.3.0 | not in graph | Same as above. |

Post-remediation `dotnet list package --vulnerable --include-transitive` (nuget.org, 2026-11-19): no vulnerable packages in either project. A clean scan means no *known* advisory matched at scan time; it does not establish that the application is secure.

Remaining risks:

- **Unsupported platform:** .NET 8 and EF Core 8 are out of support (D009); future vulnerabilities will not be patched. The pre-remediation runtime was older than the 8.0.34 packages; the final runtime inventory is recorded below. PPG-001 remains **OPEN and BLOCKING for production readiness** even after patching.
- **Deprecated transitive packages:** the complete reported deprecated-package inventory is retained below. Microsoft.Identity.Client (`CriticalBugs`), Azure.Identity, Microsoft.Identity.Client.Extensions.Msal, and the related token/JSON dependencies retain security and maintenance risks. Actual runtime usage and possible impact remain **unverified**; Windows authentication is not evidence that these libraries are unused. Deprecation is not itself a confirmed security vulnerability. The owner accepts this risk for local development with synthetic/test data only; no production deployment or real student/payment records are permitted. Investigate usage, compatibility, and replacement/risk resolution before production under PPG-001. No dependency version overrides or package changes are authorized for T02-004.
- **Legacy test framework:** xunit 2.9.3 and its deprecated transitive components remain test-only. xUnit v3 migration is deferred as a separate maintenance item; it requires its own approved task and regression verification.
- **Tooling mismatch:** pre-remediation global `dotnet-ef` was 8.0.10; see the final verified inventory below.
- Not covered: exploitability analysis, runtime-level vulnerabilities, SQL Server Express patch level, and application-level security testing.


### Complete deprecated-package inventory (2026-11-19)

From `dotnet list package --deprecated --include-transitive`. This inventory records deprecation metadata, not confirmed exploitability. All entries are transitive unless marked direct. API = CarnelianAcademy.Api; Tests = CarnelianAcademy.Tests.

| Package | Resolved version | Deprecation reason | Projects |
| --- | --- | --- | --- |
| Azure.Identity | 1.12.1 | Other | API, Tests |
| Microsoft.Identity.Client | 4.76.0 | CriticalBugs | API, Tests |
| Microsoft.Identity.Client.Extensions.Msal | 4.65.0 | Other | API, Tests |
| Microsoft.IdentityModel.Abstractions | 6.35.0 | Legacy | API, Tests |
| Microsoft.IdentityModel.JsonWebTokens | 6.35.0 | Legacy | API, Tests |
| Microsoft.IdentityModel.Logging | 6.35.0 | Legacy | API, Tests |
| Microsoft.IdentityModel.Protocols | 6.35.0 | Legacy | API, Tests |
| Microsoft.IdentityModel.Protocols.OpenIdConnect | 6.35.0 | Legacy | API, Tests |
| Microsoft.IdentityModel.Tokens | 6.35.0 | Legacy | API, Tests |
| System.Collections.Immutable | 6.0.0 | Legacy | API only (Tests resolves a different version) |
| System.IdentityModel.Tokens.Jwt | 6.35.0 | Legacy | API, Tests |
| System.Text.Json | 4.7.2 | Legacy | API, Tests |
| xunit (direct) | 2.9.3 | Legacy | Tests |
| xunit.assert | 2.9.3 | Legacy | Tests |
| xunit.core | 2.9.3 | Legacy | Tests |
| xunit.extensibility.core | 2.9.3 | Legacy | Tests |
| xunit.extensibility.execution | 2.9.3 | Legacy | Tests |

D008 remains **APPROVED**: keep HTTP 503 with exactly `{"status":"Unhealthy","database":"Unavailable"}`. No endpoint contract changes are authorized.

D009 owner decision: temporary .NET 8 use is approved for local development only, synthetic/test data only, with no production deployment and no handling of real student/payment records. Migration to a supported LTS .NET runtime is mandatory before production. **PPG-001: OPEN and BLOCKING for production readiness.**

D010 owner decision: deprecated transitive dependency remediation is deferred for development only. Preserve the inventory and security/maintenance risks; investigate actual runtime usage and replacement/risk resolution before production. Do not override versions merely to clear warnings. xUnit v3 remains separate maintenance work.

D006 and D007 were later explicitly **APPROVED — LOCAL DEVELOPMENT** by the repository owner (recorded 2026-11-20, M01-T02 closure). Their technical content is unchanged.


### Final development environment inventory (2026-11-19; T02-003)

Source: [official Microsoft .NET 8 download information](https://dotnet.microsoft.com/en-us/download/dotnet/8.0) and [release metadata](https://builds.dotnet.microsoft.com/dotnet/release-metadata/8.0/releases.json). Final servicing release: 8.0.34, released 2026-11-10; .NET 8 end of support: 2026-11-10. This remains an unsupported platform.

| Component | Before | After |
| --- | --- | --- |
| Active x64 SDK | 8.0.202, machine-wide | 8.0.428, explicitly selected user-local installation |
| Active x64 host | 8.0.8 | 8.0.34 |
| Microsoft.NETCore.App | 8.0.3, 8.0.8 in machine-wide root | Old versions retained; 8.0.34 added in user-local root |
| Microsoft.AspNetCore.App | 8.0.3 in machine-wide root | Old version retained; 8.0.34 added in user-local root |
| Microsoft.WindowsDesktop.App | 8.0.3, 8.0.8 in machine-wide root | Old versions retained; 8.0.34 added with Windows SDK ZIP |
| Global dotnet-ef | 8.0.10 (active; no local tool) | 8.0.34 (verified active; no local tool) |

Installed location: `%LOCALAPPDATA%\Microsoft\CarnelianDotnet8`. Official x64 ZIP: `https://builds.dotnet.microsoft.com/dotnet/Sdk/8.0.428/dotnet-sdk-8.0.428-win-x64.zip`. Its SHA-512 matched Microsoft release metadata before extraction/execution:

```text
cce1dc5cfb2c5b73ddd9d3658f6009deb85be3a58dbec44a6dfe3910bb32b044ad2fc6bb28c77aded70c73270a204d207fe790dcb82ffca6c7b42c1335b51c21
```

No installer, elevation, reboot, uninstall, or machine-wide environment change was required. No .NET 10/11 was installed. The pre-existing separate user-local SDK 10.0.404 / runtimes 10.0.15 and the machine-wide .NET 8 installation were preserved. PATH and DOTNET_ROOT selection is per-process/per-terminal; the default machine-wide SDK is still old. Follow README's terminal setup before future builds/tests/launches. TargetFramework remains net8.0.

Global tool update: `dotnet tool update --global dotnet-ef --version 8.0.34`; `dotnet ef --version` verified 8.0.34 under the patched installation.

Runtime selection was verified with COREHOST_TRACE for the testhost and API: both resolved Microsoft.NETCore.App and Microsoft.AspNetCore.App from the new 8.0.34 root. Loaded API process modules independently confirmed coreclr.dll and ASP.NET Core from that root. Trace files, package inventory JSON, build outputs, and the verified downloaded ZIP are ignored artifacts under backend project obj/bin directories.

Final NuGet advisory scan (2026-11-19, nuget.org, transitive packages included): **no known vulnerabilities reported for either project**. This is package advisory matching at scan time, not a runtime/application security certification. T02-004 is development-only risk acceptance, not elimination of deprecated-package risks; no package versions were changed during final closure. Investigation and replacement/risk resolution remain required before production. PPG-001 remains **OPEN and BLOCKING**.


<details>
<summary>Complete resolved direct and transitive package inventory at final closure (2026-11-19)</summary>

Generated from `dotnet list backend/CarnelianAcademy.sln package --include-transitive --format json` after restore with SDK 8.0.428. A dash means the package is absent from that project. Deprecation reasons are retained in the separate complete deprecated-package table above.

| Package | API | Tests |
| --- | --- | --- |
| Azure.Core | 1.41.0 (transitive) | 1.41.0 (transitive) |
| Azure.Identity | 1.12.1 (transitive) | 1.12.1 (transitive) |
| coverlet.collector | - | 6.0.0 (direct) |
| Humanizer.Core | 2.14.1 (transitive) | - |
| Microsoft.AspNetCore.Mvc.Testing | - | 8.0.34 (direct) |
| Microsoft.AspNetCore.TestHost | - | 8.0.34 (transitive) |
| Microsoft.Bcl.AsyncInterfaces | 6.0.0 (transitive) | 1.1.1 (transitive) |
| Microsoft.CodeAnalysis.Analyzers | 3.3.3 (transitive) | - |
| Microsoft.CodeAnalysis.Common | 4.5.0 (transitive) | - |
| Microsoft.CodeAnalysis.CSharp | 4.5.0 (transitive) | - |
| Microsoft.CodeAnalysis.CSharp.Workspaces | 4.5.0 (transitive) | - |
| Microsoft.CodeAnalysis.Workspaces.Common | 4.5.0 (transitive) | - |
| Microsoft.CodeCoverage | - | 17.8.0 (transitive) |
| Microsoft.CSharp | 4.5.0 (transitive) | 4.5.0 (transitive) |
| Microsoft.Data.SqlClient | 5.1.9 (transitive) | 5.1.9 (transitive) |
| Microsoft.Data.SqlClient.SNI.runtime | 5.1.2 (transitive) | 5.1.2 (transitive) |
| Microsoft.EntityFrameworkCore | 8.0.34 (transitive) | 8.0.34 (transitive) |
| Microsoft.EntityFrameworkCore.Abstractions | 8.0.34 (transitive) | 8.0.34 (transitive) |
| Microsoft.EntityFrameworkCore.Analyzers | 8.0.34 (transitive) | 8.0.34 (transitive) |
| Microsoft.EntityFrameworkCore.Design | 8.0.34 (direct) | - |
| Microsoft.EntityFrameworkCore.Relational | 8.0.34 (transitive) | 8.0.34 (transitive) |
| Microsoft.EntityFrameworkCore.SqlServer | 8.0.34 (direct) | 8.0.34 (transitive) |
| Microsoft.Extensions.ApiDescription.Server | 6.0.5 (transitive) | 6.0.5 (transitive) |
| Microsoft.Extensions.Caching.Abstractions | 8.0.0 (transitive) | 8.0.0 (transitive) |
| Microsoft.Extensions.Caching.Memory | 8.0.1 (transitive) | 8.0.1 (transitive) |
| Microsoft.Extensions.Configuration | - | 8.0.0 (transitive) |
| Microsoft.Extensions.Configuration.Abstractions | 8.0.0 (transitive) | 8.0.0 (transitive) |
| Microsoft.Extensions.Configuration.Binder | - | 8.0.2 (transitive) |
| Microsoft.Extensions.Configuration.CommandLine | - | 8.0.0 (transitive) |
| Microsoft.Extensions.Configuration.EnvironmentVariables | - | 8.0.0 (transitive) |
| Microsoft.Extensions.Configuration.FileExtensions | - | 8.0.1 (transitive) |
| Microsoft.Extensions.Configuration.Json | - | 8.0.1 (transitive) |
| Microsoft.Extensions.Configuration.UserSecrets | - | 8.0.1 (transitive) |
| Microsoft.Extensions.DependencyInjection | 8.0.1 (transitive) | 8.0.1 (transitive) |
| Microsoft.Extensions.DependencyInjection.Abstractions | 8.0.2 (transitive) | 8.0.2 (transitive) |
| Microsoft.Extensions.DependencyModel | 8.0.2 (transitive) | 8.0.2 (transitive) |
| Microsoft.Extensions.Diagnostics | - | 8.0.1 (transitive) |
| Microsoft.Extensions.Diagnostics.Abstractions | - | 8.0.1 (transitive) |
| Microsoft.Extensions.FileProviders.Abstractions | - | 8.0.0 (transitive) |
| Microsoft.Extensions.FileProviders.Physical | - | 8.0.0 (transitive) |
| Microsoft.Extensions.FileSystemGlobbing | - | 8.0.0 (transitive) |
| Microsoft.Extensions.Hosting | - | 8.0.1 (transitive) |
| Microsoft.Extensions.Hosting.Abstractions | - | 8.0.1 (transitive) |
| Microsoft.Extensions.Logging | 8.0.1 (transitive) | 8.0.1 (transitive) |
| Microsoft.Extensions.Logging.Abstractions | 8.0.2 (transitive) | 8.0.2 (transitive) |
| Microsoft.Extensions.Logging.Configuration | - | 8.0.1 (transitive) |
| Microsoft.Extensions.Logging.Console | - | 8.0.1 (transitive) |
| Microsoft.Extensions.Logging.Debug | - | 8.0.1 (transitive) |
| Microsoft.Extensions.Logging.EventLog | - | 8.0.1 (transitive) |
| Microsoft.Extensions.Logging.EventSource | - | 8.0.1 (transitive) |
| Microsoft.Extensions.Options | 8.0.2 (transitive) | 8.0.2 (transitive) |
| Microsoft.Extensions.Options.ConfigurationExtensions | - | 8.0.0 (transitive) |
| Microsoft.Extensions.Primitives | 8.0.0 (transitive) | 8.0.0 (transitive) |
| Microsoft.Identity.Client | 4.76.0 (transitive) | 4.76.0 (transitive) |
| Microsoft.Identity.Client.Extensions.Msal | 4.65.0 (transitive) | 4.65.0 (transitive) |
| Microsoft.IdentityModel.Abstractions | 6.35.0 (transitive) | 6.35.0 (transitive) |
| Microsoft.IdentityModel.JsonWebTokens | 6.35.0 (transitive) | 6.35.0 (transitive) |
| Microsoft.IdentityModel.Logging | 6.35.0 (transitive) | 6.35.0 (transitive) |
| Microsoft.IdentityModel.Protocols | 6.35.0 (transitive) | 6.35.0 (transitive) |
| Microsoft.IdentityModel.Protocols.OpenIdConnect | 6.35.0 (transitive) | 6.35.0 (transitive) |
| Microsoft.IdentityModel.Tokens | 6.35.0 (transitive) | 6.35.0 (transitive) |
| Microsoft.NET.Test.Sdk | - | 17.8.0 (direct) |
| Microsoft.NETCore.Platforms | 1.1.0 (transitive) | 1.1.0 (transitive) |
| Microsoft.NETCore.Targets | 1.1.0 (transitive) | 1.1.0 (transitive) |
| Microsoft.OpenApi | 1.6.14 (transitive) | 1.6.14 (transitive) |
| Microsoft.SqlServer.Server | 1.0.0 (transitive) | 1.0.0 (transitive) |
| Microsoft.TestPlatform.ObjectModel | - | 17.8.0 (transitive) |
| Microsoft.TestPlatform.TestHost | - | 17.8.0 (transitive) |
| Microsoft.Win32.SystemEvents | 6.0.0 (transitive) | 6.0.0 (transitive) |
| Mono.TextTemplating | 2.2.1 (transitive) | - |
| Newtonsoft.Json | - | 13.0.1 (transitive) |
| NuGet.Frameworks | - | 6.5.0 (transitive) |
| Swashbuckle.AspNetCore | 6.6.2 (direct) | 6.6.2 (transitive) |
| Swashbuckle.AspNetCore.Swagger | 6.6.2 (transitive) | 6.6.2 (transitive) |
| Swashbuckle.AspNetCore.SwaggerGen | 6.6.2 (transitive) | 6.6.2 (transitive) |
| Swashbuckle.AspNetCore.SwaggerUI | 6.6.2 (transitive) | 6.6.2 (transitive) |
| System.ClientModel | 1.0.0 (transitive) | 1.0.0 (transitive) |
| System.CodeDom | 4.4.0 (transitive) | - |
| System.Collections.Immutable | 6.0.0 (transitive) | - |
| System.Composition | 6.0.0 (transitive) | - |
| System.Composition.AttributedModel | 6.0.0 (transitive) | - |
| System.Composition.Convention | 6.0.0 (transitive) | - |
| System.Composition.Hosting | 6.0.0 (transitive) | - |
| System.Composition.Runtime | 6.0.0 (transitive) | - |
| System.Composition.TypedParts | 6.0.0 (transitive) | - |
| System.Configuration.ConfigurationManager | 6.0.1 (transitive) | 6.0.1 (transitive) |
| System.Diagnostics.DiagnosticSource | 6.0.1 (transitive) | 6.0.1 (transitive) |
| System.Diagnostics.EventLog | - | 8.0.1 (transitive) |
| System.Drawing.Common | 6.0.0 (transitive) | 6.0.0 (transitive) |
| System.Formats.Asn1 | 8.0.2 (transitive) | 8.0.2 (transitive) |
| System.IdentityModel.Tokens.Jwt | 6.35.0 (transitive) | 6.35.0 (transitive) |
| System.IO.Pipelines | 6.0.3 (transitive) | 8.0.0 (transitive) |
| System.Memory | 4.5.4 (transitive) | 4.5.4 (transitive) |
| System.Memory.Data | 1.0.2 (transitive) | 1.0.2 (transitive) |
| System.Numerics.Vectors | 4.5.0 (transitive) | 4.5.0 (transitive) |
| System.Reflection.Metadata | 6.0.1 (transitive) | 1.6.0 (transitive) |
| System.Runtime | 4.3.0 (transitive) | 4.3.0 (transitive) |
| System.Runtime.Caching | 6.0.0 (transitive) | 6.0.0 (transitive) |
| System.Runtime.CompilerServices.Unsafe | 6.0.0 (transitive) | 6.0.0 (transitive) |
| System.Security.AccessControl | 6.0.0 (transitive) | 6.0.0 (transitive) |
| System.Security.Cryptography.Cng | 4.5.0 (transitive) | 4.5.0 (transitive) |
| System.Security.Cryptography.ProtectedData | 6.0.0 (transitive) | 6.0.0 (transitive) |
| System.Security.Permissions | 6.0.0 (transitive) | 6.0.0 (transitive) |
| System.Security.Principal.Windows | 5.0.0 (transitive) | 5.0.0 (transitive) |
| System.Text.Encoding | 4.3.0 (transitive) | 4.3.0 (transitive) |
| System.Text.Encoding.CodePages | 6.0.0 (transitive) | 6.0.0 (transitive) |
| System.Text.Encodings.Web | 4.7.2 (transitive) | 4.7.2 (transitive) |
| System.Text.Json | 4.7.2 (transitive) | 4.7.2 (transitive) |
| System.Threading.Channels | 6.0.0 (transitive) | - |
| System.Threading.Tasks.Extensions | 4.5.4 (transitive) | 4.5.4 (transitive) |
| System.Windows.Extensions | 6.0.0 (transitive) | 6.0.0 (transitive) |
| xunit | - | 2.9.3 (direct) |
| xunit.abstractions | - | 2.0.3 (transitive) |
| xunit.analyzers | - | 1.18.0 (transitive) |
| xunit.assert | - | 2.9.3 (transitive) |
| xunit.core | - | 2.9.3 (transitive) |
| xunit.extensibility.core | - | 2.9.3 (transitive) |
| xunit.extensibility.execution | - | 2.9.3 (transitive) |
| xunit.runner.visualstudio | - | 2.5.3 (direct) |

</details>

## D011 - Frontend stack and tooling

Status: **APPROVED — LOCAL DEVELOPMENT** (repository owner; recorded 2026-11-21). Implemented in M01-T03; M01-T03 is **COMPLETED — APPROVED FOR LOCAL DEVELOPMENT** (2026-11-23; independent Code Guardian verdict PASS). Local development only under D009; PPG-001 remains OPEN and BLOCKING for production.

- React 19 + Vite 8 + TypeScript, created from the official `create-vite` 9.3.4 `react-ts` template in `frontend/carnelian-academy-web`, managed with npm and a committed `package-lock.json`. Independent of backend source; no backend or CORS change in M01-T03.
- ESLint 10 with type-aware `typescript-eslint` replaces the template's default oxlint, because the task requires ESLint and type-aware rules flag unsafe `any` usage. `eslint-plugin-jsx-a11y` is omitted because it does not declare ESLint 10 support; peer-dependency overrides were not used.
- TypeScript is pinned to `~6.0.3` instead of the template's 7.0, because typescript-eslint 8.73 supports `>=4.8.4 <6.1.0`.
- Vitest 5 + jsdom + React Testing Library. jsdom is held at 29.1.1 because jsdom 30+ requires Node `^24.15.0` and the verified local Node is 24.14.0; upgrading Node would allow a newer jsdom.
- No router, component library, state library, or HTTP client until a task requires one. API configuration is a single typed, validated `VITE_API_BASE_URL`; browser-visible variables must never contain secrets.

## D012 - Development cross-origin access from the frontend to the API

Status: **APPROVED — LOCAL DEVELOPMENT** (M01-T04, 2026-11-23; approval explicitly provided by the repository owner following the independent Code Guardian verdict PASS WITH WARNINGS). The technical rules below are unchanged from the reviewed proposal. CORS is not a replacement for authentication or authorization. Local development only under D009; PPG-001 remains OPEN and BLOCKING for production. D011 is unchanged.

- The Vite dev server (`http://localhost:5173`) calls the API (`https://localhost:7159`) directly, cross-origin, using native `fetch`; no HTTP library is added.
- The policy is applied only in Development, after HTTPS redirection. The exact configured HTTP(S) origins come from `Cors:DevelopmentFrontendOrigins` (committed: `http://localhost:5173`). Supported hosts are exactly `localhost`, `127.0.0.1`, and `[::1]`. A port and trailing slash are optional. Paths, queries, fragments, credentials, wildcards, and other hosts are rejected at startup.
- The policy exposes actual GET responses to the configured origins and handles OPTIONS preflights requesting GET. Actual non-GET responses and preflights requesting another method receive no allow-origin header. The policy grants no credential permission and is absent in Production. CORS controls whether browsers expose responses to another origin. Server-side routing and authorization determine which requests the API serves.
- Alternative rejected: a Vite dev-server proxy. Proxying to the self-signed development HTTPS endpoint would need TLS verification disabled in the proxy (`secure: false`), and it would hide the real cross-origin behavior the frontend will face.
- Production CORS, hosting topology (same-origin hosting or a reverse proxy), and HTTPS certificates are deferred to the deployment/security foundation work and are not approved by this decision.

## D013 - Single repository for backend and frontend

Status: **APPROVED** (repository owner, in chat, 2026-12-11).

- The API (`backend/`) and the web application (`frontend/carnelian-academy-web`) stay in this one repository. This replaces the two-repository plan (`carnelian-api` and `carnelian-web`) in the Drive "Build Milestones v1.0" M01 scope.
- The projects remain independently buildable and testable. The REST/JSON and OpenAPI contract stays the boundary between them.

## D014 - Phase 1 roadmap and limited first release

Status: **APPROVED** (repository owner, in chat, 2026-12-11). Planning decision only; it approves no business rule.

- The repository follows the Drive "Phase 1 Build Milestones v1.0" roadmap, M00 to M15. Milestone documents are added under `docs/milestones/` as each milestone starts.
- Because only the M01 foundation exists and the remaining estimate is about 22–35 weeks at up to 14 hours a week, the proposal targets (December 2026 prototype, January 2027 UAT, February–March 2027 early-enrollment readiness) are re-forecast:
  - **First release, before early enrollment:** M02 Identity & Access, M03 Academic Setup, M04 Student Master, M05 Guardians & Contacts, M06 Previous School, M07 Enrollment Workflow.
  - **Remaining Phase 1, before SY 2027–2028 opens:** M08–M15 (fees, assessments, cashiering and ledger, Statement of Account and reports, data import, security and backups, UAT, production handover).
- These dates are forecasts, not contract dates. The school must be told of the re-forecast. No production use or real student data before PPG-001 closes and UAT passes.
- Rule-dependent features stay blocked until the matching M00 decisions (DEC-001 to DEC-015) are approved in writing; see `docs/project-status.md`.

## D015 - Supported .NET LTS upgrade before M02

Status: **APPROVED — ORDER OF WORK** (repository owner, in chat, 2026-12-11).

- The move from unsupported .NET 8 / EF Core 8 to a supported .NET LTS version with compatible EF Core and packages is done as M01-T07, before M02 starts.
- This decision sets the order of work only. The target version, package changes, and verification are defined and approved in M01-T07. PPG-001 remains **OPEN and BLOCKING** until that work is completed and independently reviewed.
## D016 - Agent roles: architect, coding, QA, and security

Status: **APPROVED — WORKING PROCESS** (repository owner, in chat, 2026-12-11). Extends the developer/reviewer separation in `AGENTS.md`; it does not replace Code Guardian or the owner's manual Git approval.

- **Architect** (one dedicated Claude Code session): splits milestones into tasks, writes each task prompt from the templates in `docs/agent-prompts/`, keeps `docs/decisions.md`, `docs/milestones/`, and `docs/project-status.md` current, and raises open blockers before each task. The architect session does not write application code, tests, or migrations, and does not review or approve any work.
- **Coding agent** (Codex or a new Claude Code session): implements one approved task from its prompt, adds tests, runs the verification runner, updates documentation, and stops at the review boundary.
- **Code Guardian review** (new session, not the author): the required independent review for every task, as in `docs/code-review-process.md`.
- **QA agent** (new session, not the author): checks the task against its acceptance criteria with test evidence. Required when the task changes user-visible behavior; the task prompt states whether it applies.
- **Security agent** (new session, not the author): checks the task against applicable OWASP ASVS Level 2 controls. Required when the task touches authentication, authorization, personal or payment data, input handling, configuration, secrets, dependencies, or deployment; the task prompt states whether it applies.
- QA and security agents are read-only and follow the Code Guardian review boundary, severity levels, and PASS / PASS WITH WARNINGS / BLOCK criteria. Their finding IDs use the prefixes `QA-` and `SEC-`.
- Order: owner approves the task prompt, coding agent implements, Code Guardian reviews, then QA and security reviews where required. Findings go back to a coding session by ID; reviewers never fix code.
- The owner approves each task start, decides on findings, and performs every commit and merge. A PASS from any agent is advice only.
