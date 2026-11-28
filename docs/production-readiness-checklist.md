# Production readiness checklist

Use this after each production deploy and whenever the custom domain/WorkOS/PostHog settings change.

References used:

- Brain-Dump starter app: `PWA_SETUP_GUIDE.md`, `ANALYTICS_SETUP_GUIDE.md`, `SEO_SETUP_GUIDE.md`, `CLERK_AUTH_SETUP_GUIDE.md`, `DEPLOYMENT_GUIDE.md`
- Existing Shimizu patterns: `marianas-open` PostHog/SEO/Netlify redirects, `fd-alumni-hub` analytics/SEO manager

## Netlify + GoDaddy custom domain

1. In Netlify, open the Household CFO site → **Domain settings** → **Add custom domain**.
2. Add the purchased domain and choose the primary host (`example.com` or `www.example.com`).
3. If keeping DNS at GoDaddy, add these DNS records in GoDaddy:

   | Type | Name | Value |
   | --- | --- | --- |
   | A | `@` | `75.2.60.5` |
   | CNAME | `www` | the Netlify site host, e.g. `household-cfo.netlify.app` |

   Remove GoDaddy parking/forwarding records that conflict with `@` or `www`.
4. Alternative: switch nameservers to Netlify DNS, but only if there are no existing email/DNS records that need to stay at GoDaddy.
5. Wait for Netlify DNS verification and SSL certificate provisioning.
6. Update Netlify environment:

   ```bash
   VITE_SITE_URL=https://your-domain.com
   VITE_API_BASE_URL=https://your-render-api.onrender.com
   VITE_WORKOS_CLIENT_ID=client_...
   ```

7. Update Render API CORS:

   ```bash
   FRONTEND_URL=https://your-domain.com
   FRONTEND_URLS=https://your-domain.com,https://www.your-domain.com,https://your-netlify-site.netlify.app
   ```

   The API also ships safe defaults for `https://householdcfomethod.com`, `https://www.householdcfomethod.com`, and `https://household-cfo.netlify.app`, but Render env should still include the canonical production domain so future domains/previews are explicit.

8. Redeploy web and API after env changes.

## WorkOS production setup

1. Use the Household CFO WorkOS project's **production** environment (staging is separate).
2. Keep public sign-up disabled; sign-in is invite-only. Email code and Google are the enabled methods.
3. Register the exact `https://<domain>/api/auth/callback` redirect, approved sign-out URLs, and `/login` as the initiate-login URI for each production host.
4. Set keys:
   - Netlify: `VITE_WORKOS_CLIENT_ID=client_...` (optionally `VITE_AUTH_PROVIDER=workos`)
   - Render: `AUTH_PROVIDER=workos` (required on hosted environments; any other value fails closed), `WORKOS_CLIENT_ID=client_...`, `WORKOS_API_KEY=sk_live_...`
5. Remove any leftover `CLERK_*`, `VITE_CLERK_PUBLISHABLE_KEY`, and `AUTH_PUBLIC_PROVIDER` values; they are no longer read.
6. Seed or create the owner/admin user, then use the Admin tab for cohorts and participant invites.
7. Smoke test: invited user can sign in with an email code and with Google; an uninvited user is rejected by `/api/v1/auth/me`.

## PostHog analytics/session replay

Netlify env:

```bash
VITE_PUBLIC_POSTHOG_KEY=phc_...
VITE_PUBLIC_POSTHOG_UI_HOST=https://us.posthog.com
```

The repo ships Netlify proxy rules for `/vera-insights/*` so production custom-domain events go through the app domain instead of directly to `us.i.posthog.com`. Host selection is automatic: custom-domain production uses `/vera-insights`; local/dev and `.netlify.app` deploy previews use direct PostHog ingestion so previews do not depend on the custom-domain proxy.

Privacy defaults in code:

- Analytics is disabled unless a PostHog key is present.
- Autocapture is off; only safe product events are tracked.
- User identification sends app role/status only, not email/name/financial values.
- Session replay is enabled whenever analytics is enabled and masks all inputs/text.
- Product page views omit query strings and fragments; replay/network capture redacts query strings and source document URLs.
- Pilot feedback narrative and screenshots are sent only to the authenticated Rails feedback endpoint, never to PostHog.

The allowed pilot events and coach-visibility boundary are defined in `docs/pilot-analytics-contract.md`. Before deploy, run `npm test` in `web`; its privacy regression check fails if forbidden financial/content properties return to the tracked funnel.

## Plaid production approval and launch

Use `docs/security/plaid-production-runbook.md` as the evidence record and `docs/security/plaid-sandbox-test-matrix.md` for pre-launch testing.

