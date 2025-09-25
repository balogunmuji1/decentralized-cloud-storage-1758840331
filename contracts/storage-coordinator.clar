;; Decentralized Cloud Storage Coordinator
;; Manage file distribution, retrieval, and payments to storage providers

;; Constants
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-FILE-NOT-FOUND (err u402))
(define-constant ERR-PROVIDER-NOT-FOUND (err u403))
(define-constant ERR-INVALID-PARAMS (err u404))
(define-constant ERR-INSUFFICIENT-BALANCE (err u405))
(define-constant ERR-STORAGE-FULL (err u406))
(define-constant ERR-ALREADY-EXISTS (err u407))
(define-constant ERR-REPUTATION-LOW (err u408))
(define-constant ERR-INVALID-PROOF (err u409))

(define-constant MIN-REPUTATION u50)
(define-constant BASE-STORAGE-RATE u10)
(define-constant REDUNDANCY-FACTOR u3)
(define-constant PLATFORM-FEE u5)

;; Data Variables
(define-data-var next-file-id uint u1)
(define-data-var next-provider-id uint u1)
(define-data-var total-files uint u0)
(define-data-var total-storage-used uint u0)
(define-data-var platform-revenue uint u0)

;; Data Maps
(define-map storage-providers
  { provider-id: uint }
  {
    owner: principal,
    node-address: (string-ascii 100),
    storage-capacity: uint,
    storage-used: uint,
    reputation: uint,
    rate-per-gb: uint,
    uptime-percentage: uint,
    registered-at: uint,
    active: bool
  }
)

(define-map files
  { file-id: uint }
  {
    owner: principal,
    file-hash: (string-ascii 64),
    file-size: uint,
    file-name: (string-ascii 100),
    encryption-key-hash: (string-ascii 64),
    redundancy-count: uint,
    upload-timestamp: uint,
    access-count: uint,
    storage-cost: uint
  }
)

(define-map file-chunks
  { file-id: uint, chunk-index: uint }
  {
    provider-id: uint,
    chunk-hash: (string-ascii 64),
    chunk-size: uint,
    stored-at: uint
  }
)

(define-map storage-agreements
  { file-id: uint, provider-id: uint }
  {
    storage-payment: uint,
    duration: uint,
    created-at: uint,
    last-proof: uint,
    violations: uint
  }
)

(define-map provider-earnings
  { provider-id: uint }
  {
    total-earned: uint,
    pending-payments: uint,
    files-stored: uint
  }
)

(define-map user-files
  { user: principal, file-index: uint }
  { file-id: uint }
)

(define-map user-file-counts
  { user: principal }
  { count: uint }
)

(define-map retrieval-logs
  { file-id: uint, retrieval-index: uint }
  {
    requester: principal,
    timestamp: uint,
    provider-used: uint,
    bandwidth-cost: uint
  }
)

;; Private Functions
(define-private (is-active-provider (provider-id uint))
  (default-to false
    (get active (map-get? storage-providers { provider-id: provider-id }))
  )
)

(define-private (has-sufficient-reputation (provider-id uint))
  (>= (default-to u0
        (get reputation (map-get? storage-providers { provider-id: provider-id })))
      MIN-REPUTATION)
)

(define-private (calculate-storage-cost (file-size uint) (provider-rate uint) (duration uint))
  (let (
    (base-cost (* (* file-size provider-rate) duration))
    (redundancy-cost (* base-cost REDUNDANCY-FACTOR))
    (platform-fee-amount (/ (* redundancy-cost PLATFORM-FEE) u100))
  )
    (+ redundancy-cost platform-fee-amount)
  )
)

(define-private (increment-user-file-count (user principal))
  (let (
    (current-count (default-to u0 (get count (map-get? user-file-counts { user: user }))))
    (new-count (+ current-count u1))
  )
    (map-set user-file-counts { user: user } { count: new-count })
    new-count
  )
)

(define-private (add-user-file (user principal) (file-id uint))
  (let (
    (file-index (- (increment-user-file-count user) u1))
  )
    (map-set user-files { user: user, file-index: file-index } { file-id: file-id })
    (ok file-index)
  )
)

