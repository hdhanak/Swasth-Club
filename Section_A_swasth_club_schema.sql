/* ============================================================
   SWASTH CLUB - COMPLETE POSTGRESQL DATABASE SCHEMA
   Designed with:
   - Proper normalization
   - Business rule enforcement
   - Coverage calculation safety
   - Atomic referral handling
   - Same-month claim validation support
   ============================================================ */


/* =========================
   ENUM TYPES (LOOKUPS)
   ========================= */

-- Fixed plan types
CREATE TYPE plan_type_enum AS ENUM 
('essential','advance','prime','platinum','family');

-- Membership status (no cancellation allowed)
CREATE TYPE membership_status_enum AS ENUM
('active','expired');

-- Claim lifecycle
CREATE TYPE claim_status_enum AS ENUM
('pending','approved','rejected','auto_rejected');

-- Payment categories
CREATE TYPE payment_type_enum AS ENUM
('membership','topup','claim_payout');

-- Family member gender
CREATE TYPE gender_enum AS ENUM
('male','female','other');



/* =========================
   USERS TABLE
   Reason:
   Stores primary member info
   ========================= */

CREATE TABLE users (
    id BIGSERIAL PRIMARY KEY,
    full_name TEXT NOT NULL,
    email TEXT UNIQUE NOT NULL,
    phone TEXT UNIQUE NOT NULL,
    created_at TIMESTAMPTZ DEFAULT now()
);



/* =========================
   PLANS TABLE
   Reason:
   Master plan configuration.
   Usable coverage = stated_coverage * 0.95
   (calculated dynamically to avoid inconsistency)
   ========================= */

CREATE TABLE plans (
    id SERIAL PRIMARY KEY,
    name plan_type_enum UNIQUE NOT NULL,
    price NUMERIC(10,2) NOT NULL CHECK (price > 0),
    stated_coverage NUMERIC(12,2) NOT NULL CHECK (stated_coverage > 0),
    max_family_members INT DEFAULT 0 CHECK (max_family_members <= 4),
    created_at TIMESTAMPTZ DEFAULT now()
);



/* =========================
   REFERRALS TABLE
   Reason:
   One-time referral usage.
   UNIQUE used_by ensures single redemption.
   ========================= */

CREATE TABLE referrals (
    id BIGSERIAL PRIMARY KEY,
    code TEXT UNIQUE NOT NULL,
    created_by BIGINT NOT NULL,
    used_by BIGINT UNIQUE,
    used_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ DEFAULT now(),
    FOREIGN KEY (created_by) REFERENCES users(id),
    FOREIGN KEY (used_by) REFERENCES users(id)
);



/* =========================
   MEMBERSHIPS TABLE
   Reason:
   Stores active membership data.
   Cancellation not allowed → no cancel column.
   ========================= */

CREATE TABLE memberships (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    plan_id INT NOT NULL,
    referral_id BIGINT UNIQUE,
    start_date DATE NOT NULL,
    expiry_date DATE NOT NULL,
    status membership_status_enum DEFAULT 'active',
    created_at TIMESTAMPTZ DEFAULT now(),

    CHECK (expiry_date > start_date),

    FOREIGN KEY (user_id) REFERENCES users(id),
    FOREIGN KEY (plan_id) REFERENCES plans(id),
    FOREIGN KEY (referral_id) REFERENCES referrals(id)
);



/* =========================
   FAMILY MEMBERS TABLE
   Reason:
   Only for family plan users.
   Limit enforced via plan.max_family_members.
   ========================= */

CREATE TABLE family_members (
    id BIGSERIAL PRIMARY KEY,
    membership_id BIGINT NOT NULL,
    name TEXT NOT NULL,
    age INT CHECK (age > 0),
    gender gender_enum NOT NULL,
    created_at TIMESTAMPTZ DEFAULT now(),

    FOREIGN KEY (membership_id) 
    REFERENCES memberships(id) 
    ON DELETE CASCADE
);



/* =========================
   TOPUPS TABLE
   Reason:
   Adds coverage without extending expiry.
   Coverage calculated dynamically.
   ========================= */