1. Publish one Plaid Link customization with Data Transparency Messaging use case **Track and manage your finances**; set its exact name as `PLAID_LINK_CUSTOMIZATION_NAME`.
2. Confirm every Plaid Dashboard team member shows 2FA **ON**. Sign-in MFA for the app is separate and does not satisfy Plaid Dashboard account security.
3. Set `PLAID_ENV=production`, the Production secret, the independent 32-byte `PLAID_DATA_ENCRYPTION_KEY`, a public HTTPS `PLAID_WEBHOOK_URL` ending in `/api/plaid/webhook`, and the exact HTTPS `PLAID_REDIRECT_URI`. Production startup fails when this set is incomplete.
4. Keep Transactions as the only requested Plaid product. Do not enable Auth, Identity, Transfer, Signal, or Payments for this launch.
5. Confirm the scheduled queue owner is running once and the Admin bank-feed ledger shows current health.
6. After Plaid approval, pilot with Leon's account only. Keep trusted-merchant auto-confirm off, verify balances and transaction lifecycle against the official bank portals, then expand access deliberately.

## PWA checks

Run after deploy:

1. Open Chrome DevTools → **Application**.
2. Confirm `manifest.webmanifest` loads with 192x192 and 512x512 icons.
3. Confirm service worker registers in production.
4. Run Lighthouse PWA audit.
5. Install from desktop Chrome and iOS Safari **Add to Home Screen**.

## SEO checks

After `VITE_SITE_URL` is set and the web app redeploys:

1. Visit:
   - `https://your-domain.com/robots.txt`
   - `https://your-domain.com/sitemap.xml`
   - `https://your-domain.com/og-image.png`
2. Confirm `sitemap.xml` uses the custom domain.
3. Confirm page source has title/description/Open Graph/Twitter metadata.
4. Add Google Search Console property for the custom domain.
5. Verify with DNS TXT at GoDaddy or the provided HTML meta tag.
6. Submit `https://your-domain.com/sitemap.xml`.

## AI models (OpenRouter)

All model choices live in `api/app/services/ai_models.rb` and two env vars. The API logs the configured models once at boot (`[AiModels] text=… transcription=…`) and warns if a retired per-task setting is still present.

| Setting | Used for | Fallback order |
|---|---|---|
| `AI_MODEL` | Every text call: Mia intent + replies, demo/persona-release chat, document extraction, content-source proposals, persona setup | `AI_MODEL` → legacy `OPENROUTER_MODEL` → `anthropic/claude-sonnet-5.5` |
| `AI_TRANSCRIPTION_MODEL` | Voice transcription | `AI_TRANSCRIPTION_MODEL` → legacy `OPENROUTER_TRANSCRIPTION_MODEL` → `openai/whisper-large-v3` |

1. Use a pinned OpenRouter model id (for example `anthropic/claude-sonnet-5.5` or `google/gemini-2.5-flash`), never a `~…-latest` alias, so a provider update cannot change Mia's behavior without a deploy.
2. Until `AI_MODEL` is set, production keeps using `OPENROUTER_MODEL`. To switch, set `AI_MODEL`, redeploy, confirm the boot log line, then remove the retired `OPENROUTER_MIA_MODEL`, `OPENROUTER_MIA_INTENT_MODEL`, `OPENROUTER_EXTRACTION_MODEL`, `OPENROUTER_CONTENT_SOURCE_MODEL`, `OPENROUTER_PERSONA_SETUP_MODEL`, and `MIA_TRANSCRIPTION_MODEL` settings.
3. `OPENROUTER_PDF_ENGINE` (default `mistral-ocr`) and `MIA_TRANSCRIPTION_LANGUAGE` are not model choices and stay as they are.
4. Before changing `AI_MODEL` in production, run the live Mia evals locally against the candidate model and compare with the current one (costs a few cents per run, never part of CI):

   ```bash
   cd api
   RAILS_ENV=test bin/rails db:prepare
   RAILS_ENV=test MIA_LIVE_EVALS=1 OPENROUTER_API_KEY=sk-or-... AI_MODEL=<candidate> bin/rails mia:evals:live
   ```

   Results land in `api/tmp/evals/<timestamp>-<model>.md` (readable transcript) and `.json`.

## Upload blocker triage

If production uploads fail with `Failed to fetch` or a generic browser network error:

