# DIGITAL IQ 2026

Static HTML/CSS/vanilla JavaScript frontend. The original page layout and styles are retained.

## Backend status

The local sample data, simulated service delays, in-memory registration store, and hardcoded client-side
login have been removed. The site is **not connected to Supabase**. This repository currently has no Cloudflare
Pages Functions, Wrangler configuration, Hyperdrive bindings, or approved route contract. Until those
are supplied, API calls fail with an explicit backend-not-configured error; the frontend has no local
success fallback.

The service layer in `js/services.js` expects a server-injected `window.DIQ_API_ROUTES` object with
these route keys. The route paths and request/response contracts must be agreed with and implemented
by Cloudflare Pages Functions before the website can work against real data:

- Public: `publicSettings`, `activeActivities`
- Student: `participantRegistration`, `teamRegistration`, `participantStatus`, `feeQuote`,
  `paymentSubmission`
- Admin session: `adminLogin`, `adminSession`, `adminLogout`
- Admin data: `adminOverview`, `adminRegistrations`, `adminRegistration`,
  `adminRegistrationUpdate`, `adminRegistrationCancel`, `adminPayments`,
  `adminPaymentVerify`, `adminPaymentReject`, `adminSettingsUpdate`, `adminCsvExport`

These are client service operation keys, not claims that HTTP endpoints already exist. The Functions
must validate requests, use the approved database functions through restricted roles and Hyperdrive,
set secure server-side sessions, and never send database credentials or HMAC secrets to this frontend.
Admin sessions should use HttpOnly, Secure, SameSite cookies with appropriate CSRF/origin protections.

## Configuration

`.env.example` contains placeholder names only. Configure secrets in Cloudflare Pages, not in browser
scripts. Set separate Hyperdrive bindings for `app_server` student/public work and `app_admin` admin
work. Do not use a service-role key or a browser Supabase client to access the private database.

No migrations were run, no database objects or Auth users were created, no secrets were provisioned,
and the site was not deployed.
