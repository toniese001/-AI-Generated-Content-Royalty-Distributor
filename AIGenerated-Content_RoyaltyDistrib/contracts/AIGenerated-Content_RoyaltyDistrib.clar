;; AI-Generated Content Royalty Distributor
;; A smart contract for distributing royalties from AI-generated content

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-percentage (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-insufficient-funds (err u105))
(define-constant err-invalid-amount (err u106))
(define-constant err-no-contributors (err u107))

;; Data Variables
(define-data-var platform-fee-percentage uint u5) ;; 5% platform fee
(define-data-var total-content-count uint u0)
(define-data-var total-royalties-distributed uint u0)

;; Data Maps
;; Content registry: maps content-id to content metadata
(define-map content-registry
    { content-id: uint }
    {
        creator: principal,
        title: (string-ascii 256),
        created-at: uint,
        total-earned: uint,
        active: bool
    }
)

;; Contributors for each content: maps content-id + contributor to their share
(define-map content-contributors
    { content-id: uint, contributor: principal }
    {
        role: (string-ascii 50),
        percentage: uint,
        total-earned: uint
    }
)

;; Track all contributors for a content piece
(define-map content-contributor-list
    { content-id: uint }
    { contributors: (list 20 principal) }
)

;; Pending withdrawals for each user
(define-map pending-withdrawals
    { user: principal }
    { amount: uint }
)

;; Revenue tracking per content
(define-map content-revenue
    { content-id: uint }
    { balance: uint, last-distribution: uint }
)

;; Read-only functions
(define-read-only (get-content-info (content-id uint))
    (map-get? content-registry { content-id: content-id })
)

(define-read-only (get-contributor-info (content-id uint) (contributor principal))
    (map-get? content-contributors { content-id: content-id, contributor: contributor })
)

(define-read-only (get-content-contributors (content-id uint))
    (map-get? content-contributor-list { content-id: content-id })
)

(define-read-only (get-pending-withdrawal (user principal))
    (default-to { amount: u0 } (map-get? pending-withdrawals { user: user }))
)

(define-read-only (get-content-revenue (content-id uint))
    (map-get? content-revenue { content-id: content-id })
)

(define-read-only (get-platform-fee)
    (var-get platform-fee-percentage)
)

(define-read-only (get-total-content-count)
    (var-get total-content-count)
)

(define-read-only (get-total-royalties-distributed)
    (var-get total-royalties-distributed)
)

;; Private functions
(define-private (calculate-platform-fee (amount uint))
    (/ (* amount (var-get platform-fee-percentage)) u100)
)

(define-private (calculate-net-amount (amount uint))
    (- amount (calculate-platform-fee amount))
)

;; Register new AI-generated content
(define-public (register-content 
    (content-id uint)
    (title (string-ascii 256))
    (contributors (list 20 { contributor: principal, role: (string-ascii 50), percentage: uint })))
    (let
        (
            (current-height stacks-block-height)
        )
        ;; Check if content already exists
        (asserts! (is-none (map-get? content-registry { content-id: content-id })) err-already-exists)
        
        ;; Validate total percentage equals 100
        (asserts! (is-eq (fold + (map get-percentage contributors) u0) u100) err-invalid-percentage)
        
        ;; Register content
        (map-set content-registry
            { content-id: content-id }
            {
                creator: tx-sender,
                title: title,
                created-at: current-height,
                total-earned: u0,
                active: true
            }
        )
        
        ;; Initialize revenue tracking
        (map-set content-revenue
            { content-id: content-id }
            { balance: u0, last-distribution: current-height }
        )
        
        ;; Register contributors
        (fold set-contributor contributors { content-id: content-id })
        
        ;; Store contributor list
        (map-set content-contributor-list
            { content-id: content-id }
            { contributors: (map get-contributor-principal contributors) }
        )
        
        ;; Increment content count
        (var-set total-content-count (+ (var-get total-content-count) u1))
        
        (ok content-id)
    )
)

;; Helper to get percentage from contributor tuple
(define-private (get-percentage (contributor { contributor: principal, role: (string-ascii 50), percentage: uint }))
    (get percentage contributor)
)

;; Helper to get principal from contributor tuple
(define-private (get-contributor-principal (contributor { contributor: principal, role: (string-ascii 50), percentage: uint }))
    (get contributor contributor)
)

;; Helper to set individual contributor
(define-private (set-contributor 
    (contributor { contributor: principal, role: (string-ascii 50), percentage: uint })
    (context { content-id: uint }))
    (begin
        (map-set content-contributors
            { content-id: (get content-id context), contributor: (get contributor contributor) }
            {
                role: (get role contributor),
                percentage: (get percentage contributor),
                total-earned: u0
            }
        )
        context
    )
)

