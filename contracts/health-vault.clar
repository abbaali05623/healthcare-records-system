;; Health Vault Smart Contract
;; Secure, interoperable patient health records system with privacy controls
;; and authorized access management for healthcare providers

;; Constants
(define-constant ERR-NOT-FOUND (err u404))
(define-constant ERR-UNAUTHORIZED (err u401))
(define-constant ERR-INVALID-INPUT (err u422))
(define-constant ERR-PATIENT-EXISTS (err u409))
(define-constant ERR-ACCESS-DENIED (err u403))
(define-constant ERR-RECORD-EXISTS (err u410))
(define-constant ERR-INVALID-PROVIDER (err u411))
(define-constant ERR-CONSENT-REQUIRED (err u412))
(define-constant ERR-EMERGENCY-ONLY (err u413))

(define-constant CONTRACT-OWNER tx-sender)
(define-constant MAX-EMERGENCY-CONTACTS u3)
(define-constant MAX-RECORD-TYPES u10)

;; Record types for medical data classification
(define-constant RECORD-TYPES 
  (list 
    "general"
    "diagnosis"
    "treatment"
    "medication"
    "lab-results"
    "imaging"
    "surgery"
    "emergency"
    "mental-health"
    "genetic"
  )
)

;; Data Structures

;; Patient registry - main patient information
(define-map patients
  { patient-id: uint }
  {
    patient-address: principal,
    created-timestamp: uint,
    last-updated: uint,
    is-active: bool,
    total-records: uint,
    emergency-access-enabled: bool
  }
)

;; Patient emergency contacts
(define-map emergency-contacts
  { patient-id: uint, contact-index: uint }
  {
    contact-address: principal,
    relationship: (string-ascii 50),
    can-access-records: bool
  }
)

;; Medical records - encrypted health data
(define-map medical-records
  { record-id: uint }
  {
    patient-id: uint,
    provider: principal,
    record-type: (string-ascii 15),
    record-hash: (buff 32),
    timestamp: uint,
    is-emergency: bool,
    is-encrypted: bool,
    metadata: (string-ascii 200)
  }
)

;; Provider access permissions
(define-map provider-access
  { patient-id: uint, provider: principal }
  {
    is-authorized: bool,
    access-level: (string-ascii 20),
    granted-timestamp: uint,
    expiry-timestamp: (optional uint),
    granted-by: principal
  }
)

;; Access audit trail
(define-map access-logs
  { log-id: uint }
  {
    patient-id: uint,
    accessor: principal,
    record-id: (optional uint),
    access-type: (string-ascii 20),
    timestamp: uint,
    was-emergency: bool
  }
)

;; Healthcare provider registry
(define-map healthcare-providers
  { provider: principal }
  {
    is-verified: bool,
    provider-name: (string-ascii 100),
    specialization: (string-ascii 50),
    license-number: (string-ascii 50),
    registration-timestamp: uint
  }
)

;; Global counters
(define-data-var next-patient-id uint u1)
(define-data-var next-record-id uint u1)
(define-data-var next-log-id uint u1)
(define-data-var total-patients uint u0)

;; Private Functions

