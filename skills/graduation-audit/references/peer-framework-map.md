# OSS Peer Security-Skill Framework Map — Adopt / Adapt / Reject

This reference is the durable provenance record of the OSS **peer security-skill repo** review: the five public skill/scanner repos studied in the competitive analysis, and exactly which of their concepts this skill **adopted**, **adapted** to its own doctrine, or **rejected** — each with a traceability id (C-NN) back to that analysis.

It is distinct from your organization's internal responsible-AI / governance framework (mapped in `governance-matrix.md`). That is the culture/vision/leadership layer; this file is about the external open-source peer set. The two share the words "peer framework" and must not be conflated — see the disambiguation note in `governance-matrix.md`.

**Scope guard (read first):** this is a governance / doctrine record **only**. Nothing here changes detection logic, a calibration threshold, the empirical-proof gate, or any element of the finding model — those shipped earlier and are unchanged. Where a peer concept was *adapted*, it is expressed in this skill's own **detect-then-confirm** + **hunt-wide / grade-tight** terms; no foreign framework (e.g. STRIDE) is imported wholesale. The detection items recorded below as "adopted" already shipped in the predecessor milestone; they are noted here for the doctrine record and pointed at where they live — they are **not** re-added.

---

## Contents

- Per-repo lessons
- Adopt / Adapt / Reject mapping
  - Adopt
  - Adapt
  - Reject
- Cheap-delta dispositions
- Provenance note

---

## Per-repo lessons

One row per peer repo, with the single most useful lesson taken from it. Two of these are **doctrine-validations** — an outside party independently arriving at a rule this skill already holds — recorded as confirmation, not as a code change.

