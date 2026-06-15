# Governance Matrix (example)

This reference supports the **control-status recommendation** the skill produces in the dossier's **Governance placement** section.

The matrix below is an **example** — a starting template. Adapt the tiers, control statuses, and review roles to your own organization's AI governance policy.

---

## Contents

- Data × Activity Matrix (control-status lookup)
- AI-Ops Review Signal Rubric

## Data × Activity Matrix (control-status lookup)

This is an **example** matrix — adapt the cells to your organization's policy.
Status: **proposed** — treat any placement as a recommendation, not a ratified ruling; your governance owner decides.

| Activity tier \ Data tier | Public | Internal | Confidential | Sensitive |
|---|---|---|---|---|
| **A0 — Advisory / read-only** (Prompting / Productivity) | Allowed | Allowed | Controlled | Restricted |
| **A1 — Writes internal** (AI-Assisted Workflows) | Allowed | Controlled | Restricted | Prohibited |
| **A2 — Writes external / client-facing** (Agentic Automation) | Controlled | Restricted | Restricted | Prohibited |
| **A3 — Unattended / autonomous** (Autonomous Prod. AI) | Restricted | Restricted | Prohibited | Prohibited |

### Control-status definitions (example)

| Status | Meaning | Path out: |
|---|---|---|
| **Allowed** | Full usage permitted; no specific approval required. | Path out: N/A (no restriction to lift) |
| **Controlled** | Permitted under standard procedures; requires registration and periodic human oversight. | Path out: Ensure use-case is registered and periodic human oversight is scheduled; no additional approval required. |
| **Restricted** | Specific executive approval required; sandboxed in approved enterprise environments with strict I/O logging. | Path out: Obtain executive approval; configure sandboxed deployment in an approved enterprise environment with I/O logging enabled; document and re-submit for your governance committee acknowledgment. Reduce data tier or autonomy tier if feasible to exit the Restricted cell. |
| **Prohibited** | Absolute restriction; processing this data type with this activity type is a policy violation. | Path out: Redesign to reduce either the data tier or the autonomy tier so the intersection moves out of the Prohibited cell (e.g., remove the ability to act autonomously, or ensure no Sensitive data is processed). Then seek your governance committee review before proceeding. |

### How to look up the status

1. Take the **data tier** from the dossier's "Data & autonomy tiers" section (Public / Internal / Confidential / Sensitive).
2. Take the **autonomy tier** from the same section (A0 / A1 / A2 / A3).
3. Find the cell at that row × column intersection.
4. Emit it in the dossier's Governance placement section labeled **"per the proposed matrix"** — it is a recommendation, not a ratified ruling.

**Example:** A tool classified as Internal data + A2 autonomy → **Restricted** per the proposed matrix.

---

> **Adapting this to your organization:** The matrix, control statuses, and review
> roles in this file are an example. Map them onto your own AI governance framework —
> your data classifications, autonomy/activity levels, approval roles, and lifecycle
> stages. The skill produces the classifications automatically per app; your framework
> decides what each classification requires.

---

## AI-Ops Review Signal Rubric

The routing label is selected once per audit run, using the signals the report already computes. Select exactly one label:

- **Mandatory** — any of the following holds: the app is client-facing; the data tier is Confidential or Sensitive; autonomy tier is A2+; the app is internet-facing; third-party connector access is present; any unresolved Critical finding exists. Also force to Mandatory when the tier-creep trigger fires (see below).

- **Sample candidate** — any audit that is neither Mandatory nor a clean "No review needed this cycle" — eligible for sampled (not guaranteed) review. Common signals: 🟡 verdict, open High or Medium findings, degraded evidence confidence. When the label is ambiguous, default to Sample candidate.

- **No review needed this cycle** — clean 🟢 auto-pass; data tier is Public or Internal; autonomy tier is A0 or A1; no open High+ findings; evidence confidence is HIGH.

**Tier-creep auto-promote trigger:** If the current required bar (the max of the data tier and autonomy tier, from the "Data & autonomy tiers" section) is a higher tier than the value in the **`Required bar`** column of the most recent prior AUDIT-TRAIL row, force the label to `Mandatory` and set the Basis line to "tier-creep: \<prior tier\> → \<current tier\>". If the most recent prior AUDIT-TRAIL row has no `Required bar` value (pre-v1.2 dossier) or there is no prior row at all (first run), this trigger does not fire — select the label from the static rubric above.
