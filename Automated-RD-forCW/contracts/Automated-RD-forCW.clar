;; Automated Royalty Distribution for Creative Works Smart Contract
;; This contract manages creative work registration, sales tracking, and automated royalty distribution

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-invalid-work (err u104))
(define-constant err-invalid-royalty (err u105))
(define-constant err-transfer-failed (err u106))
(define-constant err-work-not-active (err u107))
(define-constant err-invalid-price (err u108))
(define-constant err-invalid-percentage (err u109))
(define-constant err-already-exists (err u110))
(define-constant err-sale-not-found (err u111))
(define-constant err-royalty-claimed (err u112))

;; Platform fee and limits
(define-constant platform-fee-percentage u250) ;; 2.5% platform fee (250 basis points)
(define-constant max-royalty-percentage u5000) ;; 50% max total royalties (5000 basis points)
(define-constant basis-points u10000) ;; 100% = 10000 basis points
(define-constant min-sale-price u1000) ;; Minimum sale price in microSTX

;; Work types
(define-constant work-type-music "music")
(define-constant work-type-art "art")
(define-constant work-type-book "book")
(define-constant work-type-video "video")
(define-constant work-type-software "software")
(define-constant work-type-other "other")

;; Data Variables
(define-data-var next-work-id uint u1)
(define-data-var next-sale-id uint u1)
(define-data-var total-sales-volume uint u0)
(define-data-var total-royalties-distributed uint u0)
(define-data-var platform-treasury uint u0)
(define-data-var contract-paused bool false)

;; Creative Work Registry
(define-map creative-works
    { work-id: uint }
    {
        title: (string-ascii 200),
        creator: principal,
        work-type: (string-ascii 20),
        description: (string-ascii 1000),
        metadata-uri: (string-ascii 500), ;; IPFS hash or URI
        creation-timestamp: uint,
        total-sales: uint,
        total-revenue: uint,
        total-royalties-paid: uint,
        is-active: bool,
        license-type: (string-ascii 50) ;; "exclusive", "non-exclusive", "creative-commons"
    }
)

;; Royalty Structure for each work
(define-map work-royalties
    { work-id: uint }
    {
        creator-percentage: uint, ;; Basis points (e.g., 5000 = 50%)
        collaborators: (list 10 { collaborator: principal, percentage: uint }),
        total-percentage: uint ;; Sum of all percentages for validation
    }
)

;; Sales tracking
(define-map sales
    { sale-id: uint }
    {
        work-id: uint,
        buyer: principal,
        seller: principal,
        sale-price: uint,
        platform-fee: uint,
        creator-royalty: uint,
        collaborator-royalties: uint,
        sale-timestamp: uint,
        royalties-distributed: bool,
        license-granted: (string-ascii 50) ;; Type of license granted to buyer
    }
)

;; Creator profiles
(define-map creators
    { creator: principal }
    {
        name: (string-ascii 100),
        bio: (string-ascii 500),
        contact-info: (string-ascii 200),
        works-created: uint,
        total-earnings: uint,
        total-sales-made: uint,
        reputation-score: uint,
        joined-timestamp: uint,
        is-verified: bool
    }
)

;; Royalty escrow for delayed distributions
(define-map royalty-escrow
    { work-id: uint, beneficiary: principal }
    {
        pending-amount: uint,
        last-claim-timestamp: uint,
        total-claimed: uint
    }
)

;; Work licensing terms
(define-map work-licenses
    { work-id: uint, license-type: (string-ascii 50) }
    {
        price: uint,
        duration: uint, ;; Duration in blocks, 0 for perpetual
        usage-rights: (string-ascii 200),
        territory: (string-ascii 100), ;; Geographic limitations
        exclusivity: bool
    }
)

;; Buyer purchase history
(define-map buyer-purchases
    { buyer: principal, work-id: uint }
    {
        purchase-count: uint,
        total-spent: uint,
        licenses-owned: (list 5 (string-ascii 50)),
        first-purchase: uint,
        last-purchase: uint
    }
)

;; Revenue sharing pools for collaborative works
(define-map revenue-pools
    { work-id: uint }
    {
        total-pool: uint,
        distributed-amount: uint,
        pending-distributions: uint,
        distribution-frequency: uint, ;; Blocks between distributions
        last-distribution: uint
    }
)

