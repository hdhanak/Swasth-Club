====================================================
SECTION C — SYSTEM ARCHITECTURE & LOGIC
====================================================


----------------------------------------------------
Question 5(g) Claim Submission Flow — Validation Sequence
----------------------------------------------------

Step-by-step validation order:

1. Authentication Check
   - Verify user token/session.
   - Prevent unauthorized claim submission.

2. Active Membership Check
   - Membership must exist and be active.
   - Expired members cannot submit claims.

3. File Validation
   - Check prescription and GST bill uploaded.
   - Validate file type and size early to avoid DB work.

4. Required Prescription Fields
   - doctor_name
   - clinic_name
   - member_name
   - GST bill number
   - Prevent incomplete medical records.

5. Same Month Validation
   - purchase_date must match submitted month (IST timezone).
   - Late claims auto rejected.

6. Coverage Validation
   - Calculate remaining coverage dynamically.
   - Claim amount must be within remaining limit.

7. Duplicate GST Bill Check
   - Prevent fraud or duplicate reimbursement.

Why order matters:
- Cheap validations first (auth, files).
- Expensive DB checks later (coverage calculation).
- Reduces DB load and improves performance.


----------------------------------------------------
Question 5(h) Transaction Boundary
----------------------------------------------------

Atomic Operations:

- Coverage validation
- Claim insert
- Claim status assignment
- Payment/reimbursement tracking (if applicable)

Transaction Flow:

BEGIN TRANSACTION
→ verify remaining coverage
→ insert claim record
→ update claim state
COMMIT

File Upload Handling:

Case:
File upload success but DB insert fails.

Solution:
- Upload file to temporary storage first.
- Insert DB record inside transaction.
- If DB fails → delete uploaded file.
- Or mark file as orphan and run cleanup job.

Reason (Production Design):
- Prevents file storage inconsistency.
- Maintains data integrity.


----------------------------------------------------
Question 5(i) Concurrency Handling
----------------------------------------------------

Problem:
Two claims submitted simultaneously.
Together they exceed coverage.

Solution:
Lock membership row before coverage calculation.

Pseudocode:

BEGIN;

SELECT id
FROM memberships
WHERE id = $membership_id
FOR UPDATE;

-- Calculate remaining coverage
SELECT
(plan.stated_coverage*0.95)
+ COALESCE(SUM(t.added_coverage),0)
- COALESCE(SUM(c.amount),0)
AS remaining
FROM memberships m
JOIN plans p ON p.id=m.plan_id
LEFT JOIN topups t ON t.membership_id=m.id
LEFT JOIN claims c 
ON c.membership_id=m.id 
AND c.status='approved'
WHERE m.id=$membership_id;

IF remaining < claim_amount
THEN ROLLBACK;

INSERT INTO claims(...);

COMMIT;

Reason:
FOR UPDATE locks row.
Second transaction waits.
Prevents double approval.


----------------------------------------------------
Question 6(j) API Endpoint Definition
----------------------------------------------------

POST /api/v1/claims

Headers:
Authorization: Bearer <token>
Content-Type: multipart/form-data

Request Body:
{
  purchase_date: "2026-01-15",
  amount: 1200,
  doctor_name: "Dr. Mehta",
  clinic_name: "City Clinic",
  member_name: "Rahul Shah",
  gst_bill_no: "GST1234",
  prescription_file: file,
  bill_file: file
}


----------------------------------------------------
Question 6(k) Error Responses
----------------------------------------------------

400 Bad Request
- Missing fields
- Invalid purchase date
- Invalid claim amount

401 Unauthorized
- Missing or invalid token

403 Forbidden
- Membership expired
- Coverage exceeded

404 Not Found
- Membership not found

409 Conflict
- Duplicate GST bill

413 Payload Too Large
- File size too big

415 Unsupported Media Type
- Invalid file format

422 Unprocessable Entity
- Same month validation failed

500 Internal Server Error
- Database failure
- Unexpected server error

Error Structure:
{
  "error": true,
  "message": "Coverage limit exceeded",
  "code": "COVERAGE_LIMIT"
}


----------------------------------------------------
Question 6(l) Middleware / Validation Layer (Node.js Style)
----------------------------------------------------

const schema = Joi.object({
  purchase_date: Joi.date().required(),
  amount: Joi.number().positive().required(),
  doctor_name: Joi.string().required(),
  clinic_name: Joi.string().required(),
  member_name: Joi.string().required(),
  gst_bill_no: Joi.string().required()
});

async function validateClaim(req,res,next){

  const {error} = schema.validate(req.body);
  if(error)
    return res.status(400).json({message:error.message});

  const allowedTypes=["application/pdf","image/jpeg","image/png"];

  if(!allowedTypes.includes(req.files.bill.mimetype))
    return res.status(415).json({message:"Invalid file type"});

  if(req.files.bill.size>5*1024*1024)
    return res.status(413).json({message:"File too large"});

  const membership = await getMembership(req.user.id);

  if(!membership || membership.status!=='active')
    return res.status(403).json({message:"Membership inactive"});

  if(!sameMonthIST(req.body.purchase_date))
    return res.status(422).json({message:"Late claim"});

  next();
}
