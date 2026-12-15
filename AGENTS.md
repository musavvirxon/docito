# Procedure catalog

- Clinical procedure selectors use explicitly doctor-scoped catalog queries and refresh on catalog changes and window focus so custom additions remain available without crossing account boundaries.
- Keep procedure selection eligibility in `src/lib/ownProcedures.ts`, independent of price and public-booking flags, so clinical selection does not hide valid catalog entries.
- Public and patient-facing procedure lists (doctor profile, booking) read through the `get_public_doctor_procedures` RPC, because direct `procedures` reads are owner/clinic-only under RLS.
- Every procedure mutation calls `notifyProceduresChanged()` and `procedures` is in the realtime publication, so open pickers (treatment plans, sessions) refresh instantly.

# Account authentication

- All signed-in password screens use `PasswordSettingsForm` and `passwordUpdateAttributes` so email and social accounts follow consistent current-password rules; recovery omits the current password.
- Link social identities through Supabase Auth on the signed-in account, never merge healthcare records or roles by email in browser code, because verified identity ownership must be enforced by Auth.
- Track recovery authorization from the SDK PASSWORD_RECOVERY event in `passwordRecovery.ts`, validate the user with Auth, and preserve query/hash during language redirects so ordinary sessions or forged URL text cannot authorize recovery.

# Subscription access

- Trial/payment lock state comes from the `get_my_access_status` RPC and is classified only in `src/lib/subscriptionAccess.ts` (tested), so the gate and reminders share one rule set.

# Public browsing and booking

- Doctor profile routes remain public; both booking route aliases use RequireBookingAccount, while booking services independently validate the user, so direct links cannot bypass sign-in.
- Public doctor RPCs return allowlisted display fields and honor public profile visibility; exact slug matching prevents wildcard enumeration, and search/directory functions exclude private profiles to keep RLS-bypassing reads narrowly scoped.

# Public metadata

- Public pages use SEOHead for route-aware social URLs; the static head omits og:url so shared fallbacks cannot misidentify non-home pages.
- Mark route-overridden static metadata with Helmet's data-rh attribute so client navigation replaces fallbacks instead of creating conflicting descriptions and social tags.

# Clinic patient search

- Staff patient lists use search_clinic_patients with an explicit clinic; server checks active patient-management permission and returns allowlisted contact fields, while manual records retain RLS.
- Keep patient search terms out of URL parameters and persistent storage, and key transient queries by user and clinic to avoid sharing sensitive results across accounts or clinics.