;; Check if provider has access to patient records
(define-private (has-provider-access (patient-id uint) (provider principal))
  (let
    (
      (access-info (map-get? provider-access { patient-id: patient-id, provider: provider }))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    (match access-info
      access-data
      (let
        (
          (is-authorized (get is-authorized access-data))
          (expiry (get expiry-timestamp access-data))
        )
        (and 
          is-authorized
          (match expiry
            exp-time (<= current-time exp-time)
            true
          )
        )
      )
      false
    )
  )
)

;; Check if accessor is patient or has emergency access
(define-private (can-access-patient-data (patient-id uint) (accessor principal))
  (let
    (
      (patient (map-get? patients { patient-id: patient-id }))
    )
    (match patient
      patient-data
      (or 
        (is-eq accessor (get patient-address patient-data))
        (has-provider-access patient-id accessor)
        (is-emergency-contact patient-id accessor)
        (is-eq accessor CONTRACT-OWNER)
      )
      false
    )
  )
)

;; Check if accessor is emergency contact
(define-private (is-emergency-contact (patient-id uint) (accessor principal))
  (let
    (
      (contact-0 (map-get? emergency-contacts { patient-id: patient-id, contact-index: u0 }))
      (contact-1 (map-get? emergency-contacts { patient-id: patient-id, contact-index: u1 }))
      (contact-2 (map-get? emergency-contacts { patient-id: patient-id, contact-index: u2 }))
    )
    (or
      (match contact-0 contact (and (is-eq accessor (get contact-address contact)) (get can-access-records contact)) false)
      (match contact-1 contact (and (is-eq accessor (get contact-address contact)) (get can-access-records contact)) false)
      (match contact-2 contact (and (is-eq accessor (get contact-address contact)) (get can-access-records contact)) false)
    )
  )
)

;; Log access attempt
(define-private (log-access (patient-id uint) (accessor principal) (record-id (optional uint)) (access-type (string-ascii 20)) (was-emergency bool))
  (let
    (
      (log-id (var-get next-log-id))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    (map-set access-logs
      { log-id: log-id }
      {
        patient-id: patient-id,
        accessor: accessor,
        record-id: record-id,
        access-type: access-type,
        timestamp: current-time,
        was-emergency: was-emergency
      }
    )
    (var-set next-log-id (+ log-id u1))
    log-id
  )
)

;; Public Functions

;; Create new patient health record
(define-public (create-patient-record (emergency-access-enabled bool))
  (let
    (
      (patient-id (var-get next-patient-id))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    (asserts! (is-none (map-get? patients { patient-id: patient-id })) ERR-PATIENT-EXISTS)
    
    ;; Create patient record
    (map-set patients
      { patient-id: patient-id }
      {
        patient-address: tx-sender,
        created-timestamp: current-time,
        last-updated: current-time,
        is-active: true,
        total-records: u0,
        emergency-access-enabled: emergency-access-enabled
      }
    )
    
    ;; Log patient creation
    (log-access patient-id tx-sender none "patient-created" false)
    
    ;; Update counters
    (var-set next-patient-id (+ patient-id u1))
    (var-set total-patients (+ (var-get total-patients) u1))
    
    (ok patient-id)
  )
)

;; Add medical record to patient
(define-public (add-medical-record
    (patient-id uint)
    (record-type (string-ascii 15))
    (record-hash (buff 32))
    (is-emergency bool)
    (metadata (string-ascii 200))
  )
  (let
    (
      (record-id (var-get next-record-id))
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) ERR-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    (asserts! (get is-active patient) ERR-ACCESS-DENIED)
    (asserts! (can-access-patient-data patient-id tx-sender) ERR-UNAUTHORIZED)
    (asserts! (> (len record-type) u0) ERR-INVALID-INPUT)
    
    ;; Create medical record
    (map-set medical-records
      { record-id: record-id }
      {
        patient-id: patient-id,
        provider: tx-sender,
        record-type: record-type,
        record-hash: record-hash,
        timestamp: current-time,
        is-emergency: is-emergency,
        is-encrypted: true,
        metadata: metadata
      }
    )
    
    ;; Update patient record count
    (map-set patients
      { patient-id: patient-id }
      (merge patient {
        total-records: (+ (get total-records patient) u1),
        last-updated: current-time
      })
    )
    
    ;; Log record addition
    (log-access patient-id tx-sender (some record-id) "record-added" is-emergency)
    
    ;; Update record counter
    (var-set next-record-id (+ record-id u1))
    
    (ok record-id)
  )
)

;; Grant provider access to patient records
(define-public (grant-provider-access
    (patient-id uint)
    (provider principal)
    (access-level (string-ascii 20))
    (expiry-timestamp (optional uint))
  )
  (let
    (
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) ERR-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    (asserts! (is-eq tx-sender (get patient-address patient)) ERR-UNAUTHORIZED)
    (asserts! (get is-active patient) ERR-ACCESS-DENIED)
    (asserts! (is-some (map-get? healthcare-providers { provider: provider })) ERR-INVALID-PROVIDER)
    
    ;; Grant access
    (map-set provider-access
      { patient-id: patient-id, provider: provider }
      {
        is-authorized: true,
        access-level: access-level,
        granted-timestamp: current-time,
        expiry-timestamp: expiry-timestamp,
        granted-by: tx-sender
      }
    )
    
    ;; Log access grant
    (log-access patient-id tx-sender none "access-granted" false)
    
    (ok true)
  )
)

;; Revoke provider access
(define-public (revoke-provider-access (patient-id uint) (provider principal))
  (let
    (
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get patient-address patient)) ERR-UNAUTHORIZED)
    (asserts! (get is-active patient) ERR-ACCESS-DENIED)
    
    ;; Revoke access
    (map-delete provider-access { patient-id: patient-id, provider: provider })
    
    ;; Log access revocation
    (log-access patient-id tx-sender none "access-revoked" false)
    
    (ok true)
  )
)

;; Add emergency contact
(define-public (add-emergency-contact
    (patient-id uint)
    (contact-index uint)
    (contact-address principal)
    (relationship (string-ascii 50))
    (can-access-records bool)
  )
  (let
    (
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get patient-address patient)) ERR-UNAUTHORIZED)
    (asserts! (< contact-index MAX-EMERGENCY-CONTACTS) ERR-INVALID-INPUT)
    (asserts! (> (len relationship) u0) ERR-INVALID-INPUT)
    
    ;; Add emergency contact
    (map-set emergency-contacts
      { patient-id: patient-id, contact-index: contact-index }
      {
        contact-address: contact-address,
        relationship: relationship,
        can-access-records: can-access-records
      }
    )
    
    ;; Log emergency contact addition
    (log-access patient-id tx-sender none "emergency-added" false)
    
    (ok true)
  )
)

