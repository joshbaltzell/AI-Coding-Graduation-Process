# Remediation Playbook

> **READ-ONLY BRIGHT LINE — THIS FILE IS FOR HUMANS TO RUN, NOT THE SKILL.**
>
> The skill hands these commands to the human — it never executes them. Do not run
> write/delete probes against production. The graduation-audit skill is read-only;
> it detects and reports findings, then points here. A human reads the relevant
> entry and decides whether and how to run the remediation steps.
>
> **Least-privilege rule:** No command in this playbook grants Owner, Editor, or
> equivalently broad roles. Every command is scoped to the minimum action needed.
> Commands that mutate production systems carry an explicit warning.

---

## Contents

- Part 1: Ops-Action Remediation Playbook
- Part 2: Settling Commands (Unsure-resolution checks)

## Part 1: Ops-Action Remediation Playbook

Each entry is keyed by finding type. 🔧 findings in the audit report point here by key.
The human runs these — the skill never does.

Extend this table as new finding types arise. Follow the same four-field structure
(What / GCP-default / Off-GCP fallback / Rationale) to keep entries consistent.

---

### leaked-secret-rotation

**What:** A secret (API key, token, password, connection string) was committed to code
or git history and must be rotated immediately. Rotation is the only real fix —
deletion from history is hard and unreliable. Assume the key is compromised from
the moment it appeared in any commit, even if later removed.

**GCP-default (Secret Manager):**
1. Generate a new key/credential at the **provider's dashboard** (e.g., OpenAI API keys
   page, Stripe dashboard, Google Cloud credentials page) — before revoking the old one.
2. Add the new value as a new secret version in Secret Manager:
   ```
   gcloud secrets versions add SECRET_NAME --data-file=-
   ```
   (Paste the new value at the prompt, then Ctrl-D.)
3. Update the Cloud Run service to reference the new version:
   ```
   gcloud run services update SERVICE_NAME \
     --region REGION \
     --set-secrets=ENV_VAR_NAME=SECRET_NAME:latest
   ```
4. Verify the service starts cleanly, then **revoke the old key at the provider dashboard**.
5. Confirm the old git-committed value no longer grants access (test the revoked key).

> **WARNING (irreversible):** Revoking the old key at the provider is permanent.
> Confirm the service is running on the new key before revoking.
> Git history exposure is permanent regardless — assume the old key was read.

**Off-GCP fallback (GitLab CI / Doppler):**
1. Generate the new key at the provider dashboard first.
2. **GitLab CI/CD variables:** Project → Settings → CI/CD → Variables → edit the
   variable, paste the new value, mark as "Masked". Or update via:
   ```
   # Read-only check first — confirms the variable name exists
   git ls-files | grep -i '\.env\.example' | head -5
   ```
   Then update the variable value in the GitLab UI (Settings → CI/CD → Variables).
3. **Doppler:** `doppler secrets set ENV_VAR_NAME` (interactive prompt) or update
   in the Doppler dashboard (Project → [env] → Secrets → edit value).
4. Redeploy the service so the new secret is picked up.
5. Revoke the old key at the provider dashboard.

**Rationale:** Rotation limits the blast-radius window to between when the key was
committed and when it is revoked. Deletion from git history is unreliable (forks,
mirrors, CI caches may retain it) — treat the old key as permanently compromised.
The two-tier secrets pattern (Secret Manager / GitLab CI vars / Doppler) keeps new
secrets out of the source tree entirely.

---

### public-bucket

**What:** A GCS (Google Cloud Storage) or S3 bucket grants public read access
(`allUsers` / `public-read` ACL), exposing its contents to any internet caller
without authentication.

**GCP-default (Cloud Storage):**
```
# Remove public read from all objects (uniform bucket-level access enabled):
gsutil iam ch -d allUsers:objectViewer gs://BUCKET_NAME

# Confirm the grant is removed:
gsutil iam get gs://BUCKET_NAME
```
If using fine-grained object ACLs rather than uniform access:
- Cloud Console → Storage → [Bucket] → Permissions → remove allUsers entries.
- Then enable uniform bucket-level access: Cloud Console → Storage → [Bucket] →
  Configuration → Enable Uniform Access.

> **Note:** Existing signed URLs remain valid until they expire — this is expected
> and does not require the bucket to stay public.