| Peer repo | What it is | Most useful lesson |
|---|---|---|
| **trailofbits/skills** | A 50+ skill security marketplace from a top security firm; detectors split into independently-installable plugins. | **Validates our doctrine.** Their `zeroize-audit` independently reinvented our empirical-proof gate (demand an execution proof, don't credit a control by name). Recorded as adopt-as-validation, not a change. Their per-skill cost profile (each plugin carries its own always-on description) is the *opposite* of what this single-front-door audience needs — it confirms the keep-one-skill stance. |
| **cisco-ai-defense/skill-scanner** | A Python tool that scans skills/agent-extensions themselves for malicious content (YARA, bash taint-tracking, bytecode, LLM analyzer). | The **invisible-Unicode / steganographic prompt-injection** blind spot — the one injection class a visible-English grep misses. Adopted as a portable detector (see mapping). Also validated tiered engine economics (free-local default, paid-LLM opt-in). |
| **addyosmani/agent-skills** | A large curated dev-skills set with a `security-and-hardening` skill + `skill-anatomy.md`. | The skill-craft rule **"if removing a section wouldn't change agent behavior, remove it"** — adopted as doctrine; it is the stated rationale for the upcoming **simplify-last trim pass**. Also: tight description gate (agents inject the description into the system prompt) and a cheap structural pre-filter before the expensive eval. |
| **ljagiello/ctf-skills** | Offensive CTF skills; a large domain split into ~11 skills each with many progressive-disclosure `.md` files. | Architecture-at-scale ideas: a suite that validates the skill graph (orphan / dead-link checks), a tiered self-audit suppression model (a marker can silence HIGH but never SECRET), and cost-scoped CI (scan changed skills on PR, all on dispatch). The offensive content itself is not relevant. |
| **Eyadkelleh/awesome-skills-security** | A directory of pentest / red-team skills (payload & wordlist libraries, LLM-testing). | Mostly offensive and low-relevance. The one transferable item: the **LLM-app risk taxonomy names** (data-leakage, cross-session-memory, metadata-disclosure) usable as a light checklist. Adapted minimally (see mapping); "curate down from a giant corpus" also reinforces the size discipline. |

---

## Adopt / Adapt / Reject mapping

The triage below transcribes the already-decided keep / adapt / skip ranking from the competitive analysis; each entry keeps its original id so traceability holds. **Adopt** = taken as-is. **Adapt** = taken as a narrowed slice, re-expressed in this skill's own terms. **Reject** = considered and rejected.

### Adopt

| Id | Concept | Disposition / where it lives |
|---|---|---|
| trailofbits validation | Empirical-proof gate (their `zeroize-audit` reinvented it) | Adopt-as-validation. No change — the empirical gate already requires an execution proof before a Critical; an outside firm landing on the same rule confirms the doctrine. |
| addyosmani validation | "If removing a section wouldn't change agent behavior, remove it" | Adopted as durable skill-craft doctrine, and recorded as the rationale for the **simplify-last trim pass** (the final conservative SKILL.md trim). |
| #1 | CI/CD pipeline security scan (`.github/workflows`: unpinned actions, `pull_request_target` with secrets, over-broad token/OIDC permissions) | Adopted doctrine; **already shipped** in the predecessor milestone — see the CI/CD pipeline security section of `detection-patterns.md`. Presence-gated (free when no workflows exist). Not re-added here. |
| #2 | Directed variant / sibling sweep on any auth/tenant finding (derive the root-cause pattern, sweep siblings, report the cluster as ONE finding with a blast-radius count) | Adopted doctrine; **already shipped** — see the directed sibling sweep note in `detection-patterns.md`. Siblings still flow through the empirical gate. Not re-added here. |
| #3 | Artifact-gated conditional loading of `detection-patterns.md` sub-sections (load a detection family only when its triggering artifact exists) | Adopted as the cost architecture; **already shipped** — see the artifact-gated section headers in `detection-patterns.md` (Container/IaC, LLM-app vocab, OAuth/SSO hardening). Doctrine-native tiering; not re-added here. |
| #4 | Multi-fixture eval corpus + N-of-M recall floor (run headless, require ≥2/3 detection per seeded hole) | Adopted; **already shipped** — see the eval harness (`eval/`) and its recall-floor grading. Dev/CI-side only, zero builder-runtime cost. Not re-added here. |
| #6 | Invisible-Unicode / steganographic prompt-injection — portable codepoint scan (perl/python, never GNU `grep -P` which silently no-ops on BSD grep) | Adopted; **already shipped** — see the invisible-Unicode / steganographic injection note under Anti-prompt-injection in `detection-patterns.md`. Not re-added here. |
| #7 | Fail-open vs fail-secure classification for auth/CORS defaults (inverted defaults, `cors('*')` fallback) | Adopted; **already shipped** — graded conditional with a mandatory suppressor note so it never becomes a flag-everything `getenv` dragnet. Not re-added here. |
| #5 | License / OSS-compliance / IP scan as a separate facts/proposals context output (copyleft contamination, missing LICENSE in client work) | Adopted; **already shipped** — routed to the dossier's context lane (to legal/account), capped at yellow/blue, never graded red/orange. Not re-added here. |

### Adapt

| Id | Concept | Adaptation (in this skill's own terms) |
|---|---|---|
| #9 | "A name is not evidence of behavior" anti-hallucination rule | **Folded as doctrine in this merge** — appended to Probe 4 (Benign-explanation, "grade the instance, not the pattern") in `skeptic-pass-prompt.md`. It is the same fact-vs-inference rule, sharpened: a thing *named* for a security control is not proof the behavior exists or is wired — trace it before crediting or debiting. |
| (Eyadkelleh / cisco taxonomy) | LLM-app risk taxonomy names — data-leakage, cross-session-memory, metadata-disclosure | Adapted as a **light named-checklist reference only**, kept deliberately minimal because ~0 fleet apps use RAG / persistent memory (consistent with the C17 reject below). It is explicitly **not** a new detection family — no detection logic, no severity grading attaches to it. |

### Reject

Considered and rejected (the competitive analysis's ❌ Skip list, plus the ⏸️ Defer). Each carries the original one-line why-not.

| Id | Concept | Why not |
|---|---|---|
| C15 | SCA reachability triage tree | Both halves already ship. |
| C17 | RAG / persistent-memory LLM vocabulary as a detection family | Contingent on RAG/persistent-memory apps; zero exist in the fleet. (The taxonomy names survive as the light checklist under Adapt.) |
| C14 | SSRF DNS-rebinding / TOCTOU | Can never clear the empirical gate; inferred ignore-bait. |
| C13 | Decode-then-execute obfuscation regex | Payoff only in degraded mode; a `curl|sh`-in-docs pattern would flag our own installer. |
| C06 | Full 6-gate FP checklist port | 5 of 6 already ship; the Math-Bounds gate is a crypto construct out of scope. |
| C04 | Combine-greps / no-subagent-per-file | Refuted — we already never fan out per file, and merging the labeled data-type greps risks blurring PII / financial / health buckets. |
| C09 | Diff / re-run REMOVED-control detector | ~80% already covered in `rerun-migration.md`; high false-positive load from relocated guards. |
| C26 | Per-fixture exact-severity eval | Fights the empirical gate; would pressure over-grading. (The useful half — FP-trap fixtures — was already folded into the eval corpus.) |
| C10 | Content-fingerprinting for cross-run identity | A hash over LLM prose that gets reworded every run is *more* brittle, not less. |
| C03 | One-hop flatten audit | A literal flatten inlines 22KB+ and duplicates the byte-identical markers. Actively harmful. |
| C02 | Per-reference size budget + split | Already analyzed and rejected in favor of a ToC-per-reference; never split the report template (breaks the sed-from-h1 emit). |
| C18 | In-skill "Rationalizations to Reject" table | Already ships three times over. |
| C19 | "Downgrade when proof-tool absent" rule | A coarser proxy than the per-finding empirical gate — a precision regression. |
| C23 | Validator-owned exemptions | Targets an exemption feature that does not exist. |
| C24 | `allowed-tools` frontmatter / disable-model-invocation | The skill is not read-only at the tool layer (it needs Write/Edit/AskUserQuestion/Task); a whitelist would break it. |
| C27 | Version-bump / dual-runtime CI | Maintainer tooling for a never-observed failure; loses to the calibration sprint on opportunity cost. |
| C01 (⏸️ defer) | A-la-carte / bundle decomposition into add-on packs | Full fragmentation is wrong for the single-front-door non-dev audience. Trigger to revisit: a detection family irrelevant to >90% of builders **and** materially heavy. The cheap version of its goal is already delivered by the artifact-gated loading above. |

---

## Cheap-delta dispositions

The "cheap deltas" tier (items #8–#13) — what happened to each:

| Id | Concept | Disposition |
|---|---|---|
| #8 | Skeptic Probe-0 "restate the claim" + named TRUE / FALSE-POSITIVE verdicts | Routed to the open **calibration sprint** (owner-driven); only those 2 deltas, since the other gates already ship. |
| #9 | "A name is not evidence of behavior" one-liner | **Folded here** as doctrine — see Probe 4 in `skeptic-pass-prompt.md` (also listed under Adapt above). |
| #10 | Scanner telemetry-hygiene precise wording (`semgrep --metrics=off`; don't overstate "no phone-home" — trivy/pip-audit/semgrep still fetch CVE DBs) | **Recorded, not built here** — it is a wording/mechanism nicety, not doctrine. Fold opportunistically when its host file is next touched. |
| #11 | Reflexive un-suppressible SECRET self-scan — wire the already-installed gitleaks into the deploy lint; drop the unsafe-command linter (a false-positive generator on our own installer one-liners) | **Recorded, not built here** — it is a lint/mechanism change, not doctrine; building it would blur the doctrine-only scope of this merge. Flagged as a worthwhile **future owner-opt-in lint item**. |
| #12 | Structural-integrity lint (every referenced `references/*.md` resolves) | Deferred — the graph is intact today; implement the reference-existence check only if a drift incident occurs. |
| #13 | Per-detection hit-rate telemetry | Spun out to the standalone **fleet-tooling project** (its own repo) — built outside the skill as an aggregator over dossier rows, not a skill change. |

---

## Provenance note

The value of this map is a single durable provenance record: **we considered the whole OSS peer security-skill set — here is exactly what we took, what we narrowed, and what we rejected, and why.** It lets a reviewer (or an open-source reader) confirm prior art was examined deliberately, see the traceability back to the analysis (the C-NN ids), and trust that adapted ideas were re-expressed in this skill's own doctrine rather than imported wholesale.
