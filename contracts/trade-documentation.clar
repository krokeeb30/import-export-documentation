;; Trade Documentation Smart Contract
;; Manages shipping documents, customs declarations, and compliance verification

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-STATUS (err u103))
(define-constant ERR-NOT-AUTHORIZED (err u104))
(define-constant ERR-INVALID-DOCUMENT (err u105))
(define-constant ERR-EXPIRED-DOCUMENT (err u106))

;; Document Status Constants
(define-constant STATUS-PENDING u0)
(define-constant STATUS-VERIFIED u1)
(define-constant STATUS-APPROVED u2)
(define-constant STATUS-REJECTED u3)
(define-constant STATUS-CLEARED u4)

;; Document Types
(define-constant DOC-TYPE-BILL-OF-LADING u1)
(define-constant DOC-TYPE-CERTIFICATE-OF-ORIGIN u2)
(define-constant DOC-TYPE-COMMERCIAL-INVOICE u3)
(define-constant DOC-TYPE-CUSTOMS-DECLARATION u4)
(define-constant DOC-TYPE-PACKING-LIST u5)

;; Data Variables
(define-data-var document-counter uint u0)
(define-data-var customs-counter uint u0)
(define-data-var next-shipment-id uint u1)

;; Data Maps
(define-map documents
    { document-id: uint }
    {
        document-type: uint,
        shipment-id: uint,
        issuer: principal,
        document-hash: (buff 32),
        issue-date: uint,
        expiry-date: uint,
        status: uint,
        metadata: (string-ascii 256)
    }
)

(define-map shipments
    { shipment-id: uint }
    {
        exporter: principal,
        importer: principal,
        origin-country: (string-ascii 64),
        destination-country: (string-ascii 64),
        goods-description: (string-ascii 256),
        value: uint,
        weight: uint,
        created-date: uint,
        status: uint,
        customs-cleared: bool
    }
)

(define-map customs-declarations
    { customs-id: uint }
    {
        shipment-id: uint,
        declarant: principal,
        declaration-hash: (buff 32),
        declared-value: uint,
        duty-amount: uint,
        tax-amount: uint,
        submission-date: uint,
        processing-status: uint,
        officer: (optional principal)
    }
)

(define-map document-verifiers
    { document-id: uint }
    { verifier: principal, verification-date: uint, notes: (string-ascii 256) }
)

(define-map authorized-verifiers principal bool)
(define-map authorized-customs-officers principal bool)