;; Public Functions
(define-public (register-storage-provider (node-address (string-ascii 100)) (storage-capacity uint) (rate-per-gb uint))
  (let (
    (provider-id (var-get next-provider-id))
    (owner tx-sender)
  )
    (asserts! (> storage-capacity u0) ERR-INVALID-PARAMS)
    (asserts! (> rate-per-gb u0) ERR-INVALID-PARAMS)
    (asserts! (> (len node-address) u0) ERR-INVALID-PARAMS)
    
    (map-set storage-providers
      { provider-id: provider-id }
      {
        owner: owner,
        node-address: node-address,
        storage-capacity: storage-capacity,
        storage-used: u0,
        reputation: u100,
        rate-per-gb: rate-per-gb,
        uptime-percentage: u100,
        registered-at: stacks-block-height,
        active: true
      }
    )
    
    (map-set provider-earnings
      { provider-id: provider-id }
      {
        total-earned: u0,
        pending-payments: u0,
        files-stored: u0
      }
    )
    
    (var-set next-provider-id (+ provider-id u1))
    
    (ok provider-id)
  )
)

(define-public (store-file (file-hash (string-ascii 64)) (file-size uint) (file-name (string-ascii 100)) (encryption-key-hash (string-ascii 64)) (duration uint))
  (let (
    (file-id (var-get next-file-id))
    (owner tx-sender)
    (storage-cost (calculate-storage-cost file-size BASE-STORAGE-RATE duration))
  )
    (asserts! (> file-size u0) ERR-INVALID-PARAMS)
    (asserts! (> duration u0) ERR-INVALID-PARAMS)
    (asserts! (> (len file-hash) u0) ERR-INVALID-PARAMS)
    
    ;; Create file record
    (map-set files
      { file-id: file-id }
      {
        owner: owner,
        file-hash: file-hash,
        file-size: file-size,
        file-name: file-name,
        encryption-key-hash: encryption-key-hash,
        redundancy-count: REDUNDANCY-FACTOR,
        upload-timestamp: stacks-block-height,
        access-count: u0,
        storage-cost: storage-cost
      }
    )
    
    ;; Add to user's files
    (unwrap-panic (add-user-file owner file-id))
    
    ;; Update global counters
    (var-set next-file-id (+ file-id u1))
    (var-set total-files (+ (var-get total-files) u1))
    (var-set total-storage-used (+ (var-get total-storage-used) file-size))
    
    (ok file-id)
  )
)

