            ====================================================
                         SECTION B — SQL & QUERY DESIGN
            ====================================================


----------------------------------------------------
Question 3(a) Monthly Claims Dashboard
----------------------------------------------------

Meaning:
Admin wants monthly statistics for current year.
Even months with zero claims must appear.

Query:

WITH months AS (
    SELECT generate_series(
        date_trunc('year', CURRENT_DATE),
        date_trunc('year', CURRENT_DATE) + INTERVAL '11 months',
        INTERVAL '1 month'
    ) AS month_start
)
SELECT 
    to_char(m.month_start, 'YYYY-MM') AS month,
    COUNT(c.id) AS total_claims,
    COUNT(*) FILTER (WHERE c.status = 'approved') AS approved_claims,
    COUNT(*) FILTER (WHERE c.status IN ('rejected','auto_rejected')) AS rejected_claims,
    COALESCE(SUM(c.amount) FILTER (WHERE c.status='approved'),0) AS total_approved_amount,
    CASE 
        WHEN COUNT(c.id)=0 THEN 0
        ELSE ROUND(
            (COUNT(*) FILTER (WHERE c.status IN ('rejected','auto_rejected')) *100.0)
            / COUNT(c.id),2)
    END AS rejection_rate_percentage
FROM months m
LEFT JOIN claims c 
ON date_trunc('month', c.created_at)=m.month_start
GROUP BY m.month_start
ORDER BY m.month_start;

Reason:
generate_series ensures months with zero claims appear.
FILTER is used for clean counting.


----------------------------------------------------
Question 3(b) Members Approaching Coverage Limit
----------------------------------------------------

Meaning:
Find active members who used more than 80% coverage.

Coverage Formula:
(plan coverage *0.95)+topups−approved claims

Query:

SELECT 
    u.full_name AS member_name,
    p.name AS plan_name,

    ((p.stated_coverage*0.95)
      +COALESCE(t.total_topup,0)) AS total_coverage,

    COALESCE(cl.total_used,0) AS used_coverage,

    ((p.stated_coverage*0.95)
      +COALESCE(t.total_topup,0)
      -COALESCE(cl.total_used,0)) AS remaining_coverage,

    ROUND(
        (COALESCE(cl.total_used,0)*100.0)/
        ((p.stated_coverage*0.95)+COALESCE(t.total_topup,0)),2
    ) AS usage_percentage

FROM memberships m
JOIN users u ON u.id=m.user_id
JOIN plans p ON p.id=m.plan_id

LEFT JOIN (
    SELECT membership_id,SUM(added_coverage) total_topup
    FROM topups
    GROUP BY membership_id
) t ON t.membership_id=m.id

LEFT JOIN (
    SELECT membership_id,SUM(amount) total_used
    FROM claims
    WHERE status='approved'
    GROUP BY membership_id
) cl ON cl.membership_id=m.id

WHERE m.status='active'
AND (COALESCE(cl.total_used,0)*100.0)/
    ((p.stated_coverage*0.95)+COALESCE(t.total_topup,0)) >80

ORDER BY usage_percentage DESC;

Reason:
Coverage calculated dynamically to avoid inconsistency.


----------------------------------------------------
Question 3(c) Fraud Detection Query
----------------------------------------------------

Meaning:
Find GST bills used multiple times across system.

Query:

SELECT 
    gst_bill_no,
    array_agg(c.id) AS claim_ids,
    array_agg(u.full_name) AS member_names,
    array_agg(c.created_at) AS submission_dates
FROM claims c
JOIN memberships m ON m.id=c.membership_id
JOIN users u ON u.id=m.user_id
GROUP BY gst_bill_no
HAVING COUNT(*)>1
ORDER BY COUNT(*) DESC;

Reason:
Grouping by bill number helps detect duplicate usage.


----------------------------------------------------
Question 4(d) Performance Problems
----------------------------------------------------

Likely Issues:

1. Missing index on (status, created_at)
   → Full table scan on 5M rows.

2. OFFSET pagination
   → Database scans many rows before returning result.

3. Sorting large dataset
   → ORDER BY without proper index causes heavy sorting.

4. Unnecessary joins before filtering
   → Joining big tables before filtering increases workload.


----------------------------------------------------
Question 4(e) Optimization Strategy
----------------------------------------------------

Create Indexes:

CREATE INDEX idx_claims_status_created
ON claims(status,created_at DESC);

CREATE INDEX idx_claims_membership
ON claims(membership_id);

CREATE INDEX idx_memberships_user
ON memberships(user_id);

Optimized Query:

SELECT 
    u.full_name,
    c.amount,
    c.status,
    c.created_at
FROM claims c
JOIN memberships m ON m.id=c.membership_id
JOIN users u ON u.id=m.user_id
WHERE c.status='pending'
AND c.created_at>=NOW()-INTERVAL '30 days'
ORDER BY c.created_at DESC
LIMIT 50;


Reason:
Composite index removes full scan and improves sorting.


----------------------------------------------------
Question 4(f) Pagination Problem
----------------------------------------------------

Problem:
LIMIT/OFFSET becomes slow because database scans and skips many rows as OFFSET increases.

Better Approach:
Keyset Pagination (Cursor Based)

Example:

SELECT 
    u.full_name,
    c.amount,
    c.status,
    c.created_at
FROM claims c
JOIN memberships m ON m.id=c.membership_id
JOIN users u ON u.id=m.user_id
WHERE c.status='pending'
AND c.created_at < $last_seen_time
ORDER BY c.created_at DESC
LIMIT 50;

Reason:
Cursor pagination uses index efficiently and scales well for large datasets.

====================================================
END OF ANSWERS
====================================================