**Off-GCP fallback (AWS S3):**
```
# Set ACL to private:
aws s3api put-bucket-acl --bucket BUCKET_NAME --acl private

# Enable the "Block Public Access" safety net:
aws s3api put-public-access-block \
  --bucket BUCKET_NAME \
  --public-access-block-configuration \
    BlockPublicAcls=true,IgnorePublicAcls=true,\
    BlockPublicPolicy=true,RestrictPublicBuckets=true
```
AWS Console equivalent: S3 → [Bucket] → Permissions → Block Public Access → Edit → enable all.

**Rationale:** Removes unauthenticated read; existing signed/presigned URLs continue
to work until they expire. Enabling "Block Public Access" (AWS) or uniform access (GCS)
prevents future accidental grants at the object level.

---

### missing-backups

**What:** No automated backup is configured for a persistent datastore (database,
file store, or other stateful service). A backup never tested is effectively no backup.

**GCP-default:**

*Cloud SQL:*
- Console → SQL → [Instance] → Edit → Automated backups → Enable.
- Set a retention window (e.g., 7 days), confirm a backup location.
- To verify restorability, create a test instance from a backup and confirm it starts.

*Cloud Firestore:*
- Enable scheduled exports to a GCS bucket via Cloud Scheduler:
  Console → Cloud Scheduler → Create job → target: Cloud Firestore admin REST API
  (`POST https://firestore.googleapis.com/v1/projects/PROJECT_ID/databases/(default):exportDocuments`).
- Store exports in a dedicated GCS bucket with a separate retention lifecycle.
- Verify by downloading a recent export and spot-checking document counts.

**Off-GCP fallback:**

*Supabase:*
- Dashboard → Project → Database → Backups → enable Point-in-Time Recovery (PITR).
- The free tier may not support PITR — confirm the plan level.
- Test restore by cloning to a shadow project.

*Planetscale / Neon / Turso:*
- Enable scheduled backups in the provider dashboard (Neon: Branches → enable
  continuous branching; Planetscale: Backups tab on the database).

*Self-managed Postgres on a VM:*
- Configure `pg_dump` to run via cron and push the dump to a Cloud Storage bucket
  (or equivalent) outside the VM. Test restore to a staging DB.

**Rationale:** Automated backup is the prerequisite for any restore. A backup that
has never been tested cannot be relied upon in an incident. Set up the backup,
then verify it by restoring once to a non-production target.

---

### no-spend-cap

**What:** No budget alert or spend cap is configured for a paid API or LLM provider.
A runaway LLM loop or retry storm can accrue costs silently before anyone notices.

**GCP-default:**

*GCP Billing budget + alert:*
- Console → Billing → Budgets & alerts → Create budget.
- Scope to the project; set amount to the realistic monthly max.
- Add alert thresholds at 50%, 90%, and 100%; email recipients who need to know.

*Vertex AI / Gemini API quotas:*
- Console → APIs & Services → Quotas → filter for Vertex AI / Generative Language.
- Set per-minute and per-day request quotas to safe upper bounds.

**Off-GCP fallback:**

*OpenAI:*
- Platform → Settings → Limits → Set a monthly spending limit.
- Also set usage notifications at 80% of the limit.

*Anthropic (Claude API):*
- Console → Settings → Usage limits → Set monthly limit.

*Stripe / payment APIs:*
- Create a billing-threshold webhook or Cloud Function that alerts when a
  charge threshold is exceeded.

*Generic (any API with usage metering):*
- If the provider has no native cap, write a Cloud Scheduler job (or cron)
  that queries the usage API and sends an alert (email/Slack) when spend
  exceeds a threshold. This is a soft cap (alert-only), not a hard stop.

**Rationale:** A budget cap plus alert is a circuit breaker. It does not kill
the service at the threshold (GCP alerts are advisory by default) but gives the
team a window to intervene before a loop runs up a multi-thousand-dollar bill
overnight. Hard quotas (Vertex AI) do stop at the limit — set them conservatively
and raise deliberately.

---

### RLS-lock

**What:** One or more Supabase/Postgres tables have Row Level Security (RLS) disabled,
or have policies that permit unauthenticated access (the `auth.uid() = user_id`
null trap, or blanket `USING (true)` policies). Raw `CREATE TABLE` ships with
RLS off — enabling it gates all access to authenticated, policy-matched rows.

