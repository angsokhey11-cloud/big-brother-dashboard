# Inventory V2 release gate — approved 01-Jan-2027 (Cambodia time)

The accountant approved 01-Jan-2027 as the official business-period boundary
and will reconcile physical stock separately after the migration. Do not
activate early, do not seed from a stale December preview, and do not
merge/reset the reconstructed rehearsal Supabase branch.

## Preparation (before boundary)
- Verify an actual recoverable production database backup: exact timestamp,
  recovery mechanism, retention and isolated restore validation. Verify Auth
  and relational data, and account for Storage separately. Don't restore over
  the live project as a test. The organization is Pro; this alone is not
  verification of a specific usable backup.
- Re-run catalog preflight against production and compare every existing source
  blob and the four new file paths against the candidate manifests. The
  28-Dec preflight matched all 38 RPC hashes and all 42 existing client
  source paths; the four new paths were absent. Recheck before rollout.
- Review and install the exact 41-file hash-guarded bundle in one migration
  while disabled. Confirm zero V2 events/pools and unchanged V1 behavior.
  Do not use branch merge to replay incomplete legacy migrations. **Done 28-Dec**;
  do not rerun the installation. See [deployment evidence](DEPLOYMENT-20261228.md).
- Prepare actual native release versions on their existing channels (not the
  unsigned review APK or the separate review-ID installer). Check the current
  release heads, build and verify real signed Android upgrade and normal
  Windows Velopack package, including upgrade continuity. Validate the
  updated web/PWA cache and all staff clients. Stage/verify compatible
  clients before enabling V2; prevent stale/queued clients from posting
  during maintenance. User/device acceptance is required, not just builds.

## On the agreed date, before the first new-period posting
1. Pause all stock, invoice, purchase and related writers (web/PWA, native,
   Sangha, background jobs and any outstanding offline queues). Verify
   maintenance and no V1 stock rows dated on/after 01-Jan-2027. Confirm fresh
   recoverable backup/restore plan and record the approval reference.
2. Run the read-only SQL emitted by
   `python build-cutover-sql.py fingerprint` against production. Verify the
   register pools, known/Unknown expiry, outstanding obligations, quantities,
   values, legacy sale bases, documented closed-batch exceptions and zero
   structural checks; retain the confirmed SHA-256 opening fingerprint.
3. With the final snapshot/backup approved, generate the executable SQL:
   ```sh
   python build-cutover-sql.py activate --date 2027-01-01 \
     --fingerprint <approved-64-hex-digest> --backup-ref <verified-backup-ref> \
     --approval-ref <approved-review-ref> --maintenance-confirmed \
     --release-clients-confirmed
   ```
   This is **not** a scheduled task. Run once, atomically, only at the
   approved boundary in the correct production project. It locks all the
   documented opening source tables, checks the business date and empty
   disabled state, regenerates the same draft under the locks, rejects
   a stale fingerprint or structural blockers, seeds the reviewed opening
   without posting historical events, checks quantity/value integrity,
   and enables V2 in the same transaction. Its approval record contains the
   backup reference, fingerprint and recorded expiry/drift evidence. The
   loader also rejects any legacy stock activity on or after the cutoff.
   A lock timeout or any failure rolls back; don't bypass guards.
4. Verify version, access/role scopes, canonical inventory and December
   historic reports; verify new reports and installed release clients.
   Only end maintenance when verified. Supply the dedicated PWA and
   native release channels, with update/acceptance monitoring. No
   destructive data reset after activation; recover via reviewed procedure.

## Evidence (28-Dec-2026)
- Candidate CI run 52201588739: all three jobs successful, 44 shared
  assets, 46 PWA assets, review Windows and Android package builds.
- Opening-register preview: 15,390 good units / USD 35,551.53; 102 damaged /
  USD 406.64; 5,529 good units Unknown expiry; 9,244 remaining legacy
  sale bases; one loan; two disclosed closed-batch aggregate differences.
  These are interim figures, not the final approval/fingerprint.
- Actual isolated cutover rehearsal used real legacy writer fixtures.
  An incorrect fingerprint was rejected without partial seed; the exact
  guarded sequence (with a test-only clock guard) seeded and activated
  inside rollback. The real date guard rejected Jan-01 activation on
  Dec-28. Rehearsal remained disabled and empty afterward.
- At this earlier rehearsal checkpoint production was unchanged. See the
  [28-Dec staged deployment evidence](DEPLOYMENT-20261228.md) for the
  subsequent approved disabled installation and client releases. A synthetic
  database restore is not a verified production restore. Physical reconciliation is not an activation
  prerequisite beyond a verified recorded-register opening; corrections
  use the approved expiry and count-adjustment functions later.

## Production backup dashboard verification (28-Dec-2026)

After the administrator signed in, Supabase showed seven completed daily
physical backups, most recent **27-Dec-2026 23:20:02 UTC (28-Dec-2026
06:20:02 Cambodia time)**. The restore-to-new-project page confirmed
COMPLETED. The point-in-time recovery page showed the optional add-on is
not enabled. Storage objects are not covered by database backups.

**Do not use the physical restore-to-new-project function for this
rehearsal.** Production has 11 active cron jobs (including external HTTP
and a ten-second scheduled job), pg_net and Vault. Supabase's
[clone-project documentation](https://supabase.com/docs/guides/platform/clone-project)
explicitly says a binary clone copies the encryption root key and enabled
external-operation extensions and starts their jobs immediately; jobs
cannot be excluded/paused before this clone. It would risk duplicate
production actions. The $9.68/month additional compute quote was viewed,
but the restore modal was cancelled without creating a project.
Use a private logical backup and a network-isolated restore test instead,
per [Supabase CLI backup/restore guidance](https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore).
Do not export secrets into GitHub, copy Vault root keys, start cron or
webhooks on a rehearsal target, or restore over production. Verification
of the actual logical backup and restore remains outstanding; the prior
synthetic restore is not a substitute. Take a freshly verified recovery
snapshot during the approved cutover maintenance window.
