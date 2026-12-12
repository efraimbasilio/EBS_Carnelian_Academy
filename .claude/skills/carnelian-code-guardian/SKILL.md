---
name: carnelian-code-guardian
description: Read-only Carnelian Academy code review or milestone re-review (Git changes, C#/.NET, TypeScript/React, EF Core/SQL Server, security, tests, documentation). Run only when the owner asks for a review, in a separate session from the developer.
disable-model-invocation: true
---

# Carnelian Code Guardian (Claude Code)

This skill is the Claude Code entry point for the repository's Code Guardian review. The review rules are kept in one place, shared with Codex.

Before doing anything else:

1. If this session implemented or remediated any of the work under review, stop and report the independence conflict. Make no edits and give no verdict.
2. Read and follow these files exactly:
   - `AGENTS.md`
   - `.agents/skills/carnelian-code-guardian/SKILL.md` (the review workflow, checks, findings format, and report structure)
   - `docs/code-review-process.md` (severity levels, verdicts, and re-review)

Then perform the review the owner requested in the arguments below. Stay read-only: do not edit files, stage, commit, push, merge, switch branches, install software, or apply migrations. Stop after the report.

Review request: $ARGUMENTS
