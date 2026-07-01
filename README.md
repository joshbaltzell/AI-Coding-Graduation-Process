# AI Coding Graduation Process

A [Claude Code](https://claude.com/claude-code) skill that runs an automated **risk-and-readiness audit** of an AI-built / "vibe-coded" app before a human reviews it or it ships to production.

It's built for the reality of AI-assisted development: a non-developer builds something real with an AI assistant, and now someone has to decide whether it's safe to share, put in front of a client, or move onto company infrastructure — without reading 30,000 lines of unfamiliar code.

`graduation-audit` detects the failures vibe-coded apps actually have — unenforced auth, tenant-isolation holes (BOLA/IDOR), open datastores, leaked secrets, prompt-injection blast radius, slopsquatted packages, over-permissioned agents — infers the app's risk tier and readiness from evidence, and produces a **triaged, plain-language dossier** plus a "dangerous-paths map" so a reviewer reads the 50 lines that matter, not all 30,000.

## What's in here

| Path | What it is |
|------|------------|
| `skills/graduation-audit/` | The skill: `SKILL.md`, `references/` (progressive-disclosure detail), and runtime `scripts/`. |
| `eval/` | A regression harness — a synthetic vulnerable fixture (`vulnshop`) and a dossier grader — for testing skill changes. Not part of the installed skill. See [`eval/README.md`](eval/README.md). |

## Install

**As a plugin (recommended)** — in Claude Code:

```
/plugin marketplace add joshbaltzell/AI-Coding-Graduation-Process
/plugin install graduation-audit@joshbaltzell/AI-Coding-Graduation-Process
```

**Or copy it in manually:**

```bash
rsync -a skills/graduation-audit/ ~/.claude/skills/graduation-audit/
```

(Or symlink it, or install it via your team's own plugin/marketplace mechanism.)

## Use

In a Claude Code session inside the app you want to audit:

```
/graduation-audit
```

…or just ask in natural language — "is this app safe to share?", "audit my app", "is this ready to graduate?". The skill runs a phased audit (automated scanners → code reading → runtime authz checks where reachable → triage → verdict) and writes `GRADUATION-AUDIT.md` to the repo root. Re-running updates that dossier in place and tracks what changed across runs.

The dossier is written in two registers: a plain-language layer a non-developer can act on, and a developer record (a "dangerous-paths map", runtime test packs, and an evidence trail) for whoever reviews it next.

### Design doctrine

- **Detect, then confirm** — detect every technical risk from the code; only ask the human what code genuinely can't reveal.
- **Hunt wide, grade tight** — a finding only reaches Critical with an execution proof, not a hunch.
- **Tiered effort** — cheap checks for low-risk apps, heavy analysis only where it's warranted; degrades gracefully when run headless (CI / subagent).
- **Privacy** — the dossier describes data *categories*, never reproduces real data samples or PII.
- **Bright line** — the skill may read and propose code changes, but must never mutate production data, infrastructure, secrets, or IAM without a human approval step.

## Adapt it to your organization

This skill was generalized from an internal tool. A few places are deliberately left as **examples to adapt** to your environment:

- **`references/governance-matrix.md`** — an example data-×-autonomy control matrix and review-signal rubric. Replace the tiers, control statuses, and roles with your own AI governance policy.
- **VCS / email-domain detection** (`references/detection-patterns.md`) — wherever it refers to "your organization's approved Git host" or "your company email domain," plug in your actual values.
- **Cloud examples** — remediation steps use common cloud providers (e.g. GCP Secret Manager, Cloud Run IAM, Cloudflare Access) as concrete examples. Adapt to your stack.
- **Review roles & routing** — the dossier names roles like "AI Ops reviewer" and a triage label called the "AI-Ops Review Signal." Treat these as example names — map them to your own review function and routing process.

## Requirements

Claude Code, plus the security scanners the skill calls when present (it degrades gracefully if they're missing): `gitleaks`, a package-manager audit tool (e.g. `pnpm audit` / `pip-audit`), `semgrep`, `trivy`. The skill offers a setup helper for these.

## License

See [`LICENSE`](LICENSE).