**GCP-default:** N/A — Supabase is not a GCP-native service. See Off-GCP steps.

**Off-GCP fallback (Supabase / any Postgres):**

*Enable RLS on the table:*
- Supabase Dashboard → Table Editor → [table] → RLS → Enable Row Level Security.
- Or via SQL (run in the Supabase SQL editor or any Postgres client):
  ```sql
  ALTER TABLE table_name ENABLE ROW LEVEL SECURITY;
  ```

*Add a policy with the null trap corrected:*
```sql
-- Correct pattern — explicit IS NOT NULL check prevents null-bypass
CREATE POLICY "owner-only"
  ON table_name
  FOR ALL
  USING (
    auth.uid() IS NOT NULL
    AND auth.uid() = user_id
  );
```
Do NOT use `USING (auth.uid() = user_id)` alone — for an unauthenticated request
`auth.uid()` is null, and `null = x` evaluates to null (not false), which can
produce unexpected behavior and degrades index use.

*View bypass (Postgres 15+):*
If the table is accessed through a `CREATE VIEW`, add `WITH (security_invoker = true)`
to ensure the view runs as the calling user and respects the underlying table's RLS:
```sql
CREATE OR REPLACE VIEW my_view
  WITH (security_invoker = true)
AS SELECT ...;
```

> **Have a developer review RLS policies** for the null trap and view-bypass
> patterns (see SKILL.md Phase 2 item 12) before marking this resolved.
> Incorrect RLS policies are silent — they appear to work until exploited.

**Rationale:** RLS disabled means any authenticated (and sometimes unauthenticated)
caller can read or write all rows in the table via Supabase's REST or SDK surface.
Enabling RLS and adding a correctly-written policy gates access to rows the
caller owns or is permitted to see.

---

### open-firestore-rules

**What:** Firebase Firestore or Firebase Storage rules are in test mode
(`allow read, write: if true;`) or otherwise allow unauthenticated access.
Test-mode rules expose all data to any internet caller.

**GCP-default (Firebase Console):**
1. Firebase Console → Firestore Database → Rules (tab).
2. Replace test-mode rules with production rules requiring authentication and
   object ownership. Minimal production example:
   ```
   rules_version = '2';
   service cloud.firestore {
     match /databases/{database}/documents {
       match /users/{userId}/{document=**} {
         allow read, write: if request.auth != null
                            && request.auth.uid == userId;
       }
       // Add more collection-specific rules here
     }
   }
   ```
3. For Firebase Storage: Console → Storage → Rules → apply the same pattern.
4. **Test in the Rules Playground first (Console → Firestore → Rules → Rules Playground):**
   - Test with an authenticated user — verify they can read/write their own documents.
   - Test with an unauthenticated user — verify access is denied.
   - Add rules for **every collection your app uses** — any collection not covered by a rule will deny all access after deploy.

> **⚠️ WARNING — overwrites all production rules immediately:** `firebase deploy --only firestore:rules`
> replaces every existing Firestore rule in production at the moment it runs. The minimal template
> above only covers documents under `/users/{userId}/`. Any other collection in your database will
> have **no matching rules** after deploy and will fail all reads and writes until rules are added.
> Customize the template for every collection you use and **test in the Rules Playground (step 4)
> before running the commands below.**

5. Deploy via CLI after confirming the rules are complete and tested:
   ```
   firebase deploy --only firestore:rules
   firebase deploy --only storage
   ```

**Off-GCP fallback:** N/A — Firebase rules are Firebase-specific. If migrating
off Firebase, apply equivalent authentication and authorization checks at the API
layer of the replacement service.

**Rationale:** Firebase test-mode rules (`allow read, write: if true`) exist for
rapid prototyping and expire after 30 days (Firestore) — but only if the project
was created with test mode; existing rules do not auto-expire. Production rules
with `request.auth != null` and object-ownership checks restore the auth gate and
prevent unauthenticated reads or writes by any internet caller.

---

### public-cloud-run

**What:** A Cloud Run service allows unauthenticated invocations (`--allow-unauthenticated`),
meaning any internet caller can reach the service without presenting a valid Google
identity. Appropriate for truly public websites; a risk for internal tools, admin
panels, or services handling non-public data.

**GCP-default:**