;; Authorization functions
(define-public (add-verifier (verifier principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
        (ok (map-set authorized-verifiers verifier true))
    )
)

(define-public (add-customs-officer (officer principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
        (ok (map-set authorized-customs-officers officer true))
    )
)

;; Helper functions
(define-read-only (is-authorized-verifier (verifier principal))
    (default-to false (map-get? authorized-verifiers verifier))
)

(define-read-only (is-authorized-customs-officer (officer principal))
    (default-to false (map-get? authorized-customs-officers officer))
)

(define-private (increment-document-counter)
    (let ((current (var-get document-counter)))
        (var-set document-counter (+ current u1))
        (+ current u1)
    )
)

(define-private (increment-customs-counter)
    (let ((current (var-get customs-counter)))
        (var-set customs-counter (+ current u1))
        (+ current u1)
    )
)

;; Shipment Management
(define-public (create-shipment
    (importer principal)
    (origin-country (string-ascii 64))
    (destination-country (string-ascii 64))
    (goods-description (string-ascii 256))
    (value uint)
    (weight uint))
    (let ((shipment-id (var-get next-shipment-id)))
        (map-set shipments
            { shipment-id: shipment-id }
            {
                exporter: tx-sender,
                importer: importer,
                origin-country: origin-country,
                destination-country: destination-country,
                goods-description: goods-description,
                value: value,
                weight: weight,
                created-date: stacks-block-height,
                status: STATUS-PENDING,
                customs-cleared: false
            }
        )
        (var-set next-shipment-id (+ shipment-id u1))
        (ok shipment-id)
    )
)

;; Document Management
(define-public (register-document
    (document-type uint)
    (shipment-id uint)
    (document-hash (buff 32))
    (expiry-date uint)
    (metadata (string-ascii 256)))
    (let ((document-id (increment-document-counter)))
        (asserts! (is-some (map-get? shipments { shipment-id: shipment-id })) ERR-NOT-FOUND)
        (asserts! (<= document-type DOC-TYPE-PACKING-LIST) ERR-INVALID-DOCUMENT)
        (asserts! (> expiry-date stacks-block-height) ERR-EXPIRED-DOCUMENT)
        
        (map-set documents
            { document-id: document-id }
            {
                document-type: document-type,
                shipment-id: shipment-id,
                issuer: tx-sender,
                document-hash: document-hash,
                issue-date: stacks-block-height,
                expiry-date: expiry-date,
                status: STATUS-PENDING,
                metadata: metadata
            }
        )
        (ok document-id)
    )
)

(define-public (verify-document (document-id uint) (notes (string-ascii 256)))
    (let ((document (unwrap! (map-get? documents { document-id: document-id }) ERR-NOT-FOUND)))
        (asserts! (is-authorized-verifier tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status document) STATUS-PENDING) ERR-INVALID-STATUS)
        (asserts! (< stacks-block-height (get expiry-date document)) ERR-EXPIRED-DOCUMENT)
        
        (map-set documents
            { document-id: document-id }
            (merge document { status: STATUS-VERIFIED })
        )
        
        (map-set document-verifiers
            { document-id: document-id }
            { verifier: tx-sender, verification-date: stacks-block-height, notes: notes }
        )
        (ok true)
    )
)

;; Customs Declaration Management
(define-public (submit-customs-declaration
    (shipment-id uint)
    (declaration-hash (buff 32))
    (declared-value uint)
    (duty-amount uint)
    (tax-amount uint))
    (let ((customs-id (increment-customs-counter)))
        (asserts! (is-some (map-get? shipments { shipment-id: shipment-id })) ERR-NOT-FOUND)
        
        (map-set customs-declarations
            { customs-id: customs-id }
            {
                shipment-id: shipment-id,
                declarant: tx-sender,
                declaration-hash: declaration-hash,
                declared-value: declared-value,
                duty-amount: duty-amount,
                tax-amount: tax-amount,
                submission-date: stacks-block-height,
                processing-status: STATUS-PENDING,
                officer: none
            }
        )
        (ok customs-id)
    )
)

(define-public (process-customs-declaration (customs-id uint) (new-status uint))
    (let ((declaration (unwrap! (map-get? customs-declarations { customs-id: customs-id }) ERR-NOT-FOUND)))
        (asserts! (is-authorized-customs-officer tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (<= new-status STATUS-CLEARED) ERR-INVALID-STATUS)
        
        (map-set customs-declarations
            { customs-id: customs-id }
            (merge declaration { 
                processing-status: new-status,
                officer: (some tx-sender)
            })
        )
        
        ;; If approved, update shipment customs status
        (if (is-eq new-status STATUS-APPROVED)
            (match (map-get? shipments { shipment-id: (get shipment-id declaration) })
                shipment (map-set shipments
                    { shipment-id: (get shipment-id declaration) }
                    (merge shipment { customs-cleared: true, status: STATUS-CLEARED })
                )
                false
            )
            true
        )
        (ok true)
    )
)

;; Compliance Check
(define-public (check-compliance (shipment-id uint))
    (let ((shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) ERR-NOT-FOUND)))
        (let (
            (required-docs (list DOC-TYPE-BILL-OF-LADING DOC-TYPE-COMMERCIAL-INVOICE DOC-TYPE-CERTIFICATE-OF-ORIGIN))
            (all-docs-verified (fold check-document-status required-docs true))
        )
            (if (and all-docs-verified (get customs-cleared shipment))
                (ok true)
                (ok false)
            )
        )
    )
)

(define-private (check-document-status (doc-type uint) (acc bool))
    (if (not acc)
        false
        (let ((document-exists (is-some (get-document-by-type-and-shipment doc-type u1))))
            document-exists
        )
    )
)

;; Read-only functions
(define-read-only (get-document (document-id uint))
    (map-get? documents { document-id: document-id })
)

(define-read-only (get-shipment (shipment-id uint))
    (map-get? shipments { shipment-id: shipment-id })
)

(define-read-only (get-customs-declaration (customs-id uint))
    (map-get? customs-declarations { customs-id: customs-id })
)

(define-read-only (get-document-verifier (document-id uint))
    (map-get? document-verifiers { document-id: document-id })
)

(define-read-only (get-document-by-type-and-shipment (doc-type uint) (shipment-id uint))
    ;; This would normally require iteration - simplified for this implementation
    none
)

(define-read-only (get-document-count)
    (var-get document-counter)
)

(define-read-only (get-customs-count)
    (var-get customs-counter)
)

(define-read-only (get-next-shipment-id)
    (var-get next-shipment-id)
)

;; title: trade-documentation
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

