;; BankDAO Governance Voting Contract
;; Manages democratic governance and voting for the cooperative bank

;; Constants
(define-constant ERR-NOT-AUTHORIZED (err u2001))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u2002))
(define-constant ERR-INVALID-VOTING-PERIOD (err u2003))
(define-constant ERR-PROPOSAL-EXPIRED (err u2004))
(define-constant ERR-ALREADY-VOTED (err u2005))
(define-constant ERR-INSUFFICIENT-VOTING-POWER (err u2006))
(define-constant ERR-PROPOSAL-NOT-ACTIVE (err u2007))
(define-constant ERR-PROPOSAL-NOT-PASSED (err u2008))
(define-constant ERR-ALREADY-EXECUTED (err u2009))
(define-constant ERR-INVALID-THRESHOLD (err u2010))
(define-constant ERR-NOT-MEMBER (err u2011))
(define-constant ERR-INVALID-PROPOSAL-TYPE (err u2012))

;; Contract deployer (bank founder)
(define-constant CONTRACT-DEPLOYER tx-sender)

;; Proposal status constants
(define-constant PROPOSAL-STATUS-ACTIVE u0)
(define-constant PROPOSAL-STATUS-PASSED u1)
(define-constant PROPOSAL-STATUS-FAILED u2)
(define-constant PROPOSAL-STATUS-EXECUTED u3)
(define-constant PROPOSAL-STATUS-CANCELLED u4)

;; Vote constants
(define-constant VOTE-YES u1)
(define-constant VOTE-NO u2)
(define-constant VOTE-ABSTAIN u3)

;; Proposal type constants
(define-constant PROPOSAL-TYPE-INTEREST-RATE u1)
(define-constant PROPOSAL-TYPE-LOAN-LIMIT u2)
(define-constant PROPOSAL-TYPE-MEMBER-ADMISSION u3)
(define-constant PROPOSAL-TYPE-POLICY-CHANGE u4)
(define-constant PROPOSAL-TYPE-BUDGET-ALLOCATION u5)
(define-constant PROPOSAL-TYPE-EMERGENCY-ACTION u6)

;; Governance parameters
(define-data-var quorum-threshold uint u3000) ;; 30% of members must vote (3000/10000)
(define-data-var approval-threshold uint u5100) ;; 51% approval required (5100/10000)
(define-data-var minimum-voting-power uint u1) ;; Minimum shares to create proposal
(define-data-var default-voting-period uint u1440) ;; 10 days in blocks
(define-data-var proposal-counter uint u0)
(define-data-var total-voting-power uint u0)

;; Member governance token (separate from bank shares for governance)
(define-fungible-token governance-token)

;; Data structures
(define-map proposals uint {
  proposer: principal,
  title: (string-utf8 200),
  description: (string-utf8 1000),
  proposal-type: uint,
  target-value: uint,
  status: uint,
  votes-for: uint,
  votes-against: uint,
  votes-abstain: uint,
  created-at: uint,
  voting-ends-at: uint,
  executed-at: (optional uint),
  execution-data: (optional (string-utf8 500))
})

(define-map proposal-votes {proposal-id: uint, voter: principal} {
  vote: uint,
  voting-power: uint,
  voted-at: uint,
  comment: (optional (string-utf8 200))
})

(define-map member-voting-power principal uint)
(define-map member-governance-history principal (list 50 uint)) ;; List of proposal IDs voted on
(define-map proposal-supporters uint (list 100 principal))
(define-map proposal-execution-queue uint {
  execution-block: uint,
  execution-priority: uint
})

(define-map governance-delegates principal principal) ;; member -> delegate
(define-map delegate-power principal uint) ;; total delegated power
(define-map committee-members (string-utf8 50) (list 10 principal))

;; Read-only functions
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-proposal-vote (proposal-id uint) (voter principal))
  (map-get? proposal-votes {proposal-id: proposal-id, voter: voter})
)

(define-read-only (get-member-voting-power (member principal))
  (+ (default-to u0 (map-get? member-voting-power member))
     (default-to u0 (map-get? delegate-power member))
  )
)

(define-read-only (get-governance-delegate (member principal))
  (map-get? governance-delegates member)
)

(define-read-only (get-proposal-supporters (proposal-id uint))
  (default-to (list) (map-get? proposal-supporters proposal-id))
)

(define-read-only (get-member-voting-history (member principal))
  (default-to (list) (map-get? member-governance-history member))
)