;; Public Functions

;; Register as a creator
(define-public (register-creator 
    (name (string-ascii 100))
    (bio (string-ascii 500))
    (contact-info (string-ascii 200)))
    (begin
        (asserts! (not (var-get contract-paused)) err-work-not-active)
        
        (map-set creators
            { creator: tx-sender }
            {
                name: name,
                bio: bio,
                contact-info: contact-info,
                works-created: u0,
                total-earnings: u0,
                total-sales-made: u0,
                reputation-score: u100, ;; Starting reputation
                joined-timestamp: burn-block-height,
                is-verified: false
            }
        )
        (ok true)
    )
)

;; Register a new creative work
(define-public (register-work
    (title (string-ascii 200))
    (work-type (string-ascii 20))
    (description (string-ascii 1000))
    (metadata-uri (string-ascii 500))
    (license-type (string-ascii 50))
    (creator-percentage uint)
    (collaborators (list 10 { collaborator: principal, percentage: uint })))
    (let (
        (work-id (var-get next-work-id))
        (total-collaborator-percentage (calculate-total-percentage collaborators))
        (total-percentage (+ creator-percentage total-collaborator-percentage))
    )
        (asserts! (not (var-get contract-paused)) err-work-not-active)
        (asserts! (<= total-percentage max-royalty-percentage) err-invalid-royalty)
        (asserts! (> creator-percentage u0) err-invalid-percentage)
        (asserts! (is-valid-work-type work-type) err-invalid-work)
        
        ;; Ensure creator is registered
        (unwrap! (map-get? creators { creator: tx-sender }) err-unauthorized)
        
        ;; Register the work
        (map-set creative-works
            { work-id: work-id }
            {
                title: title,
                creator: tx-sender,
                work-type: work-type,
                description: description,
                metadata-uri: metadata-uri,
                creation-timestamp: burn-block-height,
                total-sales: u0,
                total-revenue: u0,
                total-royalties-paid: u0,
                is-active: true,
                license-type: license-type
            }
        )
        
        ;; Set royalty structure
        (map-set work-royalties
            { work-id: work-id }
            {
                creator-percentage: creator-percentage,
                collaborators: collaborators,
                total-percentage: total-percentage
            }
        )
        
        ;; Initialize revenue pool
        (map-set revenue-pools
            { work-id: work-id }
            {
                total-pool: u0,
                distributed-amount: u0,
                pending-distributions: u0,
                distribution-frequency: u144, ;; ~1 day in blocks
                last-distribution: burn-block-height
            }
        )
        
        ;; Update creator stats
        (update-creator-stats tx-sender "works-created" u1)
        
        (var-set next-work-id (+ work-id u1))
        (ok work-id)
    )
)

;; Set licensing terms for a work
(define-public (set-license-terms
    (work-id uint)
    (license-type (string-ascii 50))
    (price uint)
    (duration uint)
    (usage-rights (string-ascii 200))
    (territory (string-ascii 100))
    (exclusivity bool))
    (let ((work (unwrap! (map-get? creative-works { work-id: work-id }) err-not-found)))
        (asserts! (is-eq tx-sender (get creator work)) err-unauthorized)
        (asserts! (get is-active work) err-work-not-active)
        (asserts! (>= price min-sale-price) err-invalid-price)
        
        (map-set work-licenses
            { work-id: work-id, license-type: license-type }
            {
                price: price,
                duration: duration,
                usage-rights: usage-rights,
                territory: territory,
                exclusivity: exclusivity
            }
        )
        (ok true)
    )
)

