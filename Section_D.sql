====================================================
SECTION D — NODE.JS DEEP DIVE
====================================================


----------------------------------------------------
Question 7(a) Service Layer Design
----------------------------------------------------

Problem:
Single 200-line function doing everything:
DB queries + business rules + file upload + notifications.

Solution:
Use Clean Architecture Layers.

Layers:

1. Controller Layer
   - Handles HTTP request/response.
   - Calls service layer.
   - No business logic.

2. Service Layer
   - Core business logic.
   - Validations.
   - Transaction handling.
   - Calls repository + external services.

3. Repository Layer
   - Only database queries.
   - No business rules.

4. Storage Service
   - File upload to S3.

5. Notification Service
   - Emits events for email/WhatsApp.

Error Flow:
Repository → throws DB error
Service → converts to business error
Controller → sends HTTP response

Pseudocode Structure:

// Controller
async function submitClaimController(req,res){
  try{
    const result = await claimService.submitClaim(
      req.user.id,
      req.body,
      req.files
    );
    res.json(result);
  }catch(err){
    handleHttpError(res,err);
  }
}

// Service
async function submitClaim(userId,data,files){
  await validateClaim(data);

  const membership = 
    await membershipRepo.getActiveMembership(userId);

  const urls = await storageService.uploadFiles(files);

  return await claimRepo.createClaim({
    ...data,
    membershipId:membership.id,
    files:urls
  });
}

// Repository
async function createClaim(payload){
  return db.claims.insert(payload);
}


----------------------------------------------------
Question 7(b) Event Driven Notifications
----------------------------------------------------

Problem:
Email + WhatsApp + dashboard run synchronously.
If WhatsApp fails → approval fails.

Solution:
Event Driven Design using Queue/EventEmitter.

Approval Flow:

async function approveClaim(claimId){
  await claimRepo.updateStatus(claimId,'approved');

  eventBus.emit('claim.approved',{
    claimId
  });
}

Listeners:

eventBus.on('claim.approved', async(data)=>{
  try{
    await emailService.send(data);
  }catch(e){
    retryQueue.add('email',data);
  }
});

eventBus.on('claim.approved', async(data)=>{
  try{
    await whatsappService.send(data);
  }catch(e){
    retryQueue.add('whatsapp',data);
  }
});

eventBus.on('claim.approved', async(data)=>{
  dashboardService.update(data);
});

Retry Worker:

while(true){
  const job = await retryQueue.get();
  try{
    await notificationService.send(job);
  }catch(e){
    job.retryCount++;
    if(job.retryCount<5)
      retryQueue.add(job);
  }
}

Reason:
Each handler isolated.
Failure of one notification does not affect others.


----------------------------------------------------
Question 8(a) Bulk Payout Processing
----------------------------------------------------

Problem:
Single loop processing 10,000 members → timeout.

Solution:
Batch + Worker Queue + Controlled Concurrency.

Pipeline:

1. Fetch eligible memberships in batches of 500.

2. Use concurrency pool (e.g., p-limit).

3. Each job runs independently.

Example:

const limit = pLimit(10);

for(const batch of batches){

  await Promise.all(
    batch.map(member =>
      limit(()=>processMember(member))
    )
  );
}

async function processMember(member){
  try{
    const total =
      await claimRepo.totalApproved(member.id);

    await payoutService.generateFile(member,total);

    await membershipRepo.markPaid(member.id);

    await progressRepo.markDone(member.id);

  }catch(err){
    await progressRepo.markFailed(member.id,err);
  }
}

Progress Tracking:
- status table
- resume from last processed ID

Reason:
Parallel processing without DB overload.
Failure of one member does not stop others.


----------------------------------------------------
Question 8(b) Race Condition Scenario
----------------------------------------------------

Race Condition:

Two approval requests run simultaneously:

Request A reads coverageRemaining = 5000
Request B reads coverageRemaining = 5000

Both approve claims of 4000.

Result:
coverageRemaining becomes negative
system over-approves claims.

Problem:
Read → Modify → Write without locking.


Correct Solution (Database Transaction + Row Lock):

BEGIN;

SELECT *
FROM memberships
WHERE id = $membershipId
FOR UPDATE;

-- calculate remaining coverage again

IF remaining >= claim.amount THEN

UPDATE memberships
SET coverage_remaining =
coverage_remaining - claim.amount
WHERE id = $membershipId;

UPDATE claims
SET status='approved'
WHERE id = $claimId;

COMMIT;

ELSE
ROLLBACK;
END IF;

Reason:
FOR UPDATE locks row.
Second request waits until first completes.
Prevents incorrect concurrent updates.

====================================================
END OF SECTION D
====================================================