;; Register healthcare provider
(define-public (register-healthcare-provider
    (provider-name (string-ascii 100))
    (specialization (string-ascii 50))
    (license-number (string-ascii 50))
  )
  (let
    (
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    (asserts! (> (len provider-name) u0) ERR-INVALID-INPUT)
    (asserts! (> (len license-number) u0) ERR-INVALID-INPUT)
    
    ;; Register provider
    (map-set healthcare-providers
      { provider: tx-sender }
      {
        is-verified: false, ;; Requires manual verification
        provider-name: provider-name,
        specialization: specialization,
        license-number: license-number,
        registration-timestamp: current-time
      }
    )
    
    (ok true)
  )
)

;; Read-only Functions

;; Get patient information
(define-read-only (get-patient (patient-id uint))
  (let
    (
      (patient (map-get? patients { patient-id: patient-id }))
    )
    (if (can-access-patient-data patient-id tx-sender)
      patient
      none
    )
  )
)

;; Get medical record (if authorized)
(define-read-only (get-medical-record (record-id uint))
  (let
    (
      (record (map-get? medical-records { record-id: record-id }))
    )
    (match record
      record-data
      (if (can-access-patient-data (get patient-id record-data) tx-sender)
        (some record-data)
        none
      )
      none
    )
  )
)

;; Get provider access status
(define-read-only (get-provider-access (patient-id uint) (provider principal))
  (map-get? provider-access { patient-id: patient-id, provider: provider })
)

;; Get emergency contact
(define-read-only (get-emergency-contact (patient-id uint) (contact-index uint))
  (let
    (
      (patient (map-get? patients { patient-id: patient-id }))
    )
    (if (can-access-patient-data patient-id tx-sender)
      (map-get? emergency-contacts { patient-id: patient-id, contact-index: contact-index })
      none
    )
  )
)

;; Get access log
(define-read-only (get-access-log (log-id uint))
  (map-get? access-logs { log-id: log-id })
)

;; Get healthcare provider info
(define-read-only (get-healthcare-provider (provider principal))
  (map-get? healthcare-providers { provider: provider })
)

;; Get total patients count
(define-read-only (get-total-patients)
  (var-get total-patients)
)

;; Verify patient access for caller
(define-read-only (verify-patient-access (patient-id uint))
  (ok {
    can-access: (can-access-patient-data patient-id tx-sender),
    is-patient: (match (map-get? patients { patient-id: patient-id })
      patient (is-eq tx-sender (get patient-address patient))
      false
    ),
    is-provider: (has-provider-access patient-id tx-sender),
    is-emergency-contact: (is-emergency-contact patient-id tx-sender)
  })
)
