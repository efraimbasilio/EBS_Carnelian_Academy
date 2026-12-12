# Security review prompt template

Run in a new session that did not write or fix the code. Copy the text block, then fill in every `<...>` placeholder.

```text
Carnelian Academy - <Task ID> - Security review

Role: security agent (D016). Read-only review. Follow AGENTS.md and the review boundary, severity levels, and PASS / PASS WITH WARNINGS / BLOCK criteria in .agents/skills/carnelian-code-guardian/SKILL.md and docs/code-review-process.md. Do not change application code, fix findings, stage, commit, push, or switch branches. Do not run attacks against anything except the local development API, and nothing that changes data. If this session wrote or fixed any of the code, stop and report the conflict.

Scope:
- Task: <Task ID>, docs/milestones/<Mxx>.md.
- Compare: <current uncommitted tree against HEAD | commit range <a>..<b>>.
- Security-relevant areas in this task: <for example login, roles, student records, file upload, configuration>.
- Prior reports to take into account: <Code Guardian report / none>.

Check the changed code against the OWASP ASVS Level 2 controls that apply:
1. Authentication and sessions: password storage, lockout, session and token lifetime, logout. <if applicable>
2. Access control: server-side checks on every endpoint, deny by default, role checks matching the approved permission matrix (DEC-011), no record access across roles that is not approved.
3. Input validation and output encoding: request validation, SQL injection (raw SQL, string-built queries), XSS in React (dangerouslySetInnerHTML, unsafe URLs).
4. Sensitive data: student, guardian, and payment fields not logged, not in error responses, not in client bundles, and not in tests or fixtures except as synthetic data.
5. Secrets and configuration: no secrets in Git; Development-only settings (CORS, Swagger, detailed errors) absent in Production.
6. Dependencies: new or changed packages; run the npm and NuGet audits through `scripts/verify-m01.ps1` and report the results.
7. Error handling and logging: no stack traces or internal details in responses; security events logged without personal data.
8. Transport: HTTPS redirection and HSTS where configured.

Do not claim ASVS compliance. Report only what the evidence shows.

Report:
- Findings with IDs SEC-001, SEC-002, ... with severity, Confirmed defect or Possible risk, ASVS reference where known, file and line, evidence, impact, and a recommended fix. Redact any sensitive values.
- The controls checked, and the controls not checked, with reasons.
- Commands run and results, and any limitations.
- Recommendation: PASS, PASS WITH WARNINGS, or BLOCK.
Stop after the report.
```