1. Confirm Netlify has `VITE_API_BASE_URL=https://your-render-api.onrender.com` and has been redeployed after the env change.
2. Confirm Render has `FRONTEND_URL` / `FRONTEND_URLS` for `https://householdcfomethod.com` and any preview host being tested.
3. Confirm Render has private S3 configuration: `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_REGION`, `AWS_S3_BUCKET`, and `AWS_S3_PREFIX`. Generate and store independent 32-byte base64 keys as `CONTENT_SOURCE_URL_ENCRYPTION_KEY_V1` and `CONTENT_SOURCE_URL_HMAC_KEY_V1`, confirm Solid Queue loads `config/recurring.yml`, then set `CONTENT_SOURCE_URL_INTAKE_ENABLED=true`. Keep the flag false if any prerequisite is missing; file upload remains available while secure web intake is disabled.
4. Confirm Render has backend-only OpenRouter configuration: `OPENROUTER_API_KEY`, `AI_MODEL` (or the legacy `OPENROUTER_MODEL`) per [AI models](#ai-models-openrouter), `MIA_PROVIDER_MAX_CONCURRENCY=4`, `RAILS_MAX_THREADS=8`, optional `AI_TRANSCRIPTION_MODEL=openai/whisper-large-v3`, and optional `MIA_TRANSCRIPTION_LANGUAGE=en`.
5. Check Render logs for `[S3Service] Upload failed`, `[HouseholdFinance::MiaIntentResolver]`, CORS errors, WorkOS authorization errors, transcription configuration errors, or `Private S3 document storage is not configured`.
6. Test an explicit upload from `https://householdcfomethod.com` using a demo-safe `.xlsx` or image file.

## Full production smoke test

For the August pre-FinCon release, the acceptance boundary is the focused four-person validation: a participant can save money in, money out, and one goal; move directly into a useful Mia conversation; and report a blocker without putting private content in analytics. Uploads remain a release blocker until the Ask Mia and My Profile paths are each proven with a demo-safe spreadsheet and image on the custom domain and a real phone.

For each deploy, record the date, deployed commit, tester, account/cohort, desktop browser, real phone/browser, and links to screenshots/log evidence. A checked item without that evidence is not considered production-proven.

```text
Deploy date:
Commit:
Tester:
Participant account/cohort:
Desktop browser:
Phone/browser:
Evidence location:
```

- WorkOS sign-in/sign-out (email code and Google).
- Invited participant lands in the real workspace.
- Uninvited account is denied.
- Incomplete participant sees **Give Mia a useful starting point**, opens the focused five-field kickoff from **Give Mia my starting numbers**, and can open the mobile tester guide.
- Zero-value money fields are blank while editing, accept the first digit without a leading zero, and normalize a blank field to $0 on save.
- Saving the kickoff opens Ask Mia with **Based on my income, spending, and goal, what should I focus on first this month?** ready to send.
- Admin invite creation asks for email, role, and cohort—not a duplicate participant name—and the display name comes from the person's account after sign-in.
- Five-essential setup saves successfully without requiring business, wealth, or debt details, then opens Ask Mia with an editable starter question.
- Optional upload path remains available for budget, statement, receipt, pay-stub, and document checks without competing with the primary Mia path.
- **Report a problem** accepts screen/workflow, attempted, expected, actual, and an optional cropped screenshot; the report response and analytics contain no narrative or private storage key.
- Admin **Pilot feedback inbox** defaults to new reports, opens private detail only on selection, generates screenshot links that expire after five minutes, and records reviewed/resolved/reopened status changes in the household audit trail.
- Home/Budget/Wealth/CFO Filter/Optionality render from saved data.
- Home readiness color, safe-to-spend amount, coach read, and suggested Mia readiness prompt all describe the same approved status.
- Home shows pending transaction/action review counts and the current month inside the annual plan.
- Budget defaults to money in, money out, remaining, grouped Expense Stack, review work, and annual outlook; the dense annual table, income schedule, and activity ledger remain hidden until explicitly opened.
- Saved debt minimums appear as an explicit addition beside the editable category plan, and monthly/annual total money out plus baseline left reconcile to that full amount.
- **Ask Mia to update my plan** opens Ask Mia with the budget-change starter focused and editable.
- **Manage manually** opens directly below the Budget heading, focuses **New category**, and separates category creation, month-by-month editing, and income scheduling into explicit tasks.
- Unsaved month-by-month edits cannot be lost by reselecting or switching manual tools, changing the report period, or closing the manager; save and cancel are available beside the table, and closing returns focus to **Manage manually**.
- My Profile manual setup saves and refreshes Mia context.
- Excel budget template downloads.
- Private document upload → review → edit → apply.
- Applied corrections update saved household numbers.
- Source preview/download/delete work only from explicit controls.
- Ask Mia persists chat and uses approved context.
- Ask Mia turns “Create a School Supplies category under Sinking Fund — Expected and plan $75 every month” into a pending review card; applying it creates the correct category and all 12 monthly allocations, while canceling leaves the plan unchanged.
- Ask Mia resolves a multi-turn reference correctly: ask for the largest category, request “lower that to $3,000 for July,” ask what you were discussing, then say “yes, please do that”; the same category/month/amount must remain active and only a review card may be prepared.
- Existing pending review cards are reused instead of duplicated, and model/provider failure asks for an exact restatement instead of guessing.
- Ask Mia voice input records, transcribes, puts editable transcript in the composer, and does not auto-confirm actuals.
- Ask Mia attachment flow creates a reviewable import from a demo-safe spreadsheet and image on the custom domain.
- My Profile upload flow creates a reviewable import from the same demo-safe file types; a failed read remains retryable and can be reported in-app.
- A completed import labels the drafts actually produced—transactions, household setup values, or both—and does not claim the selected upload route succeeded when extraction produced a different review type.
- Admin tab visible only to admins; participant cannot see it.
- Admin can create cohort, invite participant, resend invite, revoke/remove access.
- Admin participant rows show only invited, signed in, setup state, pending-review state, and last safe activity; inspect the network response and confirm there are no household names, financial values, documents, messages, transactions, readiness scores, or setup percentages.
- Admin feedback list responses contain only workflow, status, screenshot-present state, reporter identity, and timestamps; confirm narrative and private storage keys appear only in the authorized detail/link requests and never in cohort progress or analytics.

## Pilot workflow matrix

Run the representative workflows below on desktop, a real phone, and the automated 390-pixel and 320-pixel projects. Use demo-safe fixtures in production.

| Workflow | Required boundary/evidence |
| --- | --- |
| Invite, sign-in, access | Participant cannot access admin routes or another household; admin role does not expose participant financial content. |
| Manual setup and annual plan | Five essentials save; Budget stays simple by default; focused category, month-by-month, and income tools open near the heading; annual months and allocations persist. |
| Typed and voice capture | Both create pending review only; voice transcript is editable before send. |
| Receipt/document upload | Failure is retryable; success leads to explicit review; source controls require explicit action. |
| Statement matching | Multi-month assignment is correct; existing matches prevent duplicate confirmed actuals. |
| Transaction review | Edit/confirm/ignore are explicit and affect only the selected household. |
| Mia budget action | Review card preserves category/month/amount; apply/cancel is explicit; no action occurs from narration alone. |
| Private source controls | Preview/download links expire and authorize the current household; remove/delete choices are distinguishable and recoverable where promised. |
| Pilot feedback | Narrative and screenshot remain outside analytics and cohort progress; invalid/disguised images are rejected; only admins can read detail, obtain five-minute screenshot links, and auditably change review status. |
| Cohort progress | Invited, signed-in, setup state, pending review, and safe last activity match known test-account state. |

Record failures with the in-app feedback form using only demo-safe descriptions. A local automated pass is necessary but does not replace real iOS Safari and Android Chrome evidence.

## AI provider outage alerts
- Set `OPS_ALERT_EMAILS` on Render (comma-separated) (production uses `admin@shimizu-technology.com`) so someone is emailed, at most once an hour per status, when OpenRouter returns 401/402/403 (bad key, out of credits, access denied). Without it the failure is only logged and Mia quietly answers with scripted fallbacks.
- Production has no `SENTRY_DSN`; setting one also sends these as Sentry errors.
- Keep OpenRouter auto top-up on. On 2026-10-16 the shared account ran out of credits and production Mia fell back silently.

### Local/CI private document storage

For synthetic fixtures on a laptop or in CI, set `STORAGE_BACKEND=local` in the
API environment and restart Rails. No AWS credentials are required. This mode
is refused at boot and at runtime outside development/test. Unset it to use
the existing S3 configuration; production environment variables are unchanged.

Objects use the same namespaced keys as S3, stored under the gitignored
`api/storage/local_s3/`, with each key component hashed using SHA-256 to avoid
filesystem length and reserved-name collisions. This adapter targets POSIX
filesystems (macOS/Linux). Each object atomically publishes a metadata header
and binary body in one private file. Metadata reports the S3
encryption marker for upload-completion compatibility; local files are private
filesystem files, **not encrypted by this adapter**. Use only fictional data.

Set `LOCAL_STORAGE_URL` to the API origin when it differs from
`http://localhost:3000`. Presigned GET and PUT URLs are expiring signed bearer
capabilities, like S3 URLs. Existing authenticated controllers authorize their
issuance; public brand logos retain their existing public issuance path.
Tokens bind the key, operation, filename/disposition or content type/checksum.
The development/test-only route streams downloads and validates PUT checksums.
Existing CORS origin rules apply. Model extraction still requires either the
normal model configuration or test stubs; local storage never calls a model.

Acceptance for this backend change is agent-executed API/service coverage:
fictional multipart statement accepted and persisted, binary round trips,
file upload/copy/head/delete/missing objects, unsafe keys, production refusal,
and signed PUT/GET validity, method binding, expiry and checksum rejection.
Browser review/approve interaction is not exercised by this backend-only pass.