;; Add revenue to content
(define-public (add-revenue (content-id uint) (amount uint))
    (let
        (
            (content (unwrap! (map-get? content-registry { content-id: content-id }) err-not-found))
            (revenue-data (unwrap! (map-get? content-revenue { content-id: content-id }) err-not-found))
            (current-height stacks-block-height)
        )
        ;; Validate content is active
        (asserts! (get active content) err-unauthorized)
        (asserts! (> amount u0) err-invalid-amount)
        
        ;; Update revenue balance
        (map-set content-revenue
            { content-id: content-id }
            { 
                balance: (+ (get balance revenue-data) amount),
                last-distribution: (get last-distribution revenue-data)
            }
        )
        
        (ok true)
    )
)

;; Distribute royalties for a specific content
(define-public (distribute-royalties (content-id uint))
    (let
        (
            (content (unwrap! (map-get? content-registry { content-id: content-id }) err-not-found))
            (revenue-data (unwrap! (map-get? content-revenue { content-id: content-id }) err-not-found))
            (contributor-list (unwrap! (map-get? content-contributor-list { content-id: content-id }) err-no-contributors))
            (revenue-amount (get balance revenue-data))
            (platform-fee (calculate-platform-fee revenue-amount))
            (net-amount (- revenue-amount platform-fee))
            (current-height stacks-block-height)
        )
        ;; Check if there's revenue to distribute
        (asserts! (> revenue-amount u0) err-insufficient-funds)
        
        ;; Distribute to each contributor
        (map distribute-to-contributor 
            (map create-distribution-context (get contributors contributor-list))
            (list content-id content-id content-id content-id content-id 
                  content-id content-id content-id content-id content-id
                  content-id content-id content-id content-id content-id
                  content-id content-id content-id content-id content-id)
            (list net-amount net-amount net-amount net-amount net-amount
                  net-amount net-amount net-amount net-amount net-amount
                  net-amount net-amount net-amount net-amount net-amount
                  net-amount net-amount net-amount net-amount net-amount)
        )
        
        ;; Update content total earned
        (map-set content-registry
            { content-id: content-id }
            (merge content { total-earned: (+ (get total-earned content) net-amount) })
        )
        
        ;; Reset revenue balance and update distribution time
        (map-set content-revenue
            { content-id: content-id }
            { balance: u0, last-distribution: current-height }
        )
        
        ;; Update total royalties distributed
        (var-set total-royalties-distributed 
            (+ (var-get total-royalties-distributed) net-amount))
        
        (ok net-amount)
    )
)

;; Helper to create distribution context
(define-private (create-distribution-context (contributor principal))
    contributor
)

;; Distribute to individual contributor
(define-private (distribute-to-contributor 
    (contributor principal)
    (content-id uint)
    (net-amount uint))
    (match (map-get? content-contributors { content-id: content-id, contributor: contributor })
        contributor-data
        (let
            (
                (share (/ (* net-amount (get percentage contributor-data)) u100))
                (current-withdrawal (get amount (get-pending-withdrawal contributor)))
            )
            ;; Update contributor's total earned
            (map-set content-contributors
                { content-id: content-id, contributor: contributor }
                (merge contributor-data { total-earned: (+ (get total-earned contributor-data) share) })
            )
            
            ;; Add to pending withdrawals
            (map-set pending-withdrawals
                { user: contributor }
                { amount: (+ current-withdrawal share) }
            )
            
            true
        )
        false
    )
)

;; Withdraw pending royalties
(define-public (withdraw-royalties)
    (let
        (
            (withdrawal-data (get-pending-withdrawal tx-sender))
            (amount (get amount withdrawal-data))
        )
        (asserts! (> amount u0) err-insufficient-funds)
        
        ;; Reset pending withdrawal
        (map-set pending-withdrawals
            { user: tx-sender }
            { amount: u0 }
        )
        
        ;; Transfer STX to user
        (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
        
        (ok amount)
    )
)

;; Update platform fee (owner only)
(define-public (update-platform-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= new-fee u20) err-invalid-percentage) ;; Max 20%
        (var-set platform-fee-percentage new-fee)
        (ok true)
    )
)

;; Deactivate content (creator only)
(define-public (deactivate-content (content-id uint))
    (let
        (
            (content (unwrap! (map-get? content-registry { content-id: content-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get creator content)) err-unauthorized)
        (map-set content-registry
            { content-id: content-id }
            (merge content { active: false })
        )
        (ok true)
    )
)