(define-public (assign-storage-provider (file-id uint) (provider-id uint) (chunk-index uint) (chunk-hash (string-ascii 64)) (chunk-size uint))
  (let (
    (file-data (unwrap! (map-get? files { file-id: file-id }) ERR-FILE-NOT-FOUND))
    (provider-data (unwrap! (map-get? storage-providers { provider-id: provider-id }) ERR-PROVIDER-NOT-FOUND))
    (storage-payment (calculate-storage-cost chunk-size (get rate-per-gb provider-data) u30))
  )
    (asserts! (is-eq tx-sender (get owner file-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-active-provider provider-id) ERR-PROVIDER-NOT-FOUND)
    (asserts! (has-sufficient-reputation provider-id) ERR-REPUTATION-LOW)
    (asserts! (<= (+ (get storage-used provider-data) chunk-size) (get storage-capacity provider-data)) ERR-STORAGE-FULL)
    
    ;; Create file chunk record
    (map-set file-chunks
      { file-id: file-id, chunk-index: chunk-index }
      {
        provider-id: provider-id,
        chunk-hash: chunk-hash,
        chunk-size: chunk-size,
        stored-at: stacks-block-height
      }
    )
    
    ;; Create storage agreement
    (map-set storage-agreements
      { file-id: file-id, provider-id: provider-id }
      {
        storage-payment: storage-payment,
        duration: u30,
        created-at: stacks-block-height,
        last-proof: stacks-block-height,
        violations: u0
      }
    )
    
    ;; Update provider storage used
    (map-set storage-providers
      { provider-id: provider-id }
      (merge provider-data { storage-used: (+ (get storage-used provider-data) chunk-size) })
    )
    
    ;; Update provider earnings
    (let (
      (earnings-data (default-to { total-earned: u0, pending-payments: u0, files-stored: u0 }
                       (map-get? provider-earnings { provider-id: provider-id })))
    )
      (map-set provider-earnings
        { provider-id: provider-id }
        {
          total-earned: (get total-earned earnings-data),
          pending-payments: (+ (get pending-payments earnings-data) storage-payment),
          files-stored: (+ (get files-stored earnings-data) u1)
        }
      )
    )
    
    (ok true)
  )
)

(define-public (retrieve-file (file-id uint))
  (let (
    (file-data (unwrap! (map-get? files { file-id: file-id }) ERR-FILE-NOT-FOUND))
    (requester tx-sender)
    (retrieval-index (get access-count file-data))
  )
    ;; Update file access count
    (map-set files
      { file-id: file-id }
      (merge file-data { access-count: (+ (get access-count file-data) u1) })
    )
    
    ;; Log retrieval
    (map-set retrieval-logs
      { file-id: file-id, retrieval-index: retrieval-index }
      {
        requester: requester,
        timestamp: stacks-block-height,
        provider-used: u1, ;; Default first provider
        bandwidth-cost: (/ (get file-size file-data) u100)
      }
    )
    
    (ok file-data)
  )
)

(define-public (submit-storage-proof (provider-id uint) (file-id uint) (proof-hash (string-ascii 64)))
  (let (
    (provider-data (unwrap! (map-get? storage-providers { provider-id: provider-id }) ERR-PROVIDER-NOT-FOUND))
    (agreement-data (unwrap! (map-get? storage-agreements { file-id: file-id, provider-id: provider-id }) ERR-FILE-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get owner provider-data)) ERR-NOT-AUTHORIZED)
    (asserts! (> (len proof-hash) u0) ERR-INVALID-PROOF)
    
    ;; Update last proof timestamp
    (map-set storage-agreements
      { file-id: file-id, provider-id: provider-id }
      (merge agreement-data { last-proof: stacks-block-height })
    )
    
    ;; Improve provider reputation
    (map-set storage-providers
      { provider-id: provider-id }
      (merge provider-data { reputation: (+ (get reputation provider-data) u1) })
    )
    
    (ok true)
  )
)

(define-public (claim-provider-payment (provider-id uint))
  (let (
    (provider-data (unwrap! (map-get? storage-providers { provider-id: provider-id }) ERR-PROVIDER-NOT-FOUND))
    (earnings-data (unwrap! (map-get? provider-earnings { provider-id: provider-id }) ERR-PROVIDER-NOT-FOUND))
    (pending-amount (get pending-payments earnings-data))
  )
    (asserts! (is-eq tx-sender (get owner provider-data)) ERR-NOT-AUTHORIZED)
    (asserts! (> pending-amount u0) ERR-INSUFFICIENT-BALANCE)
    
    ;; Update earnings
    (map-set provider-earnings
      { provider-id: provider-id }
      {
        total-earned: (+ (get total-earned earnings-data) pending-amount),
        pending-payments: u0,
        files-stored: (get files-stored earnings-data)
      }
    )
    
    (ok pending-amount)
  )
)

;; Read-only Functions
(define-read-only (get-file (file-id uint))
  (map-get? files { file-id: file-id })
)

(define-read-only (get-storage-provider (provider-id uint))
  (map-get? storage-providers { provider-id: provider-id })
)

(define-read-only (get-file-chunk (file-id uint) (chunk-index uint))
  (map-get? file-chunks { file-id: file-id, chunk-index: chunk-index })
)

(define-read-only (get-storage-agreement (file-id uint) (provider-id uint))
  (map-get? storage-agreements { file-id: file-id, provider-id: provider-id })
)

(define-read-only (get-provider-earnings (provider-id uint))
  (map-get? provider-earnings { provider-id: provider-id })
)

(define-read-only (get-user-file (user principal) (file-index uint))
  (map-get? user-files { user: user, file-index: file-index })
)

(define-read-only (get-user-file-count (user principal))
  (default-to u0 (get count (map-get? user-file-counts { user: user })))
)

(define-read-only (get-network-stats)
  {
    total-files: (var-get total-files),
    total-storage-used: (var-get total-storage-used),
    active-providers: (var-get next-provider-id),
    platform-revenue: (var-get platform-revenue)
  }
)

(define-read-only (calculate-file-cost (file-size uint) (duration uint))
  (calculate-storage-cost file-size BASE-STORAGE-RATE duration)
)

