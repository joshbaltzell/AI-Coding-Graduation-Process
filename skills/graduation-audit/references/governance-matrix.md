# Governance Matrix & Peer Framework Mapping

This reference supports two outputs the skill produces in the dossier's **Governance placement** section:

1. The **control-status recommendation** for the audited tool
2. The **peer-framework mapping** that shows how audit output connects to your organization's internal responsible-AI / governance framework (the culture, vision, and leadership layer)

---

## Contents

- Two meanings of "peer framework" (disambiguation)
- Data × Activity Matrix (control-status lookup)
- How the audit output maps to the peer framework
- Deferred: full document merge
- AI-Ops Review Signal Rubric

## Two meanings of "peer framework" (disambiguation)

"Peer framework" has two **distinct referents** in this codebase, and they must not be conflated:

1. **This file's subject** — your organization's internal responsible-AI / governance framework: the culture, vision, and leadership layer for responsible AI. Everything below maps the audit's output onto it.
2. **The OSS peer security-skill repos** — the external open-source skill/scanner projects (trailofbits, cisco-ai-defense, addyosmani, ljagiello, Eyadkelleh) studied for doctrine **adopt / adapt / reject**. That analysis lives in `references/peer-framework-map.md`, not here.

When you see "peer framework," check which one is meant: this file is about (1); the cross-skill prior-art map is (2).

## Data × Activity Matrix (control-status lookup)

Source: your organization's internal responsible-AI / governance framework (the culture, vision, and leadership layer).
Status: **proposed** — reviewed quarterly by the Governance Committee; not yet formally ratified.

| Activity tier \ Data tier | Public | Internal | Confidential | Sensitive |
|---|---|---|---|---|
| **A0 — Advisory / read-only** (Prompting / Productivity) | Allowed | Allowed | Controlled | Restricted |
| **A1 — Writes internal** (AI-Assisted Workflows) | Allowed | Controlled | Restricted | Prohibited |
| **A2 — Writes external / client-facing** (Agentic Automation) | Controlled | Restricted | Restricted | Prohibited |
| **A3 — Unattended / autonomous** (Autonomous Prod. AI) | Restricted | Restricted | Prohibited | Prohibited |

### Control-status definitions (per the peer framework)

| Status | Meaning | Path out: |
|---|---|---|
| **Allowed** | Full usage permitted; no specific approval required. | Path out: N/A (no restriction to lift) |
| **Controlled** | Permitted under standard procedures; requires registration and periodic human oversight. | Path out: Ensure use-case is registered and periodic human oversight is scheduled; no additional approval required. |
| **Restricted** | Specific executive approval required; sandboxed in approved enterprise environments with strict I/O logging. | Path out: Obtain executive approval; configure sandboxed deployment in an approved enterprise environment with I/O logging enabled; document and re-submit for Governance Committee acknowledgment. Reduce data tier or autonomy tier if feasible to exit the Restricted cell. |
| **Prohibited** | Absolute restriction; processing this data type with this activity type is a policy violation. | Path out: Redesign to reduce either the data tier or the autonomy tier so the intersection moves out of the Prohibited cell (e.g., remove the ability to act autonomously, or ensure no Sensitive data is processed). Then seek Governance Committee review before proceeding. |

### How to look up the status

1. Take the **data tier** from the dossier's "Data & autonomy tiers" section (Public / Internal / Confidential / Sensitive).
2. Take the **autonomy tier** from the same section (A0 / A1 / A2 / A3).
3. Find the cell at that row × column intersection.
4. Emit it in the dossier's Governance placement section labeled **"per the proposed matrix"** — it is a recommendation, not a ratified ruling.

**Example:** A tool classified as Internal data + A2 autonomy → **Restricted** per the proposed matrix.

---

## How the Audit Output Maps to the Peer Framework

Your organization's internal responsible-AI / governance framework is the **culture, vision, and leadership layer** for responsible AI. The `/graduation-audit` skill is the **operational engine** that automatically produces the classifications the peer framework defines — per app, per run.

### Activity level correspondence

| Audit autonomy tier | Peer framework activity level | Risk classification |
|---|---|---|
| A0 — Advisory / read-only | L1 — Prompting / Productivity | LOW |
| A1 — Writes internal | L2 — AI-Assisted Workflows | MEDIUM |
| A2 — Writes external / client-facing | L3 — Agentic Automation | HIGH |
| A3 — Unattended / autonomous | L4 — Autonomous Production AI | CRITICAL |