;; Purchase a license for a creative work
(define-public (purchase-license
    (work-id uint)
    (license-type (string-ascii 50)))
    (let (
        (work (unwrap! (map-get? creative-works { work-id: work-id }) err-not-found))
        (license (unwrap! (map-get? work-licenses { work-id: work-id, license-type: license-type }) err-not-found))
        (sale-id (var-get next-sale-id))
        (sale-price (get price license))
        (platform-fee (/ (* sale-price platform-fee-percentage) basis-points))
        (net-revenue (- sale-price platform-fee))
        (royalty-amounts (calculate-royalty-amounts work-id net-revenue))
    )
        (asserts! (not (var-get contract-paused)) err-work-not-active)
        (asserts! (get is-active work) err-work-not-active)
        (asserts! (>= sale-price min-sale-price) err-invalid-price)
        
        ;; Transfer payment from buyer to contract
        (unwrap! (stx-transfer? sale-price tx-sender (as-contract tx-sender)) err-transfer-failed)
        
        ;; Record the sale
        (map-set sales
            { sale-id: sale-id }
            {
                work-id: work-id,
                buyer: tx-sender,
                seller: (get creator work),
                sale-price: sale-price,
                platform-fee: platform-fee,
                creator-royalty: (get creator-royalty royalty-amounts),
                collaborator-royalties: (get collaborator-royalties royalty-amounts),
                sale-timestamp: burn-block-height,
                royalties-distributed: false,
                license-granted: license-type
            }
        )
        
        ;; Distribute royalties immediately
        (unwrap! (distribute-sale-royalties sale-id) err-transfer-failed)
        
        ;; Update work stats
        (update-work-stats work-id sale-price)
        
        ;; Update buyer purchase history
        (update-buyer-history tx-sender work-id sale-price license-type)
        
        ;; Update platform treasury
        (var-set platform-treasury (+ (var-get platform-treasury) platform-fee))
        (var-set total-sales-volume (+ (var-get total-sales-volume) sale-price))
        
        (var-set next-sale-id (+ sale-id u1))
        (ok sale-id)
    )
)

;; Distribute royalties for a specific sale
(define-private (distribute-sale-royalties (sale-id uint))
    (let (
        (sale (unwrap! (map-get? sales { sale-id: sale-id }) err-sale-not-found))
        (work-id (get work-id sale))
        (royalties (unwrap! (map-get? work-royalties { work-id: work-id }) err-not-found))
        (work (unwrap! (map-get? creative-works { work-id: work-id }) err-not-found))
    )
        (asserts! (not (get royalties-distributed sale)) err-royalty-claimed)
        
        ;; Distribute to creator
        (unwrap! (as-contract (stx-transfer? (get creator-royalty sale) tx-sender (get creator work))) err-transfer-failed)
        (update-creator-stats (get creator work) "total-earnings" (get creator-royalty sale))
        
        ;; Distribute to collaborators
        (unwrap! (distribute-collaborator-royalties work-id (get collaborator-royalties sale) (get collaborators royalties)) err-transfer-failed)
        
        ;; Mark as distributed
        (map-set sales
            { sale-id: sale-id }
            (merge sale { royalties-distributed: true })
        )
        
        ;; Update total royalties distributed
        (let ((total-distributed (+ (get creator-royalty sale) (get collaborator-royalties sale))))
            (var-set total-royalties-distributed (+ (var-get total-royalties-distributed) total-distributed))
            
            ;; Update work royalties paid
            (map-set creative-works
                { work-id: work-id }
                (merge work { total-royalties-paid: (+ (get total-royalties-paid work) total-distributed) })
            )
        )
        
        (ok true)
    )
)

;; Helper function to distribute royalties to collaborators
(define-private (distribute-collaborator-royalties 
    (work-id uint) 
    (total-amount uint) 
    (collaborators (list 10 { collaborator: principal, percentage: uint })))
    (begin
        (try! (fold distribute-single-collaborator-royalty 
                   collaborators 
                   (ok { work-id: work-id, total-amount: total-amount, success: true })))
        (ok true)
    )
)

;; Distribute royalty to a single collaborator
(define-private (distribute-single-collaborator-royalty 
    (collab { collaborator: principal, percentage: uint }) 
    (acc (response { work-id: uint, total-amount: uint, success: bool } uint)))
    (match acc
        success-data (begin
            (let (
                (work-id (get work-id success-data))
                (total-amount (get total-amount success-data))
                (royalty-work (unwrap! (map-get? work-royalties { work-id: work-id }) (err u999)))
                (royalty-amount (/ (* total-amount (get percentage collab)) (get total-percentage royalty-work)))
            )
                (match (as-contract (stx-transfer? royalty-amount tx-sender (get collaborator collab)))
                    transfer-success (begin
                        (update-creator-stats (get collaborator collab) "total-earnings" royalty-amount)
                        (ok success-data)
                    )
                    transfer-error (err transfer-error)
                )
            )
        )
        error (err error)
    )
)

