;; Scalpel - Medical Device Design IP Tracker
;; Tracks medical device design iterations from prototype sketches through
;; regulatory approval, with every iteration timestamped and attributed.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-AUTHORIZED          (err u100))
(define-constant ERR-DEVICE-NOT-FOUND        (err u101))
(define-constant ERR-ITERATION-NOT-FOUND     (err u102))
(define-constant ERR-DEVICE-ALREADY-EXISTS   (err u103))
(define-constant ERR-INVALID-STAGE           (err u104))
(define-constant ERR-INVALID-INPUT           (err u105))
(define-constant ERR-NOT-OWNER               (err u106))
(define-constant ERR-DEVICE-LOCKED           (err u107))
(define-constant ERR-COLLABORATOR-EXISTS     (err u108))
(define-constant ERR-COLLABORATOR-NOT-FOUND  (err u109))
(define-constant ERR-APPROVAL-EXISTS         (err u110))

;; Development stages (numeric constants, in order of progression)
;; 0 = CONCEPT
;; 1 = PROTOTYPE
;; 2 = TESTING
;; 3 = CLINICAL-TRIAL
;; 4 = REGULATORY-SUBMISSION
;; 5 = APPROVED
;; 6 = MARKET
(define-constant STAGE-CONCEPT               u0)
(define-constant STAGE-PROTOTYPE             u1)
(define-constant STAGE-TESTING               u2)
(define-constant STAGE-CLINICAL-TRIAL        u3)
(define-constant STAGE-REGULATORY-SUBMISSION u4)
(define-constant STAGE-APPROVED              u5)
(define-constant STAGE-MARKET                u6)
(define-constant MAX-STAGE                   u6)

;; ============================================================
;; DATA VARS
;; ============================================================

(define-data-var next-device-id    uint u1)
(define-data-var next-iteration-id uint u1)
(define-data-var next-approval-id  uint u1)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Core device record
(define-map devices
  { device-id: uint }
  {
    name:            (string-ascii 128),
    description:     (string-ascii 256),
    owner:           principal,
    created-at:      uint,
    current-stage:   uint,
    locked:          bool,
    iteration-count: uint,
    latest-iter-id:  uint
  }
)

;; One row per (device, collaborator) pair
(define-map collaborators
  { device-id: uint, collaborator: principal }
  { added-at: uint, added-by: principal }
)

;; Design iteration / revision record
(define-map iterations
  { iteration-id: uint }
  {
    device-id:        uint,
    iteration-number: uint,
    author:           principal,
    stage:            uint,
    title:            (string-ascii 128),
    description:      (string-ascii 256),
    ;; hex-encoded SHA-256 of the design artifact stored off-chain
    artifact-hash:    (string-ascii 64),
    notes:            (string-ascii 256),
    created-at:       uint,
    block-height:     uint
  }
)

;; Lookup: device -> 1-based iteration index -> iteration-id
(define-map device-iterations
  { device-id: uint, index: uint }
  { iteration-id: uint }
)

;; Regulatory / milestone approval record
(define-map approvals
  { approval-id: uint }
  {
    device-id:     uint,
    iteration-id:  uint,
    approver:      principal,
    stage:         uint,
    ;; e.g. "FDA 510(k)", "CE Mark", "ISO 13485"
    authority:     (string-ascii 128),
    reference-num: (string-ascii 64),
    notes:         (string-ascii 256),
    approved-at:   uint,
    block-height:  uint
  }
)

;; Lookup: (device, stage) -> approval-id  (one approval per stage per device)
(define-map device-stage-approval
  { device-id: uint, stage: uint }
  { approval-id: uint }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-device-owner (device-id uint))
  (match (map-get? devices { device-id: device-id })
    device (is-eq tx-sender (get owner device))
    false
  )
)

(define-private (is-collaborator (device-id uint) (who principal))
  (is-some (map-get? collaborators { device-id: device-id, collaborator: who }))
)

(define-private (can-write (device-id uint))
  (or
    (is-device-owner device-id)
    (is-collaborator device-id tx-sender)
  )
)

(define-private (valid-stage (stage uint))
  (<= stage MAX-STAGE)
)

;; ============================================================
;; DEVICE MANAGEMENT
;; ============================================================

;; Register a new medical device design project.
;; Returns the new device-id on success.
(define-public (register-device
    (name        (string-ascii 128))
    (description (string-ascii 256))
  )
  (let
    (
      (device-id (var-get next-device-id))
      (now       stacks-block-height)
    )
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (map-set devices
      { device-id: device-id }
      {
        name:            name,
        description:     description,
        owner:           tx-sender,
        created-at:      now,
        current-stage:   STAGE-CONCEPT,
        locked:          false,
        iteration-count: u0,
        latest-iter-id:  u0
      }
    )
    (var-set next-device-id (+ device-id u1))
    (ok device-id)
  )
)