### Data tier correspondence

| Audit data tier | Peer framework data classification |
|---|---|
| Public | Public (L1) |
| Internal | Internal (L2) |
| Confidential | Confidential (L3) |
| Sensitive | Sensitive (L4) |

### RACI correspondence

The peer framework (p.16) defines ownership by control status. The audit's **Suggested RACI** block maps to it as follows:

| Audit RACI role | Peer framework role | Peer responsibility |
|---|---|---|
| Owner (accountable) | Tech Owner / Business Owner | Architecture & maintenance; business accountability |
| Manager (approved use) | Manager | Operational overview; accountable at Controlled |
| AI Ops reviewer | AI Ops / Enablement | Governance and guidelines; accountable at Restricted/Prohibited |
| Developer reviewer | Tech Owner | Required for Restricted; R at Restricted level |
| Security review | Security | Risk and data protection; accountable at Restricted/Prohibited |

### Manifesto alignment

The peer's AI Manifesto (p.9) establishes seven cultural principles. The audit operationalizes the ones with technical expression:

| Manifesto principle | Audit check |
|---|---|
| 02 / Human accountability remains mandatory | Suggested RACI — every tool has a named Owner |
| 04 / Data is a privilege | Data classification + storage-risk table |
| 06 / Production AI must be understandable | Dangerous-paths map; Phase 0 orientation |
| 02 + 06 / Human oversight on agentic tools | Autonomy tier + "agents can't touch prod" bright line |

Principles 01, 03, 05, 07 are culture/leadership artifacts — they inform the program but do not produce audit findings.

### Lifecycle correspondence

| Peer lifecycle phase | Audit / graduation stage |
|---|---|
| Phase 1 — Foundation (Manifesto, Governance Framework, Matrix, Tools List) | Pre-graduation: matrix placement now produced automatically per tool |
| Phase 2 — Controlled Enablement (policies, vibe-coding guidelines, intake) | Graduation workflow: starter kit + `/graduation-audit` + self-cert |
| Phase 3 — Operationalization (registry, monitoring, incident handling, cost tracking) | Post-graduation: Portfolio inventory, health overlay, recertification |

---

## Deferred: Full Document Merge

**This is an explicit known next step, not this phase's work.**

Your organization's internal responsible-AI / governance framework and the Graduation Standard + `/graduation-audit` skill are currently two complementary programs. Combining them into a single unified program requires:

- Agreement on how the Manifesto, Matrix, and RACI are adopted as the shared governance layer
- A single "graduated tool" lifecycle that spans both programs' stages

Until that alignment happens, this reference is the **integration bridge**: it shows exactly how the audit's outputs map to the peer's classifications so the merge conversation has a concrete hook. The selling point: "your framework defines the classifications; this skill produces them automatically, per app."

*Full merge deferred.*

---

## AI-Ops Review Signal Rubric

The routing label is selected once per audit run, using the signals the report already computes. Select exactly one label:

- **Mandatory** — any of the following holds: the app is client-facing; the data tier is Confidential or Sensitive; autonomy tier is A2+; the app is internet-facing; third-party connector access is present; any unresolved Critical finding exists. Also force to Mandatory when the tier-creep trigger fires (see below).

- **Sample candidate** — any audit that is neither Mandatory nor a clean "No review needed this cycle" — eligible for sampled (not guaranteed) review. Common signals: 🟡 verdict, open High or Medium findings, degraded evidence confidence. When the label is ambiguous, default to Sample candidate.

- **No review needed this cycle** — clean 🟢 auto-pass; data tier is Public or Internal; autonomy tier is A0 or A1; no open High+ findings; evidence confidence is HIGH.

**Tier-creep auto-promote trigger:** If the current required bar (the max of the data tier and autonomy tier, from the "Data & autonomy tiers" section) is a higher tier than the value in the **`Required bar`** column of the most recent prior AUDIT-TRAIL row, force the label to `Mandatory` and set the Basis line to "tier-creep: \<prior tier\> → \<current tier\>". If the most recent prior AUDIT-TRAIL row has no `Required bar` value (pre-v1.2 dossier) or there is no prior row at all (first run), this trigger does not fire — select the label from the static rubric above.
