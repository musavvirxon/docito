# Clinic admin i18n

# Secure clinic patient search

- [x] Add server-checked clinic search and protect the related patient-list service
- [x] Replace recent-only filtering with paginated staff search and translations in eleven languages
- [x] Verify server access checks and result bounds, three search-rule tests, and signed-out direct-link behavior
- [ ] Verify the signed-in staff search interface — no authorized session is available for the external Supabase connection

# Public browsing and booking security review

- [x] Summarize the completed security scan without changing unrelated findings
- [x] Review public search and profile data boundaries
- [x] Require an account for direct booking links and verify signed-out browsing
- [x] Run booking access regression tests and verify server-side anonymous rejection

- [x] Correct clinic admin translation namespace mismatches
- [x] Translate remaining main dashboard interface literals
- [x] Translate directly rendered clinic admin child sections
- [x] Synchronize English, Russian, and Uzbek locale keys
- [x] Add translation audit and verify all three languages

# Document branding

- [x] Unify secure clinic and doctor branding resolution
- [x] Apply branding to browser-generated documents
- [x] Apply doctor identity to server-generated documents
- [x] Verify branded PDFs and security checks

# Own procedure selection

- [x] Diagnose procedure price filtering and incorrect existing-plan owner lookup
- [x] Ensure selectors refresh each doctor's own saved procedures
- [x] Verify ownership isolation and procedure eligibility with regression tests
- [ ] Verify the reported account dropdown while signed in — external Supabase session unavailable; supplied email not found in connected account data

# Shared email and social sign-in

- [x] Finish consistent password settings for profile, doctor, and patient accounts
- [x] Validate invalid recovery-link rejection and confirm all four hosted sign-in providers are enabled
- [x] Run password-rule tests and check public sign-in/recovery screens in English, Russian, and Uzbek
- [ ] Verify identity linking, redirect allowlist, and authenticated password/recovery flow — external Supabase does not provide a test session or management access

# Approved SEO fixes

- [x] Improve English homepage search snippet using visible clinic and booking services
- [x] Remove shared homepage preview URL and align public landing pages with route-aware metadata
- [x] Verify rendered metadata and record completed SEO corrections

# Public trial wording

- [x] Align homepage trial translations with 30-day access
- [x] Align remaining public pages, legal trial descriptions and bundled blog offers
- [x] Verify English homepage and signup link, all eleven locale values, and unchanged subscription tests (8 passed); non-English rendered language selection did not match the URL and remains unverified

# Search traffic follow-through

- [x] Focus pharmacy page search metadata and visible copy on stock management and expiry monitoring in all eleven languages
- [x] Verify unique pharmacy metadata, desktop/mobile signup links, and corrected homepage trial offer
- [x] Request publication after the quick security check; deployment completion is not yet verified