(define-read-only (get-governance-stats)
  {
    total-proposals: (var-get proposal-counter),
    total-voting-power: (var-get total-voting-power),
    quorum-threshold: (var-get quorum-threshold),
    approval-threshold: (var-get approval-threshold),
    active-proposals: (count-active-proposals)
  }
)

(define-read-only (count-active-proposals)
  ;; Simplified count - in a real implementation, this would iterate through proposals
  u0 ;; Placeholder
)

(define-read-only (calculate-quorum-met (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal-data 
      (let (
        (total-votes (+ (+ (get votes-for proposal-data) (get votes-against proposal-data)) (get votes-abstain proposal-data)))
        (required-quorum (/ (* (var-get total-voting-power) (var-get quorum-threshold)) u10000))
      )
        (>= total-votes required-quorum)
      )
    false
  )
)

(define-read-only (calculate-proposal-passed (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal-data 
      (let (
        (total-decisive-votes (+ (get votes-for proposal-data) (get votes-against proposal-data)))
        (required-approval (/ (* total-decisive-votes (var-get approval-threshold)) u10000))
      )
        (and (calculate-quorum-met proposal-id)
             (>= (get votes-for proposal-data) required-approval))
      )
    false
  )
)

;; Private functions
(define-private (is-member-authorized (member principal))
  (> (get-member-voting-power member) u0)
)

(define-private (is-proposal-active (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal-data 
      (and (is-eq (get status proposal-data) PROPOSAL-STATUS-ACTIVE)
           (<= stacks-block-height (get voting-ends-at proposal-data)))
    false
  )
)

(define-private (add-to-member-history (member principal) (proposal-id uint))
  (let (
    (current-history (get-member-voting-history member))
    (new-history (unwrap! (as-max-len? (append current-history proposal-id) u50) (err u999)))
  )
    (map-set member-governance-history member new-history)
    (ok true)
  )
)

(define-private (add-proposal-supporter (proposal-id uint) (supporter principal))
  (let (
    (current-supporters (get-proposal-supporters proposal-id))
    (new-supporters (unwrap! (as-max-len? (append current-supporters supporter) u100) (err u999)))
  )
    (map-set proposal-supporters proposal-id new-supporters)
    (ok true)
  )
)

;; Governance token management
(define-public (mint-governance-tokens (recipient principal) (amount uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-DEPLOYER) ERR-NOT-AUTHORIZED)
    (try! (ft-mint? governance-token amount recipient))
    (map-set member-voting-power recipient 
      (+ (default-to u0 (map-get? member-voting-power recipient)) amount))
    (var-set total-voting-power (+ (var-get total-voting-power) amount))
    (ok true)
  )
)

(define-public (delegate-voting-power (delegate principal))
  (let (
    (member-power (default-to u0 (map-get? member-voting-power tx-sender)))
    (current-delegate (map-get? governance-delegates tx-sender))
  )
    (asserts! (> member-power u0) ERR-INSUFFICIENT-VOTING-POWER)
    (asserts! (not (is-eq tx-sender delegate)) ERR-NOT-AUTHORIZED)
    
    ;; Remove existing delegation if any
    (match current-delegate
      existing-delegate 
        (map-set delegate-power existing-delegate 
          (- (default-to u0 (map-get? delegate-power existing-delegate)) member-power))
      true
    )
    
    ;; Set new delegation
    (map-set governance-delegates tx-sender delegate)
    (map-set delegate-power delegate 
      (+ (default-to u0 (map-get? delegate-power delegate)) member-power))
    
    (ok true)
  )
)

(define-public (revoke-delegation)
  (match (map-get? governance-delegates tx-sender)
    delegate 
      (let (
        (member-power (default-to u0 (map-get? member-voting-power tx-sender)))
      )
        (map-set delegate-power delegate 
          (- (default-to u0 (map-get? delegate-power delegate)) member-power))
        (map-delete governance-delegates tx-sender)
        (ok true)
      )
    ERR-NOT-AUTHORIZED
  )
)

;; Proposal management
(define-public (submit-proposal 
  (title (string-utf8 200))
  (description (string-utf8 1000))
  (proposal-type uint)
  (target-value uint)
  (voting-period uint)
)
  (let (
    (proposal-id (+ (var-get proposal-counter) u1))
    (voting-ends-at (+ stacks-block-height voting-period))
    (proposer-power (get-member-voting-power tx-sender))
  )
    (asserts! (>= proposer-power (var-get minimum-voting-power)) ERR-INSUFFICIENT-VOTING-POWER)
    (asserts! (> voting-period u0) ERR-INVALID-VOTING-PERIOD)
    (asserts! (<= voting-period u10080) ERR-INVALID-VOTING-PERIOD) ;; Max 70 days
    (asserts! (<= proposal-type PROPOSAL-TYPE-EMERGENCY-ACTION) ERR-INVALID-PROPOSAL-TYPE)
    
    ;; Create proposal
    (map-set proposals proposal-id {
      proposer: tx-sender,
      title: title,
      description: description,
      proposal-type: proposal-type,
      target-value: target-value,
      status: PROPOSAL-STATUS-ACTIVE,
      votes-for: u0,
      votes-against: u0,
      votes-abstain: u0,
      created-at: stacks-block-height,
      voting-ends-at: voting-ends-at,
      executed-at: none,
      execution-data: none
    })
    
    ;; Add proposer as initial supporter
    (try! (add-proposal-supporter proposal-id tx-sender))
    
    ;; Update counter
    (var-set proposal-counter proposal-id)
    
    (ok proposal-id)
  )
)

(define-public (vote-on-proposal (proposal-id uint) (vote uint) (comment (optional (string-utf8 200))))
  (let (
    (voter-power (get-member-voting-power tx-sender))
    (proposal-data (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
  )
    (asserts! (is-proposal-active proposal-id) ERR-PROPOSAL-NOT-ACTIVE)
    (asserts! (> voter-power u0) ERR-INSUFFICIENT-VOTING-POWER)
    (asserts! (is-none (map-get? proposal-votes {proposal-id: proposal-id, voter: tx-sender})) ERR-ALREADY-VOTED)
    (asserts! (or (is-eq vote VOTE-YES) (is-eq vote VOTE-NO) (is-eq vote VOTE-ABSTAIN)) ERR-NOT-AUTHORIZED)
    
    ;; Record vote
    (map-set proposal-votes {proposal-id: proposal-id, voter: tx-sender} {
      vote: vote,
      voting-power: voter-power,
      voted-at: stacks-block-height,
      comment: comment
    })
    
    ;; Update proposal vote counts
    (map-set proposals proposal-id
      (merge proposal-data {
        votes-for: (if (is-eq vote VOTE-YES) (+ (get votes-for proposal-data) voter-power) (get votes-for proposal-data)),
        votes-against: (if (is-eq vote VOTE-NO) (+ (get votes-against proposal-data) voter-power) (get votes-against proposal-data)),
        votes-abstain: (if (is-eq vote VOTE-ABSTAIN) (+ (get votes-abstain proposal-data) voter-power) (get votes-abstain proposal-data))
      })
    )
    
    ;; Add to member voting history
    (try! (add-to-member-history tx-sender proposal-id))
    
    (ok true)
  )
)

(define-public (finalize-proposal (proposal-id uint))
  (let (
    (proposal-data (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
  )
    (asserts! (is-eq (get status proposal-data) PROPOSAL-STATUS-ACTIVE) ERR-PROPOSAL-NOT-ACTIVE)
    (asserts! (> stacks-block-height (get voting-ends-at proposal-data)) ERR-PROPOSAL-NOT-ACTIVE)
    
    ;; Determine outcome
    (let (
      (passed (calculate-proposal-passed proposal-id))
      (new-status (if passed PROPOSAL-STATUS-PASSED PROPOSAL-STATUS-FAILED))
    )
      (map-set proposals proposal-id
        (merge proposal-data {
          status: new-status
        })
      )
      
      ;; Queue for execution if passed
      (if passed
        (map-set proposal-execution-queue proposal-id {
          execution-block: (+ stacks-block-height u144), ;; 1 day delay
          execution-priority: (get proposal-type proposal-data)
        })
        true
      )
      
      (ok passed)
    )
  )
)

(define-public (execute-proposal (proposal-id uint))
  (let (
    (proposal-data (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
    (execution-info (unwrap! (map-get? proposal-execution-queue proposal-id) ERR-PROPOSAL-NOT-PASSED))
  )
    (asserts! (is-eq (get status proposal-data) PROPOSAL-STATUS-PASSED) ERR-PROPOSAL-NOT-PASSED)
    (asserts! (>= stacks-block-height (get execution-block execution-info)) ERR-PROPOSAL-NOT-ACTIVE)
    (asserts! (is-none (get executed-at proposal-data)) ERR-ALREADY-EXECUTED)
    
    ;; Execute based on proposal type
    (let (
      (proposal-type (get proposal-type proposal-data))
      (target-value (get target-value proposal-data))
    )
      (if (is-eq proposal-type PROPOSAL-TYPE-INTEREST-RATE)
        (unwrap! (execute-interest-rate-change target-value) (err u997))
        (if (is-eq proposal-type PROPOSAL-TYPE-LOAN-LIMIT)
          (unwrap! (execute-loan-limit-change target-value) (err u997))
          (if (is-eq proposal-type PROPOSAL-TYPE-POLICY-CHANGE)
            (unwrap! (execute-policy-change proposal-id target-value) (err u997))
            false ;; Other types not implemented
          )
        )
      )
    )
    
    ;; Mark as executed
    (map-set proposals proposal-id
      (merge proposal-data {
        status: PROPOSAL-STATUS-EXECUTED,
        executed-at: (some stacks-block-height)
      })
    )
    
    ;; Remove from execution queue
    (map-delete proposal-execution-queue proposal-id)
    
    (ok true)
  )
)

;; Proposal execution functions (simplified examples)
(define-private (execute-interest-rate-change (new-rate uint))
  (begin
    ;; In a real implementation, this would call the bank contract
    ;; For now, just validate the rate
    (asserts! (<= new-rate u2000) ERR-INVALID-THRESHOLD) ;; Max 20%
    (ok true)
  )
)

(define-private (execute-loan-limit-change (new-limit uint))
  (begin
    ;; In a real implementation, this would call the bank contract
    ;; For now, just validate the limit
    (asserts! (> new-limit u0) ERR-INVALID-THRESHOLD)
    (ok true)
  )
)

(define-private (execute-policy-change (proposal-id uint) (policy-value uint))
  (begin
    ;; Generic policy change execution
    (ok true)
  )
)

;; Committee management
(define-public (create-committee (committee-name (string-utf8 50)) (initial-members (list 10 principal)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-DEPLOYER) ERR-NOT-AUTHORIZED)
    (asserts! (> (len initial-members) u0) ERR-NOT-AUTHORIZED)
    
    (map-set committee-members committee-name initial-members)
    (ok true)
  )
)

(define-public (add-committee-member (committee-name (string-utf8 50)) (new-member principal))
  (let (
    (current-members (unwrap! (map-get? committee-members committee-name) ERR-PROPOSAL-NOT-FOUND))
    (updated-members (unwrap! (as-max-len? (append current-members new-member) u10) ERR-INVALID-THRESHOLD))
  )
    (asserts! (is-eq tx-sender CONTRACT-DEPLOYER) ERR-NOT-AUTHORIZED)
    
    (map-set committee-members committee-name updated-members)
    (ok true)
  )
)

;; Emergency governance functions
(define-public (emergency-pause-governance)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-DEPLOYER) ERR-NOT-AUTHORIZED)
    ;; In a real implementation, this would pause all governance functions
    (ok true)
  )
)

(define-public (update-governance-parameters 
  (new-quorum-threshold uint)
  (new-approval-threshold uint)
  (new-minimum-voting-power uint)
)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-DEPLOYER) ERR-NOT-AUTHORIZED)
    (asserts! (<= new-quorum-threshold u10000) ERR-INVALID-THRESHOLD)
    (asserts! (<= new-approval-threshold u10000) ERR-INVALID-THRESHOLD)
    (asserts! (>= new-approval-threshold u5000) ERR-INVALID-THRESHOLD) ;; Min 50%
    
    (var-set quorum-threshold new-quorum-threshold)
    (var-set approval-threshold new-approval-threshold)
    (var-set minimum-voting-power new-minimum-voting-power)
    
    (ok true)
  )
)

;; Member reputation and participation tracking
(define-public (calculate-member-participation (member principal))
  (let (
    (voting-history (get-member-voting-history member))
    (total-proposals (var-get proposal-counter))
    (participation-rate (if (> total-proposals u0)
                         (/ (* (len voting-history) u10000) total-proposals)
                         u0))
  )
    (ok participation-rate) ;; Returns participation rate as basis points
  )
)

;; Governance reporting
(define-read-only (get-committee-members (committee-name (string-utf8 50)))
  (map-get? committee-members committee-name)
)

(define-read-only (get-recent-proposals (count uint))
  ;; Simplified - would return last N proposals in a real implementation
  (ok (list))
)

;; title: governance-voting
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