;; Calculate royalty amounts for a sale
(define-private (calculate-royalty-amounts (work-id uint) (net-revenue uint))
    (let (
        (royalties (unwrap! (map-get? work-royalties { work-id: work-id }) { creator-royalty: u0, collaborator-royalties: u0 }))
        (creator-royalty (/ (* net-revenue (get creator-percentage royalties)) basis-points))
        (collaborator-royalties (/ (* net-revenue (- (get total-percentage royalties) (get creator-percentage royalties))) basis-points))
    )
        {
            creator-royalty: creator-royalty,
            collaborator-royalties: collaborator-royalties
        }
    )
)

;; Helper function to calculate total percentage for collaborators
(define-private (calculate-total-percentage (collaborators (list 10 { collaborator: principal, percentage: uint })))
    (fold add-percentage collaborators u0)
)

;; Add single collaborator percentage
(define-private (add-percentage (collab { collaborator: principal, percentage: uint }) (acc uint))
    (+ acc (get percentage collab))
)

;; Update work statistics
(define-private (update-work-stats (work-id uint) (sale-amount uint))
    (match (map-get? creative-works { work-id: work-id })
        work (map-set creative-works
            { work-id: work-id }
            (merge work {
                total-sales: (+ (get total-sales work) u1),
                total-revenue: (+ (get total-revenue work) sale-amount)
            })
        )
        false
    )
)

;; Update creator statistics
(define-private (update-creator-stats (creator principal) (stat (string-ascii 20)) (increment uint))
    (match (map-get? creators { creator: creator })
        current-stats (begin
            (if (is-eq stat "works-created")
                (map-set creators
                    { creator: creator }
                    (merge current-stats { works-created: (+ (get works-created current-stats) increment) })
                )
                (if (is-eq stat "total-earnings")
                    (map-set creators
                        { creator: creator }
                        (merge current-stats { 
                            total-earnings: (+ (get total-earnings current-stats) increment),
                            reputation-score: (+ (get reputation-score current-stats) (/ increment u10000)) ;; Reputation based on earnings
                        })
                    )
                    (if (is-eq stat "total-sales-made")
                        (map-set creators
                            { creator: creator }
                            (merge current-stats { total-sales-made: (+ (get total-sales-made current-stats) increment) })
                        )
                        false
                    )
                )
            )
            true
        )
        false
    )
)

;; Update buyer purchase history
(define-private (update-buyer-history (buyer principal) (work-id uint) (amount uint) (license-type (string-ascii 50)))
    (match (map-get? buyer-purchases { buyer: buyer, work-id: work-id })
        current-history (map-set buyer-purchases
            { buyer: buyer, work-id: work-id }
            (merge current-history {
                purchase-count: (+ (get purchase-count current-history) u1),
                total-spent: (+ (get total-spent current-history) amount),
                last-purchase: burn-block-height
            })
        )
        (map-set buyer-purchases
            { buyer: buyer, work-id: work-id }
            {
                purchase-count: u1,
                total-spent: amount,
                licenses-owned: (list license-type),
                first-purchase: burn-block-height,
                last-purchase: burn-block-height
            }
        )
    )
)

;; Validate work type
(define-private (is-valid-work-type (work-type (string-ascii 20)))
    (or
        (is-eq work-type work-type-music)
        (or
            (is-eq work-type work-type-art)
            (or
                (is-eq work-type work-type-book)
                (or
                    (is-eq work-type work-type-video)
                    (or
                        (is-eq work-type work-type-software)
                        (is-eq work-type work-type-other)
                    )
                )
            )
        )
    )
)

;; Batch distribute pending royalties (for periodic distributions)
(define-public (batch-distribute-royalties (work-ids (list 50 uint)))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (try! (fold process-work-distribution work-ids (ok true)))
        (ok (len work-ids))
    )
)

