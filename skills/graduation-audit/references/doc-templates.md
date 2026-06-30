# Document Generation Templates

Templates for the two on-demand documents generated from an existing `GRADUATION-AUDIT.md` dossier. Both are triggered by natural-language request in-session (see SKILL.md "Document generation" section). Do not re-audit — read the dossier and reframe its content for the target audience.

---

## Contents

- Template 1: Security-Concern Writeup (manager / client / non-technical stakeholder)
- Template 2: Developer Handoff Brief (the reviewing developer)

## Template 1: Security-Concern Writeup

**Audience:** Manager, client, or non-technical stakeholder. Plain language only — no code dumps, no jargon.
**Trigger:** "generate a security-concern writeup for [finding name]" or "generate a security-concern writeup"
**Source:** The relevant finding(s) from the `## Findings` section of `GRADUATION-AUDIT.md`.
**Output file:** Save as `SECURITY-CONCERN-[app-name]-[date].md` in the repo root (or as the user specifies).

```
# Security Concern: <plain-language finding title> — <app name> — <date>

> **Sensitivity:** <If the dossier names a client: "This document is derived from a dossier
> that identifies [client name]. Treat it at [client's data tier] sensitivity — do not share
> more widely than the [client] relationship allows." Else: omit this block.>

## What this is about

<2–3 sentences. What the risk is, in plain terms. Example: "This tool stores customer
contact information, and there is currently no access control preventing anyone with the
link from reading that data — not just your team." No file paths, no CVE numbers.>

## Why it matters

<2–3 sentences. What could go wrong if this isn't fixed, and to whom. Quantify where
possible: "Anyone with the URL could read [data category] for all [N] customers/users."
Name the realistic harm: data exposure, compliance breach, client trust, account loss.>

## Who or what is affected

- **Data involved:** <data categories from the dossier — e.g., "customer email addresses
  and contact details" — never real data values>
- **Who is affected:** <e.g., "all users of the tool", "Bridgestone client records",
  "internal staff contact info">
- **Scope:** <e.g., "all records in the database", "any user with the API link">

## Current status

<One line: is this confirmed or a strong suspicion? e.g., "Confirmed — verified by the
audit." or "High likelihood — requires a developer to confirm." Use the finding's status
tag from GRADUATION-AUDIT.md to calibrate this.>

## What needs to happen

<Ordered list of next steps, plain language. If builder-fixable, say so and mention the
"How to fix these" callout. If it needs a developer or human decision, say that.>

1. <step>
2. <step>

## Timeline recommendation

<Is this urgent (fix before the next user sees it), important (fix within a week), or
advisory (schedule it)? Base on the finding's severity from the audit.>
```

---

## Template 2: Developer Handoff Brief

**Audience:** Developer reviewer or AI Ops member. Technical but skimmable — the dossier distilled, not a transcript.
**Trigger:** "generate a developer handoff brief"
**Source:** The full `GRADUATION-AUDIT.md` dossier. This is a reframing, not a repeat — focus on what the reviewer needs to act, not on the audit methodology.
**Output file:** Save as `HANDOFF-BRIEF-[app-name]-[date].md` in the repo root (or as the user specifies).

```
# Developer Handoff Brief — <app name> — <date>

> **Sensitivity:** <If the dossier names a client: "This document is derived from a dossier
> that identifies [client name]. Treat it at [client's data tier] sensitivity — do not share
> more widely than the [client] relationship allows." Else: omit this block.>

## What this app is

<3–5 lines from the dossier's "What it is" section: purpose, stack, entry points.
Add a note on who built it and whether it's builder-grade or production-grade.>

## Risk classification

- **Data tier:** <from dossier> (evidence: <1-line reason>)
- **Autonomy tier:** <from dossier> (evidence: <1-line reason>)
- **Required bar:** <max of the two>
- **Lane:** <🟢 / 🟡 / 🔴>

## Risk-surface map

<Paste or summarize the "Dangerous-paths map" section from GRADUATION-AUDIT.md.
Keep the grouped structure (Auth, Secrets, Data, Egress, Write/act, Deploy, Agent surface).
This is the map the reviewer needs — not the full findings prose.>

## Outstanding findings — needs human judgment

<From the "Handoff to Reviewer → Outstanding" section. For each:>
- **<Severity> [<tag>]** `<path:line>` — <one-line description> — **Why human:** <one line>

## What the builder has already fixed

<From "Handoff to Reviewer → Resolved by re-run". If none: "No items resolved yet.">

## Accepted risk

<From "Handoff to Reviewer → Accepted risk". If none: "None.">

## What needs your judgment

<The 2–5 things a developer reviewer specifically needs to decide or verify. Drawn from
[needs human — do not auto-fix] findings and load-bearing assumptions. Plain, direct.>

1. <item>
2. <item>

## Runtime authz tests (run these first)

<Paste the copy-pasteable probes from GRADUATION-AUDIT.md "Runtime authz tests" section,
or note "Not applicable — Tier 0/1 read-only app." These confirm or dismiss the most
common vibe-coded failure mode before spending time on the rest.>

## What was checked and found clean

<Brief note from "Suppressed findings" — what the audit looked at and deliberately did
not flag. Helps the reviewer allocate time: "Checked: [list]. All traced to defended paths.">

## Load-bearing assumptions to verify

<From "Load-bearing assumptions" section. The 1–3 unverified facts that would change the
severities above if false, each with the command to settle it.>

## Recommended next step

<One direct line: what should happen next and who should do it. E.g., "Fix the two
[builder-fixable] secrets findings, re-run the audit, then schedule a 30-minute auth
architecture review with a developer before client go-live.">
```

---

*Both templates live here so SKILL.md stays lean. SKILL.md "Document generation" section is the canonical trigger and usage guide.*
