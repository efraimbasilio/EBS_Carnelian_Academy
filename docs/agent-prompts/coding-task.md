# Coding task prompt template

Copy the text block, then fill in every `<...>` placeholder.

```text
Carnelian Academy - <Task ID> - <Task title>

Role: coding agent (D016). Implement only this task. Follow AGENTS.md.

Before you start:
- Run `git branch --show-current` and `git status --short`. On main, stop and ask the owner to switch branches. Preserve existing changes.
- Read docs/architecture.md, docs/decisions.md, docs/milestones/<Mxx>.md, and docs/project-status.md.

Goal:
<one or two sentences on what this task delivers and why>

In scope:
- <item>
- <item>

Out of scope (do not implement):
- <item>
- Any business rule not approved in docs/decisions.md. These M00 decisions are still TBD: <DEC-xxx list, or "none apply">. If the work needs one, stop and report it.

Acceptance criteria (copied from docs/milestones/<Mxx>.md):
1. <criterion>
2. <criterion>

Constraints:
- Stack: <current .NET / EF Core / React versions per docs/decisions.md>.
- Do not install software or add packages unless listed here: <approved packages, or "none">.
- Schema changes need EF Core migrations. Do not apply migrations to any database except the local development database, and only if this prompt allows it: <allowed / not allowed>.
- Do not change the REST/OpenAPI contract unless listed in scope. Explain any contract change.
- Synthetic data only. No secrets in code, config, logs, or docs.

Tests and checks:
- Add automated tests for the new behavior and its failure cases.
- Run `scripts/verify-m01.ps1` <and the SQL stage, if required> and report every command and result.
- Update the docs: <README / setup / milestone doc / decisions>.

Stop when:
- The acceptance criteria are met and the checks have been run, or you are blocked.
- Report: changed files, test results, any deviation from this prompt, and open questions.
- Do not commit, push, merge, or switch branches. Do not start the next task.

Reviews required after this task: Code Guardian (always) <, QA> <, security>.
```