;; Process distribution for a single work
(define-private (process-work-distribution (work-id uint) (acc (response bool uint)))
    (match acc
        success (begin
            (match (map-get? revenue-pools { work-id: work-id })
                pool (if (> (get pending-distributions pool) u0)
                    (begin
                        ;; Implementation for batch distribution would go here
                        (ok true)
                    )
                    (ok true)
                )
                (ok true)
            )
        )
        error (err error)
    )
)

;; Claim accumulated earnings (for escrow system)
(define-public (claim-earnings (work-id uint))
    (let (
        (escrow (unwrap! (map-get? royalty-escrow { work-id: work-id, beneficiary: tx-sender }) err-not-found))
        (pending (get pending-amount escrow))
    )
        (asserts! (> pending u0) err-insufficient-funds)
        (unwrap! (as-contract (stx-transfer? pending tx-sender tx-sender)) err-transfer-failed)
        
        (map-set royalty-escrow
            { work-id: work-id, beneficiary: tx-sender }
            (merge escrow {
                pending-amount: u0,
                last-claim-timestamp: burn-block-height,
                total-claimed: (+ (get total-claimed escrow) pending)
            })
        )
        (ok pending)
    )
)

;; Read-only Functions

;; Get creative work details
(define-read-only (get-work (work-id uint))
    (map-get? creative-works { work-id: work-id })
)

;; Get work royalty structure
(define-read-only (get-work-royalties (work-id uint))
    (map-get? work-royalties { work-id: work-id })
)

;; Get sale details
(define-read-only (get-sale (sale-id uint))
    (map-get? sales { sale-id: sale-id })
)

;; Get creator profile
(define-read-only (get-creator (creator principal))
    (map-get? creators { creator: creator })
)

;; Get license terms
(define-read-only (get-license-terms (work-id uint) (license-type (string-ascii 50)))
    (map-get? work-licenses { work-id: work-id, license-type: license-type })
)

;; Get buyer purchase history
(define-read-only (get-buyer-history (buyer principal) (work-id uint))
    (map-get? buyer-purchases { buyer: buyer, work-id: work-id })
)

;; Get platform statistics
(define-read-only (get-platform-stats)
    {
        total-works: (- (var-get next-work-id) u1),
        total-sales: (- (var-get next-sale-id) u1),
        total-sales-volume: (var-get total-sales-volume),
        total-royalties-distributed: (var-get total-royalties-distributed),
        platform-treasury: (var-get platform-treasury),
        contract-paused: (var-get contract-paused)
    }
)

;; Get work performance metrics
(define-read-only (get-work-metrics (work-id uint))
    (match (map-get? creative-works { work-id: work-id })
        work (ok {
            total-sales: (get total-sales work),
            total-revenue: (get total-revenue work),
            total-royalties-paid: (get total-royalties-paid work),
            average-sale-price: (if (> (get total-sales work) u0) 
                                  (/ (get total-revenue work) (get total-sales work)) 
                                  u0),
            is-active: (get is-active work)
        })
        (err err-not-found)
    )
)

;; Administrative Functions (Owner only)

;; Pause/unpause contract
(define-public (toggle-contract-pause)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set contract-paused (not (var-get contract-paused)))
        (ok (var-get contract-paused))
    )
)

;; Verify creator
(define-public (verify-creator (creator principal))
    (let ((creator-data (unwrap! (map-get? creators { creator: creator }) err-not-found)))
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set creators
            { creator: creator }
            (merge creator-data { is-verified: true })
        )
        (ok true)
    )
)

;; Withdraw platform fees
(define-public (withdraw-platform-fees (amount uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= amount (var-get platform-treasury)) err-insufficient-funds)
        (unwrap! (as-contract (stx-transfer? amount tx-sender contract-owner)) err-transfer-failed)
        (var-set platform-treasury (- (var-get platform-treasury) amount))
        (ok amount)
    )
)

;; Emergency functions
(define-public (emergency-withdraw (amount uint) (recipient principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (var-get contract-paused) err-work-not-active)
        (unwrap! (as-contract (stx-transfer? amount tx-sender recipient)) err-transfer-failed)
        (ok amount)
    )
)