;; Transfer ownership of a device project to a new principal.
(define-public (transfer-device-ownership
    (device-id uint)
    (new-owner  principal)
  )
  (let
    (
      (device (unwrap! (map-get? devices { device-id: device-id }) ERR-DEVICE-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get owner device)) ERR-NOT-OWNER)
    (asserts! (not (get locked device)) ERR-DEVICE-LOCKED)
    (map-set devices
      { device-id: device-id }
      (merge device { owner: new-owner })
    )
    (ok true)
  )
)

;; Advance the device to the next development stage (owner only).
(define-public (advance-stage (device-id uint))
  (let
    (
      (device     (unwrap! (map-get? devices { device-id: device-id }) ERR-DEVICE-NOT-FOUND))
      (next-stage (+ (get current-stage device) u1))
    )
    (asserts! (is-eq tx-sender (get owner device)) ERR-NOT-OWNER)
    (asserts! (not (get locked device)) ERR-DEVICE-LOCKED)
    (asserts! (valid-stage next-stage) ERR-INVALID-STAGE)
    (map-set devices
      { device-id: device-id }
      (merge device { current-stage: next-stage })
    )
    (ok next-stage)
  )
)

;; Set the stage explicitly (owner only) - useful for corrections or rollbacks.
(define-public (set-stage (device-id uint) (stage uint))
  (let
    (
      (device (unwrap! (map-get? devices { device-id: device-id }) ERR-DEVICE-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get owner device)) ERR-NOT-OWNER)
    (asserts! (not (get locked device)) ERR-DEVICE-LOCKED)
    (asserts! (valid-stage stage) ERR-INVALID-STAGE)
    (map-set devices
      { device-id: device-id }
      (merge device { current-stage: stage })
    )
    (ok true)
  )
)

;; Lock a device so no further mutations are allowed (e.g. after final market approval).
(define-public (lock-device (device-id uint))
  (let
    (
      (device (unwrap! (map-get? devices { device-id: device-id }) ERR-DEVICE-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get owner device)) ERR-NOT-OWNER)
    (map-set devices
      { device-id: device-id }
      (merge device { locked: true })
    )
    (ok true)
  )
)

;; ============================================================
;; COLLABORATOR MANAGEMENT
;; ============================================================

;; Grant a principal the ability to submit iterations for a device (owner only).
(define-public (add-collaborator
    (device-id    uint)
    (collaborator principal)
  )
  (let
    (
      (device (unwrap! (map-get? devices { device-id: device-id }) ERR-DEVICE-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get owner device)) ERR-NOT-OWNER)
    (asserts! (not (get locked device)) ERR-DEVICE-LOCKED)
    (asserts!
      (is-none (map-get? collaborators { device-id: device-id, collaborator: collaborator }))
      ERR-COLLABORATOR-EXISTS
    )
    (map-set collaborators
      { device-id: device-id, collaborator: collaborator }
      { added-at: stacks-block-height, added-by: tx-sender }
    )
    (ok true)
  )
)

;; Revoke a collaborator's write access (owner only).
(define-public (remove-collaborator
    (device-id    uint)
    (collaborator principal)
  )
  (let
    (
      (device (unwrap! (map-get? devices { device-id: device-id }) ERR-DEVICE-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get owner device)) ERR-NOT-OWNER)
    (asserts!
      (is-some (map-get? collaborators { device-id: device-id, collaborator: collaborator }))
      ERR-COLLABORATOR-NOT-FOUND
    )
    (map-delete collaborators { device-id: device-id, collaborator: collaborator })
    (ok true)
  )
)

;; ============================================================
;; ITERATION / REVISION TRACKING
;; ============================================================

;; Submit a new design iteration for a device (owner or collaborator).
;; artifact-hash: hex-encoded SHA-256 of the design file stored off-chain.
;; Returns the new iteration-id on success.
(define-public (submit-iteration
    (device-id     uint)
    (stage         uint)
    (title         (string-ascii 128))
    (description   (string-ascii 256))
    (artifact-hash (string-ascii 64))
    (notes         (string-ascii 256))
  )
  (let
    (
      (device      (unwrap! (map-get? devices { device-id: device-id }) ERR-DEVICE-NOT-FOUND))
      (iter-id     (var-get next-iteration-id))
      (iter-number (+ (get iteration-count device) u1))
      (now         stacks-block-height)
    )
    (asserts! (can-write device-id) ERR-NOT-AUTHORIZED)
    (asserts! (not (get locked device)) ERR-DEVICE-LOCKED)
    (asserts! (valid-stage stage) ERR-INVALID-STAGE)
    (asserts! (> (len title) u0) ERR-INVALID-INPUT)
    (asserts! (> (len artifact-hash) u0) ERR-INVALID-INPUT)

    ;; Store the full iteration record
    (map-set iterations
      { iteration-id: iter-id }
      {
        device-id:        device-id,
        iteration-number: iter-number,
        author:           tx-sender,
        stage:            stage,
        title:            title,
        description:      description,
        artifact-hash:    artifact-hash,
        notes:            notes,
        created-at:       now,
        block-height:     now
      }
    )

    ;; Record the mapping from device + iteration-number to iteration-id
    (map-set device-iterations
      { device-id: device-id, index: iter-number }
      { iteration-id: iter-id }
    )

    ;; Update device counters and latest pointer
    (map-set devices
      { device-id: device-id }
      (merge device
        {
          iteration-count: iter-number,
          latest-iter-id:  iter-id
        }
      )
    )

    (var-set next-iteration-id (+ iter-id u1))
    (ok iter-id)
  )
)

