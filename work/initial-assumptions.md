# Initial Work File & Assumptions (Task 02 — Build Application API)

> **Project:** Simulated Recruitment Portal — Build Application API (Curriculum V2 / Task 02)  
> **Source Inputs Audited:** `data/original/practice-data.csv`, `data/original/data-dictionary.csv`, `data/original/mock-input.json`

## 1. Input Inventory
- **Records:** 24 synthetic application records (`APPLICATION-0001` through `APPLICATION-0024`).
- **Fields (5):** `application_id`, `role`, `status`, `submitted_date`, `reviewer_role`.
- **Distributions:**
  - `role`: `owner` (10), `agent` (8), `requester` (6)
  - `status`: `pending` (10), `open` (9), `closed` (5)
  - `reviewer_role`: `recruiter` (15), `viewer` (9)
  - `submitted_date`: placeholder strings (`Submitted Date 1`..`Submitted Date 5`)

## 2. Recorded Assumptions & API Design Decisions
1. **Synthetic Data Only:** No real PII, passwords, API keys, or production databases are used.
2. **Preserve Original Input Unmodified:** The API loads `data/original/practice-data.csv` into an **in-memory store** at startup so `POST` / `PATCH` calls never mutate the original practice CSV.
3. **Preserve Identifiers as Text:** `application_id` must match `^(APPLICATION|SYNTH)-[0-9]{4}$` and is never cast to an integer. Duplicate IDs return `409 Conflict`.
4. **No Silent Replacement:** Missing/empty fields in `POST /api/applications` return `400 Bad Request` with explicit error details. Placeholder `submitted_date` values from `practice-data.csv` are preserved verbatim with `submitted_date_is_iso: false` and a `validation_warning`.
5. **Status Endpoint RBAC Rules:**
   - `viewer` has strictly read-only permissions (`403 Forbidden` on any status change).
   - `closed -> pending` is globally prohibited (`403 Forbidden`).
   - `open -> pending` (hold) and `closed -> open` (owner-only reopen) require a non-empty audit `reason` (`400 Bad Request` if omitted).
   - Every accepted status update appends a timestamped entry to `status_history`.
6. **Zero External Dependencies:** Built using native Windows PowerShell 5.1 (`System.Net.HttpListener`) so any reviewer on Windows can start and test the API directly without installing Node/Python packages.
