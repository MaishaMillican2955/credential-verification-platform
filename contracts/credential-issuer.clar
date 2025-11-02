;; credential-issuer contract
;; Issues verifiable credentials with cryptographic signatures and manages revocations

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-credential-not-found (err u102))
(define-constant err-already-revoked (err u103))
(define-constant err-invalid-credential (err u104))
(define-constant err-issuer-not-found (err u105))
(define-constant err-issuer-exists (err u106))
(define-constant err-issuer-not-active (err u107))

;; Data Variables
(define-data-var credential-nonce uint u0)
(define-data-var issuer-nonce uint u0)

;; Data Maps
(define-map issuers
    principal
    {
        name: (string-ascii 100),
        active: bool,
        issued-count: uint,
        registration-block: uint
    }
)

(define-map credentials
    uint
    {
        issuer: principal,
        recipient: principal,
        credential-type: (string-ascii 50),
        credential-hash: (buff 32),
        issue-date: uint,
        expiry-date: (optional uint),
        revoked: bool,
        metadata: (string-ascii 200)
    }
)

(define-map credential-revocations
    uint
    {
        revoked-by: principal,
        revocation-date: uint,
        reason: (string-ascii 200)
    }
)

(define-map recipient-credentials
    { recipient: principal, index: uint }
    uint
)

(define-map recipient-credential-count
    principal
    uint
)

;; Private Functions
(define-private (is-issuer (address principal))
    (match (map-get? issuers address)
        issuer-data (get active issuer-data)
        false
    )
)

;; Public Functions

;; Register a new issuer
(define-public (register-issuer (issuer principal) (name (string-ascii 100)))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-none (map-get? issuers issuer)) err-issuer-exists)
        (map-set issuers issuer {
            name: name,
            active: true,
            issued-count: u0,
            registration-block: stacks-block-height
        })
        (var-set issuer-nonce (+ (var-get issuer-nonce) u1))
        (ok true)
    )
)

;; Deactivate an issuer
(define-public (deactivate-issuer (issuer principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (match (map-get? issuers issuer)
            issuer-data
            (begin
                (map-set issuers issuer (merge issuer-data { active: false }))
                (ok true)
            )
            err-issuer-not-found
        )
    )
)

;; Reactivate an issuer
(define-public (reactivate-issuer (issuer principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (match (map-get? issuers issuer)
            issuer-data
            (begin
                (map-set issuers issuer (merge issuer-data { active: true }))
                (ok true)
            )
            err-issuer-not-found
        )
    )
)

;; Issue a new credential
(define-public (issue-credential
    (recipient principal)
    (credential-type (string-ascii 50))
    (credential-hash (buff 32))
    (expiry-date (optional uint))
    (metadata (string-ascii 200))
)
    (let
        (
            (credential-id (var-get credential-nonce))
            (issuer tx-sender)
        )
        (asserts! (is-issuer issuer) err-not-authorized)
        (match (map-get? issuers issuer)
            issuer-data
            (begin
                (asserts! (get active issuer-data) err-issuer-not-active)
                (map-set credentials credential-id {
                    issuer: issuer,
                    recipient: recipient,
                    credential-type: credential-type,
                    credential-hash: credential-hash,
                    issue-date: stacks-block-height,
                    expiry-date: expiry-date,
                    revoked: false,
                    metadata: metadata
                })
                (let
                    (
                        (recipient-count (default-to u0 (map-get? recipient-credential-count recipient)))
                    )
                    (map-set recipient-credentials
                        { recipient: recipient, index: recipient-count }
                        credential-id
                    )
                    (map-set recipient-credential-count recipient (+ recipient-count u1))
                )
                (map-set issuers issuer (merge issuer-data {
                    issued-count: (+ (get issued-count issuer-data) u1)
                }))
                (var-set credential-nonce (+ credential-id u1))
                (ok credential-id)
            )
            err-issuer-not-found
        )
    )
)

;; Revoke a credential
(define-public (revoke-credential (credential-id uint) (reason (string-ascii 200)))
    (match (map-get? credentials credential-id)
        credential-data
        (begin
            (asserts! (is-eq tx-sender (get issuer credential-data)) err-not-authorized)
            (asserts! (not (get revoked credential-data)) err-already-revoked)
            (map-set credentials credential-id (merge credential-data { revoked: true }))
            (map-set credential-revocations credential-id {
                revoked-by: tx-sender,
                revocation-date: stacks-block-height,
                reason: reason
            })
            (ok true)
        )
        err-credential-not-found
    )
)

;; Read-only Functions

;; Get credential details
(define-read-only (get-credential (credential-id uint))
    (map-get? credentials credential-id)
)

;; Get issuer details
(define-read-only (get-issuer (issuer principal))
    (map-get? issuers issuer)
)

;; Get revocation details
(define-read-only (get-revocation-info (credential-id uint))
    (map-get? credential-revocations credential-id)
)

;; Verify if credential is valid
(define-read-only (is-credential-valid (credential-id uint))
    (match (map-get? credentials credential-id)
        credential-data
        (ok (and
            (not (get revoked credential-data))
            (match (get expiry-date credential-data)
                expiry (< stacks-block-height expiry)
                true
            )
        ))
        err-credential-not-found
    )
)

;; Get credential by recipient and index
(define-read-only (get-recipient-credential (recipient principal) (index uint))
    (match (map-get? recipient-credentials { recipient: recipient, index: index })
        credential-id (map-get? credentials credential-id)
        none
    )
)

;; Get total credentials for recipient
(define-read-only (get-recipient-credential-count (recipient principal))
    (ok (default-to u0 (map-get? recipient-credential-count recipient)))
)

;; Get total credentials issued
(define-read-only (get-total-credentials)
    (ok (var-get credential-nonce))
)

;; Get total issuers
(define-read-only (get-total-issuers)
    (ok (var-get issuer-nonce))
)

;; Check if address is authorized issuer
(define-read-only (check-issuer-status (address principal))
    (ok (is-issuer address))
)