;; ============================================================
;; REGULATORY APPROVAL RECORDING
;; ============================================================

;; Record a regulatory or milestone approval tied to a specific device iteration.
;; Each (device, stage) pair can hold exactly one approval record.
;; Only the device owner can record approvals.
;; Returns the new approval-id on success.
(define-public (record-approval
    (device-id     uint)
    (iteration-id  uint)
    (stage         uint)
    (authority     (string-ascii 128))
    (reference-num (string-ascii 64))
    (notes         (string-ascii 256))
  )
  (let
    (
      (device      (unwrap! (map-get? devices { device-id: device-id }) ERR-DEVICE-NOT-FOUND))
      (iteration   (unwrap! (map-get? iterations { iteration-id: iteration-id }) ERR-ITERATION-NOT-FOUND))
      (approval-id (var-get next-approval-id))
      (now         stacks-block-height)
    )
    (asserts! (is-eq tx-sender (get owner device)) ERR-NOT-OWNER)
    (asserts! (valid-stage stage) ERR-INVALID-STAGE)
    ;; The cited iteration must belong to this device
    (asserts! (is-eq (get device-id iteration) device-id) ERR-INVALID-INPUT)
    (asserts! (> (len authority) u0) ERR-INVALID-INPUT)
    ;; Only one approval per (device, stage)
    (asserts!
      (is-none (map-get? device-stage-approval { device-id: device-id, stage: stage }))
      ERR-APPROVAL-EXISTS
    )

    (map-set approvals
      { approval-id: approval-id }
      {
        device-id:     device-id,
        iteration-id:  iteration-id,
        approver:      tx-sender,
        stage:         stage,
        authority:     authority,
        reference-num: reference-num,
        notes:         notes,
        approved-at:   now,
        block-height:  now
      }
    )

    (map-set device-stage-approval
      { device-id: device-id, stage: stage }
      { approval-id: approval-id }
    )

    (var-set next-approval-id (+ approval-id u1))
    (ok approval-id)
  )
)

;; ============================================================
;; READ-ONLY QUERIES
;; ============================================================

;; Return the full device record.
(define-read-only (get-device (device-id uint))
  (map-get? devices { device-id: device-id })
)

;; Return a single iteration record by its id.
(define-read-only (get-iteration (iteration-id uint))
  (map-get? iterations { iteration-id: iteration-id })
)

;; Return an iteration by device-id + 1-based iteration number.
(define-read-only (get-iteration-by-index (device-id uint) (index uint))
  (match (map-get? device-iterations { device-id: device-id, index: index })
    entry (map-get? iterations { iteration-id: (get iteration-id entry) })
    none
  )
)

;; Return the most recently submitted iteration for a device.
(define-read-only (get-latest-iteration (device-id uint))
  (match (map-get? devices { device-id: device-id })
    device
      (if (> (get iteration-count device) u0)
        (map-get? iterations { iteration-id: (get latest-iter-id device) })
        none
      )
    none
  )
)

;; Return an approval record by its id.
(define-read-only (get-approval (approval-id uint))
  (map-get? approvals { approval-id: approval-id })
)

;; Return the approval recorded for a specific device and development stage.
(define-read-only (get-stage-approval (device-id uint) (stage uint))
  (match (map-get? device-stage-approval { device-id: device-id, stage: stage })
    entry (map-get? approvals { approval-id: (get approval-id entry) })
    none
  )
)

;; Return collaborator metadata for a specific (device, principal) pair.
(define-read-only (get-collaborator-info (device-id uint) (collaborator principal))
  (map-get? collaborators { device-id: device-id, collaborator: collaborator })
)

;; Check whether a given principal has write access to a device.
(define-read-only (check-write-access (device-id uint) (who principal))
  (or
    (match (map-get? devices { device-id: device-id })
      device (is-eq who (get owner device))
      false
    )
    (is-some (map-get? collaborators { device-id: device-id, collaborator: who }))
  )
)

;; Return the current development stage of a device.
(define-read-only (get-current-stage (device-id uint))
  (match (map-get? devices { device-id: device-id })
    device (some (get current-stage device))
    none
  )
)

;; Verify that an iteration's on-chain artifact-hash matches a supplied value.
;; Useful for off-chain integrity checks: hash the local file and compare.
(define-read-only (verify-artifact-hash
    (iteration-id  uint)
    (expected-hash (string-ascii 64))
  )
  (match (map-get? iterations { iteration-id: iteration-id })
    iteration (ok (is-eq (get artifact-hash iteration) expected-hash))
    ERR-ITERATION-NOT-FOUND
  )
)

;; Return aggregate counters for all entities issued by this contract.
(define-read-only (get-stats)
  {
    total-devices:    (- (var-get next-device-id) u1),
    total-iterations: (- (var-get next-iteration-id) u1),
    total-approvals:  (- (var-get next-approval-id) u1)
  }
)