CREATE TABLE topups (
    id BIGSERIAL PRIMARY KEY,
    membership_id BIGINT NOT NULL,
    added_coverage NUMERIC(12,2) NOT NULL CHECK (added_coverage > 0),
    created_at TIMESTAMPTZ DEFAULT now(),

    FOREIGN KEY (membership_id) REFERENCES memberships(id)
);



/* =========================
   CLAIMS TABLE
   Reason:
   Stores medicine claims.
   Same-month validation handled via IST comparison.
   ========================= */

CREATE TABLE claims (
    id BIGSERIAL PRIMARY KEY,
    membership_id BIGINT NOT NULL,
    purchase_date DATE NOT NULL,
    submitted_at TIMESTAMPTZ DEFAULT now(),
    amount NUMERIC(12,2) NOT NULL CHECK (amount > 0),
    status claim_status_enum DEFAULT 'pending',

    -- Mandatory prescription details
    doctor_name TEXT NOT NULL,
    clinic_name TEXT NOT NULL,
    member_name TEXT NOT NULL,
    gst_bill_no TEXT NOT NULL,

    created_at TIMESTAMPTZ DEFAULT now(),

    FOREIGN KEY (membership_id) REFERENCES memberships(id)
);



/* =========================
   PAYMENTS TABLE
   Reason:
   Tracks all money transactions:
   membership payment, topup, reimbursement payout
   ========================= */

CREATE TABLE payments (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    membership_id BIGINT,
    amount NUMERIC(12,2) NOT NULL CHECK (amount > 0),
    payment_type payment_type_enum NOT NULL,
    payment_date TIMESTAMPTZ DEFAULT now(),

    FOREIGN KEY (user_id) REFERENCES users(id),
    FOREIGN KEY (membership_id) REFERENCES memberships(id)
);



/* =========================
   INDEXES (PERFORMANCE)
   ========================= */

-- Active membership lookup
CREATE INDEX idx_memberships_user_status
ON memberships(user_id, status);

-- Claim summary queries
CREATE INDEX idx_claims_membership_status
ON claims(membership_id, status);

-- Same-month validation & purchase search
CREATE INDEX idx_claims_membership_purchase
ON claims(membership_id, purchase_date);

-- Coverage calculation from topups
CREATE INDEX idx_topups_membership
ON topups(membership_id);

-- Referral redemption
CREATE INDEX idx_referrals_code
ON referrals(code);

-- Payment lookup
CREATE INDEX idx_payments_membership
ON payments(membership_id);

-- Family members retrieval
CREATE INDEX idx_family_members_membership
ON family_members(membership_id);





==============================
Question 2 — Tricky Design Decisions
==============================

(a) Coverage Tracking

Design Choice:

I will calculate remaining coverage dynamically instead of storing a
coverage_remaining column.

Consistency:
Storing remaining coverage introduces risk of data inconsistency if updates fail or transactions roll back. Dynamic calculation ensures a single source of truth.

Race Conditions:
If two claims are submitted simultaneously, stored coverage can become incorrect. Dynamic calculation inside a transaction with proper locking prevents overspending.

Performance vs Accuracy:
Dynamic calculation is slightly slower but much safer. Performance can be improved using indexes, materialized views, or caching if needed.

Scalability:
Financial systems should prioritize accuracy over write-speed optimization.


(b) Same-Month Validation (Timezone Handling)

Design Choice:
purchase_date → DATE
submitted_at → TIMESTAMPTZ

Validation Logic:
date_trunc('month', submitted_at AT TIME ZONE 'Asia/Kolkata')
=
date_trunc('month', purchase_date::timestamp)

Reason:
Server runs in UTC but users are in IST. Converting to Asia/Kolkata timezone
ensures correct same-month validation and prevents false rejection near
midnight submissions.


(c) Referral Code Atomicity

Design Choice:
Use atomic UPDATE inside a transaction.

SQL Strategy:

BEGIN;

UPDATE referrals
SET used_by = $user_id,
    used_at = now()
WHERE code = $code
AND used_by IS NULL;

COMMIT;

Reason:
Only one transaction can update the row successfully. If two users try the
same referral code, the first succeeds and the second updates 0 rows and
receives "Referral already used". This prevents race conditions.
