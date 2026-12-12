# Agent prompt templates

These templates put decision D016 (agent roles) into practice. The architect session fills in one template per task and gives the result to the owner, who starts each agent in its own session.

| Template | Role | Session |
| --- | --- | --- |
| [coding-task.md](coding-task.md) | Coding agent | New Codex or Claude Code session |
| [qa-review.md](qa-review.md) | QA agent | New session that did not write the code |
| [security-review.md](security-review.md) | Security agent | New session that did not write the code |

The Code Guardian review is still required for every task. Use the prompts in `docs/code-review-process.md`.

## Flow for one task

1. The architect writes the coding prompt, with its acceptance criteria, and says which reviews are required.
2. The owner approves the prompt and starts the coding agent.
3. The coding agent implements the task, runs the checks, and stops.
4. In new sessions, the owner runs Code Guardian, then QA and security where required.
5. Findings go back to a new coding session by ID, then to a re-review.
6. The owner decides, then commits and merges manually.

## Filling in a template

- Replace every `<...>` placeholder. Delete optional lines that do not apply.
- Copy the acceptance criteria word for word from the approved milestone document.
- List the M00 decisions (DEC-xxx) that the task depends on. A task may not build a rule whose decision is still TBD in `docs/project-status.md`.
- Use synthetic data only. Never paste real student, guardian, or payment records into a prompt.
