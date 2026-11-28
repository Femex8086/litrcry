# DIGITAL IQ 2026 backend implementation

This branch is a staged backend implementation. Production `main` is not changed.

## First smoke-test endpoint

- `GET /api/health` opens a PostgreSQL connection through the Pages binding named `HYPERDRIVE` and executes `SELECT 1`.
- It returns only a generic status; connection strings, database errors, and personal data are never returned.
- The endpoint does not access event tables or mutate data.

## Required Pages configuration

- Hyperdrive binding: `HYPERDRIVE` -> `diq-hyperdrive`
- Compatibility flag: `nodejs_compat`
- npm dependency: `pg`

## Not implemented yet

Registration, team registration, fee quotes, payment/UTR submission, admin sessions, admin operations, CSV export, rate limiting, and audit operations are not implemented by this smoke test. Do not treat the site as production-ready until those routes and database procedures have been reviewed and tested.

## Security constraints to preserve

- No admission number field or identifier.
- Participant identity is normalized name + normalized Indian mobile; do not auto-merge identity conflicts.
- Treasure Hunt teams contain exactly two distinct participants.
- Fee is INR 50 per participant; verified payment allocations are per participant.
- A submitted UTR is pending evidence for manual review, never proof of payment.
- Admin operations require a server-verified admin identity and audited database procedures.
- Never expose database credentials, HMAC secrets, or service-role keys to browser code.
