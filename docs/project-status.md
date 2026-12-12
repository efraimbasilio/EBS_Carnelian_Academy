# Project status and blockers

As of 2026-12-11. Source: repository owner, in chat, and the Drive project documents. This file tracks non-code blockers. Update it when a blocker changes.

## Current state

- **Commercial:** the Phase 1 proposal (Option A, PHP 50,000) is **verbally approved only**. Nothing is signed. The payment method (cash by milestone, tuition credit, or hybrid) and tax treatment are open.
- **Requirements (M00):** the requirements questionnaire has **not been sent** to the school. All business-rule decisions DEC-001 to DEC-015 are **TBD**.
- **Development:** M01 foundation in progress; remaining tasks M01-T06 and M01-T07 (see `docs/milestones/M01.md`).
- **Roadmap:** Drive M00–M15 (D014). First release before early enrollment: M02–M07. The rest before SY 2027–2028 opens.
- **Production gate:** PPG-001 is **OPEN and BLOCKING**. Synthetic data only.

## Blockers outside the code

| Blocker | Owner | Done when |
| --- | --- | --- |
| Signed Phase 1 agreement, payment method, and tax treatment | Academy management + developer | Signed copy archived in the Drive folder `01_Approved_Proposal_and_Agreements` |
| Send the M00 questionnaire and hold the review meeting | Developer + Academy (management, registrar, cashier) | MUST decisions answered and signed off |
| Tell the school about the re-forecast and the first-release scope (D014) | Developer | School acknowledges in writing |
| Restrict the Drive folder's "anyone with the link – Editor" sharing | Repository owner | Only named collaborators have access |

## Which M00 decisions block which milestones

Rule-dependent features are not built until their decisions are approved in writing. Unanswered items stay TBD.

| Decision | Topic | Blocks |
| --- | --- | --- |
| DEC-001 | Signed scope and warranty | M00, M15 |
| DEC-011 | User roles and approval matrix | M02 permission matrix, M10, M13 |
| DEC-005 | Returning/transferee rules, section capacity, promotion, school-year cutoffs | M03, M04, M06, M07 |
| DEC-002 | Student status vs enrollment status and transitions | M04, M07 |
| DEC-003 | Minimum payment and temporary enrollment | M07, M09, M10 |
| DEC-004 | Requirements that block final enrollment | M07 |
| DEC-014 | Withdrawal, cancellation, transfer, refunds, year closeout | M07, M09, M10 |
| DEC-010 | Manual teacher/class schedule scope | M03, M11 |
| DEC-006 | Fees, installments, discounts, due dates, penalties | M08, M09 |
| DEC-007 | Payment channels, checks, voids, receipt numbering | M10 |
| DEC-008 | Payment application and prior-year balances | M09, M10 |
| DEC-009 | SOA and report layouts | M11 |
| DEC-012 | Excel migration scope and old balances | M12 |
| DEC-013 | Host, network, backups, retention | M13, M15 |
| DEC-015 | UAT sign-off owner and success criteria | M14, M15 |

For the first release (M02–M07), the decisions needed first are DEC-011, DEC-005, DEC-002, DEC-003, DEC-004, and DEC-014.
