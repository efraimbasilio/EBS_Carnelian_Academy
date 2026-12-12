# QA review prompt template

Run in a new session that did not write or fix the code. Copy the text block, then fill in every `<...>` placeholder.

```text
Carnelian Academy - <Task ID> - QA review

Role: QA agent (D016). Read-only review. Follow AGENTS.md and the review boundary, severity levels, and PASS / PASS WITH WARNINGS / BLOCK criteria in .agents/skills/carnelian-code-guardian/SKILL.md and docs/code-review-process.md. Do not change application code, fix findings, stage, commit, push, or switch branches. If this session wrote or fixed any of the code, stop and report the conflict.

Scope:
- Task: <Task ID>, docs/milestones/<Mxx>.md.
- Compare: <current uncommitted tree against HEAD | commit range <a>..<b>>.
- Prior reports to take into account: <Code Guardian report / none>.

Check:
1. Each acceptance criterion: met, not met, or not verifiable, with evidence (test name, command output, or file and line).
2. Automated tests: do they cover the new behavior, the error cases, and boundaries? List missing cases.
3. Run `scripts/verify-m01.ps1` <and the SQL stage, if safe and requested> after reading it. Report every command and result. Mark checks not run, with reasons.
4. Manual checks, if the task changes the UI or API: <steps, for example start the API and the web app and check screen X>. Use synthetic data only.
5. Regressions: confirm that the existing behavior listed in the milestone still works.
6. Documentation: setup and usage steps match the code.
7. UAT scenarios this task touches: <S0x list, or "none">. Say whether each is now testable.

Report:
- Findings with IDs QA-001, QA-002, ... with severity, file and line, evidence, impact, and a recommended fix.
- A table of acceptance criteria and their status.
- Commands run and results, and any limitations.
- Recommendation: PASS, PASS WITH WARNINGS, or BLOCK.
Stop after the report.
```