> **⚠️ WARNING — outage risk:** Running `--no-allow-unauthenticated` on a live service
> immediately blocks all users. Set up IAP or Cloudflare Access (steps below) **and
> confirm access works in a test browser before running this command**, or schedule
> the change in a maintenance window. For a currently-public website, removing the
> `allUsers` grant without a replacement auth layer takes the site offline instantly.

First, set up the access control layer your team will use (see options below), verify
access works, and then run the lockdown command:

```
# Remove the allUsers invoker grant (run AFTER the access layer is confirmed working):
gcloud run services update SERVICE_NAME \
  --region REGION \
  --no-allow-unauthenticated
```

Access control options:

*For internal tools (your organization's staff only):*
- Console → Security → Identity-Aware Proxy → enable IAP on the Cloud Run service.
- IAP → [service] → Add members → add the team's Google Workspace group with role
  "IAP-secured Web App User" (not Owner or Editor).

*For service-to-service calls:*
- The calling service's service account needs `roles/run.invoker` on the target service.
- Grant via:
  ```
  gcloud run services add-iam-policy-binding SERVICE_NAME \
    --region REGION \
    --member="serviceAccount:SA_EMAIL" \
    --role="roles/run.invoker"
  ```
  (Grant to the specific service account, not `allUsers` or `allAuthenticatedUsers`.)

**Off-GCP fallback (Cloudflare Access):**
- Cloudflare Zero Trust → Access → Applications → Add an application.
- Select "Self-hosted", enter the service URL, configure the policy (e.g., require
  your company email domain or a specific group).
- Requires Cloudflare as the DNS proxy for the service domain.

**Rationale:** Removing `allUsers` invocation requires callers to present a valid
Google identity (or pass through IAP/Cloudflare Access). IAP enforces this at the
proxy layer before the Cloud Run service sees the request — the service code itself
does not need to change. This is the correct posture for any internal tool handling
non-public data.

---

### secret-to-env

**What:** A secret or API key is hardcoded in source code (`.py`, `.ts`, `.js`,
config file, etc.) rather than loaded from an environment variable. This exposes
the secret in the git history, Docker image layers, and any copy of the codebase.

**GCP-default (Secret Manager):**
1. Create a new secret in Secret Manager (generate a fresh key at the provider first
   if the hardcoded one may have been read):
   ```
   gcloud secrets create SECRET_NAME --data-file=-
   ```
   (Paste the value, then Ctrl-D.)
2. Mount it as an environment variable on the Cloud Run service:
   ```
   gcloud run services update SERVICE_NAME \
     --set-secrets=ENV_VAR_NAME=SECRET_NAME:latest
   ```
3. In the code, replace the hardcoded value with `process.env.ENV_VAR_NAME`
   (or the language equivalent).
4. Add `ENV_VAR_NAME=your-value-here` to `.env.example` as a placeholder
   (never the real value).
5. Confirm `.env` is in `.gitignore` and `.dockerignore`.
6. Rotate the old hardcoded key at the provider (assume it was read from git history).

**Off-GCP fallback (GitLab CI / Doppler):**
1. Generate a new key at the provider dashboard (before the old one is revoked).
2. **GitLab CI/CD:** Project → Settings → CI/CD → Variables → Add variable →
   mark as "Masked" and (if appropriate) "Protected". Reference as
   `process.env.ENV_VAR_NAME` in code.
3. **Doppler:** `doppler secrets set ENV_VAR_NAME` or Dashboard → Project →
   [env] → Secrets → add. Reference via the Doppler CLI or SDK injection.
4. Remove the hardcoded value from source and commit the change.
5. Rotate the old key at the provider.

**Rationale:** Environment injection keeps secrets out of the source tree and out
of Docker image layers (where they are extractable via `docker inspect`). Secret
Manager provides audit logging, versioning, and rotation support. Moving a secret
to an env var requires a code change (low-effort); rotating the key at the provider
is the step that actually closes the exposure window.

---

### missing-dockerignore

**What:** No `.dockerignore` file exists in the repo root, meaning `COPY . .`
(or equivalent) in the Dockerfile will include `.env`, `.git`, node_modules,
and other sensitive or large files in the Docker image.

**GCP-default / universal (this fix applies regardless of cloud provider):**
1. Create `.dockerignore` in the repo root with at minimum:
   ```
   .env
   .env.*
   !.env.example
   .git
   .gitignore
   node_modules
   *.log
   *.sql
   *.dump
   *.bak
   *.sqlite
   *.sqlite3
   .DS_Store
   coverage/
   .nyc_output/
   dist/
   build/
   ```
2. Rebuild the Docker image and push to the registry:
   ```
   docker build -t IMAGE_NAME .
   docker push IMAGE_NAME
   ```
3. Verify the image does not contain secrets or `.git`:
   ```
   docker run --rm IMAGE_NAME ls -la /app/.env 2>&1     # should show "no such file"
   docker run --rm IMAGE_NAME ls -la /app/.git 2>&1     # should show "no such file"
   ```
   > **Note:** `docker run` starts a temporary container — it allocates a container
   > namespace, uses the local Docker daemon, and consumes CPU/memory briefly. This
   > is not a strictly read-only operation in the same class as `grep`/`ls`/`git`.
   > `--rm` ensures the container is removed immediately after. Requires Docker to
   > be installed and the image to be **built locally first** (step 2 above).
   > To inspect without starting a container, use the daemon-only alternative:
   ```
   docker inspect IMAGE_NAME | grep -i env
   ```
4. Redeploy from the clean image.

**Rationale:** Docker's `COPY` instruction includes everything not explicitly
excluded. A missing `.dockerignore` is a common source of secrets and git history
in shipped images — both are extractable from the image by anyone with pull access.
The fix is a single file; the rebuild and verify step confirms it worked.

---

## Part 2: Settling Commands (Phase 0.5 Unsure Resolution)
<!-- anchor: settling-commands -->

When a builder answers "Unsure" to a Phase 0.5 interview question, emit the
settling command below where code can answer it. These commands are strictly
**read-only** (grep / cat / git / ls only) — they never write, modify, or
delete anything, and they never reach the network or mutate remote state.

If code genuinely cannot settle the question, fall back to `[needs human]`.

**Extension rule:** Add rows to this table as new interview questions are added.
All commands must remain read-only. Never emit a command that modifies files,
environment variables, or remote state.

| Question key | Settling command | What it reveals |
|---|---|---|
| prod-vs-sandbox-creds | `grep -iE '(DATABASE_URL\|_HOST\|_ENV\|SUPABASE_URL\|OPENAI_BASE_URL)' .env 2>/dev/null \| head -20` | URL contains "prod", "production", a real domain (→ prod), or "localhost", "sandbox", "staging", "test", "127.0.0.1" (→ sandbox). If `.env` is not committed (expected), check `.env.example` for placeholders and ask the builder to confirm. |
| hosting-platform | `ls vercel.json fly.toml firebase.json app.yaml netlify.toml heroku.yml Procfile Dockerfile docker-compose.yml 2>/dev/null` | First file match reveals the platform (see detection-patterns.md § Phase 0 for the signal→platform mapping). No match → "appears to run locally only — see Source: laptop-only". |
| repo-visibility | `git remote get-url origin 2>/dev/null` | Shows the remote host and path. Your organization's approved Git host = company VCS (private org). A personal account on github.com / gitlab.com = personal/public SaaS — cannot confirm public vs. private from the URL alone; falls back to `[needs human]` if ambiguous (human checks repo settings). |
| real-vs-dummy-data | `git ls-files \| grep -iE '\.(json\|csv\|sql\|tsv\|ndjson)$' \| head -10` | Lists committed data files. Follow up with a count of lines and a grep for email/phone patterns (`grep -lnE '[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}' <files>`) to assess whether matches suggest real data. No hits → likely dummy (confirm with human). File count + PII-pattern hits together suggest real data. |
| has-git-remote | `git remote -v 2>/dev/null` | Empty output → laptop-only (bus-factor flag: source is on one machine). URL present → remote host and type readable. |
| client-delivered | `grep -rniE '(client\|customer\|acme\|account[_-]?name)' README.md .env.example 2>/dev/null \| head -10` | Named client in README or env variable names suggests client-delivered. No match → likely internal (confirm with human). Pattern is illustrative — adapt the named-client search term to any known client names in scope. |

> **All commands in this table are read-only.** They use only `grep`, `cat`, `git`,
> and `ls`. None of them write to files, modify environment variables, contact the
> network, or mutate remote state. If a proposed settling command for a new question
> would require any of those operations, it does not belong in this table — use
> `[needs human]` instead.
