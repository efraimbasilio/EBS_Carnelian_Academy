# Carnelian Academy — Claude Code instructions

The repository rules are kept in `AGENTS.md`, which applies to both Codex and Claude Code. They are imported here so there is one source of truth:

@AGENTS.md

## Claude Code specifics

- Code reviews use the `/carnelian-code-guardian` skill (`.claude/skills/carnelian-code-guardian/SKILL.md`), which follows `.agents/skills/carnelian-code-guardian/SKILL.md` and `docs/code-review-process.md`.
- Run a review only in a new Claude Code session that did not implement or remediate the work under review. If the current session took part in that work, stop and report the independence conflict instead of reviewing. Never approve your own work.
- Reviews are read-only. Plan mode or a session without edit permissions is suitable.
