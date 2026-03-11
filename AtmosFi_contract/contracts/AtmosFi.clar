;; AtmosFi - Weather Derivative Positions
;; Synthesizes weather derivative positions spanning temperature swings,
;; precipitation events, and catastrophe triggers on the Stacks blockchain.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-AUTHORIZED          (err u100))
(define-constant ERR-INVALID-PARAMS          (err u101))
(define-constant ERR-POSITION-NOT-FOUND      (err u102))
(define-constant ERR-MARKET-NOT-FOUND        (err u103))
(define-constant ERR-MARKET-CLOSED           (err u104))
(define-constant ERR-MARKET-NOT-SETTLED      (err u105))
(define-constant ERR-MARKET-ALREADY-SETTLED  (err u106))
(define-constant ERR-INSUFFICIENT-FUNDS      (err u107))
(define-constant ERR-POSITION-ALREADY-EXISTS (err u108))
(define-constant ERR-INVALID-SIDE            (err u109))
(define-constant ERR-ZERO-AMOUNT             (err u110))
(define-constant ERR-POSITION-EXPIRED        (err u111))
(define-constant ERR-NOT-ORACLE              (err u112))
(define-constant ERR-ORACLE-ALREADY-SET      (err u113))
(define-constant ERR-CLAIM-ALREADY-PROCESSED (err u114))
(define-constant ERR-MARKET-STILL-OPEN       (err u115))
(define-constant ERR-INVALID-MARKET-TYPE     (err u116))

;; Market types
(define-constant MARKET-TYPE-TEMPERATURE   u1) ;; Temperature swing (above/below threshold)
(define-constant MARKET-TYPE-PRECIPITATION u2) ;; Precipitation event (cumulative mm)
(define-constant MARKET-TYPE-CATASTROPHE   u3) ;; Catastrophe trigger (binary event)

;; Position sides
(define-constant SIDE-LONG  u1) ;; Bet outcome exceeds threshold
(define-constant SIDE-SHORT u2) ;; Bet outcome stays below threshold

;; Market status
(define-constant STATUS-OPEN     u1)
(define-constant STATUS-CLOSED   u2)
(define-constant STATUS-SETTLED  u3)
(define-constant STATUS-DISPUTED u4)

;; Precision factor (6 decimal places)
(define-constant PRECISION u1000000)

;; Protocol fee: 1.5% (expressed as basis points out of 10000)
(define-constant PROTOCOL-FEE-BPS u150)

;; Maximum oracle delay: ~1 week in blocks (assuming ~10 min blocks)
(define-constant MAX-ORACLE-DELAY u1008)

;; ============================================================
;; DATA VARS
;; ============================================================

(define-data-var next-market-id   uint u1)
(define-data-var next-position-id uint u1)
(define-data-var treasury-balance uint u0)
(define-data-var oracle-address principal CONTRACT-OWNER)
(define-data-var contract-paused bool false)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Weather derivative market
(define-map markets
  { market-id: uint }
  {
    creator: principal,
    market-type: uint,                ;; MARKET-TYPE-* constant
    location-code: (string-ascii 16), ;; e.g. "NYC", "LON-HEATHROW"
    description: (string-ascii 128),
    strike-value: uint,               ;; threshold value (PRECISION-scaled)
    observation-start: uint,          ;; stacks block height
    observation-end: uint,            ;; stacks block height
    settlement-deadline: uint,        ;; stacks block height (must settle by)
    total-long-collateral: uint,
    total-short-collateral: uint,
    status: uint,                     ;; STATUS-* constant
    settled-outcome: uint,            ;; actual observed value (PRECISION-scaled), set on settlement
    long-payout-per-unit: uint,       ;; computed at settlement
    short-payout-per-unit: uint,
    created-at-block: uint
  }
)

;; Individual derivative positions
(define-map positions
  { position-id: uint }
  {
    owner: principal,
    market-id: uint,
    side: uint,          ;; SIDE-LONG or SIDE-SHORT
    collateral: uint,    ;; STX in microSTX (net of fee)
    units: uint,         ;; position size in PRECISION units
    claimed: bool,
    opened-at-block: uint
  }
)

;; Index: owner -> list of position IDs (up to 50 per owner)
(define-map owner-positions
  { owner: principal }
  { position-ids: (list 50 uint) }
)

;; Index: market -> list of position IDs (up to 200 per market)
(define-map market-positions
  { market-id: uint }
  { position-ids: (list 200 uint) }
)

;; Catastrophe event registry (used for CAT markets)
(define-map catastrophe-events
  { market-id: uint }
  {
    event-name: (string-ascii 64),
    min-severity: uint, ;; 0-100 scale (PRECISION-scaled)
    triggered: bool
  }
)

;; Oracle data submissions
(define-map oracle-reports
  { market-id: uint }
  {
    reporter: principal,
    reported-value: uint, ;; PRECISION-scaled
    report-block: uint,
    finalized: bool
  }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-oracle)
  (is-eq tx-sender (var-get oracle-address))
)

(define-private (not-paused)
  (not (var-get contract-paused))
)

(define-private (calc-fee (amount uint))
  (/ (* amount PROTOCOL-FEE-BPS) u10000)
)

(define-private (calc-units (collateral uint))
  ;; 1 unit = 1 microSTX of collateral, scaled by PRECISION
  (* collateral PRECISION)
)

(define-private (min-uint (a uint) (b uint))
  (if (<= a b) a b)
)

(define-private (max-uint (a uint) (b uint))
  (if (>= a b) a b)
)

;; Append a position ID to a list capped at 50
(define-private (append-position-id-50
    (lst (list 50 uint))
    (new-id uint))
  (unwrap-panic (as-max-len? (append lst new-id) u50))
)

;; Append a position ID to a list capped at 200
(define-private (append-position-id-200
    (lst (list 200 uint))
    (new-id uint))
  (unwrap-panic (as-max-len? (append lst new-id) u200))
)

;; ============================================================
;; ADMIN FUNCTIONS
;; ============================================================

(define-public (set-oracle (new-oracle principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (var-set oracle-address new-oracle)
    (ok new-oracle)
  )
)

(define-public (set-paused (paused bool))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (var-set contract-paused paused)
    (ok paused)
  )
)

(define-public (withdraw-treasury (amount uint) (recipient principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (<= amount (var-get treasury-balance)) ERR-INSUFFICIENT-FUNDS)
    (var-set treasury-balance (- (var-get treasury-balance) amount))
    (stx-transfer? amount (as-contract tx-sender) recipient)
  )
)

;; ============================================================
;; MARKET CREATION
;; ============================================================

;; Create a temperature-swing derivative market.
;; strike-celsius is the threshold temperature * PRECISION (e.g., 30 deg C = u30000000).
;; Long positions pay out if observed average temperature >= strike.
(define-public (create-temperature-market
    (location-code (string-ascii 16))
    (description (string-ascii 128))
    (strike-celsius uint)
    (observation-start uint)
    (observation-end uint)
    (settlement-deadline uint))
  (let (
    (market-id (var-get next-market-id))
    (current-block stacks-block-height)
  )
    (asserts! (not-paused) ERR-NOT-AUTHORIZED)
    (asserts! (> observation-end observation-start) ERR-INVALID-PARAMS)
    (asserts! (>= observation-start current-block) ERR-INVALID-PARAMS)
    (asserts! (> settlement-deadline observation-end) ERR-INVALID-PARAMS)
    (asserts! (> strike-celsius u0) ERR-INVALID-PARAMS)

    (map-set markets { market-id: market-id }
      {
        creator: tx-sender,
        market-type: MARKET-TYPE-TEMPERATURE,
        location-code: location-code,
        description: description,
        strike-value: strike-celsius,
        observation-start: observation-start,
        observation-end: observation-end,
        settlement-deadline: settlement-deadline,
        total-long-collateral: u0,
        total-short-collateral: u0,
        status: STATUS-OPEN,
        settled-outcome: u0,
        long-payout-per-unit: u0,
        short-payout-per-unit: u0,
        created-at-block: current-block
      }
    )
    (map-set market-positions { market-id: market-id } { position-ids: (list) })
    (var-set next-market-id (+ market-id u1))
    (print {
      event: "market-created",
      market-id: market-id,
      market-type: MARKET-TYPE-TEMPERATURE,
      location-code: location-code,
      strike-value: strike-celsius
    })
    (ok market-id)
  )
)

;; Create a precipitation derivative market.
;; strike-mm is the cumulative rainfall threshold in mm * PRECISION.
;; Long positions pay out if observed cumulative precipitation >= strike.
(define-public (create-precipitation-market
    (location-code (string-ascii 16))
    (description (string-ascii 128))
    (strike-mm uint)
    (observation-start uint)
    (observation-end uint)
    (settlement-deadline uint))
  (let (
    (market-id (var-get next-market-id))
    (current-block stacks-block-height)
  )
    (asserts! (not-paused) ERR-NOT-AUTHORIZED)
    (asserts! (> observation-end observation-start) ERR-INVALID-PARAMS)
    (asserts! (>= observation-start current-block) ERR-INVALID-PARAMS)
    (asserts! (> settlement-deadline observation-end) ERR-INVALID-PARAMS)
    (asserts! (> strike-mm u0) ERR-INVALID-PARAMS)

    (map-set markets { market-id: market-id }
      {
        creator: tx-sender,
        market-type: MARKET-TYPE-PRECIPITATION,
        location-code: location-code,
        description: description,
        strike-value: strike-mm,
        observation-start: observation-start,
        observation-end: observation-end,
        settlement-deadline: settlement-deadline,
        total-long-collateral: u0,
        total-short-collateral: u0,
        status: STATUS-OPEN,
        settled-outcome: u0,
        long-payout-per-unit: u0,
        short-payout-per-unit: u0,
        created-at-block: current-block
      }
    )
    (map-set market-positions { market-id: market-id } { position-ids: (list) })
    (var-set next-market-id (+ market-id u1))
    (print {
      event: "market-created",
      market-id: market-id,
      market-type: MARKET-TYPE-PRECIPITATION,
      location-code: location-code,
      strike-value: strike-mm
    })
    (ok market-id)
  )
)

;; Create a catastrophe-trigger derivative market.
;; min-severity is the minimum severity score (0-100 scale) * PRECISION required to trigger.
;; Long positions pay out if a qualifying catastrophe event is observed.
(define-public (create-catastrophe-market
    (location-code (string-ascii 16))
    (description (string-ascii 128))
    (event-name (string-ascii 64))
    (min-severity uint)
    (observation-start uint)
    (observation-end uint)
    (settlement-deadline uint))
  (let (
    (market-id (var-get next-market-id))
    (current-block stacks-block-height)
  )
    (asserts! (not-paused) ERR-NOT-AUTHORIZED)
    (asserts! (> observation-end observation-start) ERR-INVALID-PARAMS)
    (asserts! (>= observation-start current-block) ERR-INVALID-PARAMS)
    (asserts! (> settlement-deadline observation-end) ERR-INVALID-PARAMS)
    (asserts! (<= min-severity (* u100 PRECISION)) ERR-INVALID-PARAMS)

    (map-set markets { market-id: market-id }
      {
        creator: tx-sender,
        market-type: MARKET-TYPE-CATASTROPHE,
        location-code: location-code,
        description: description,
        strike-value: min-severity,
        observation-start: observation-start,
        observation-end: observation-end,
        settlement-deadline: settlement-deadline,
        total-long-collateral: u0,
        total-short-collateral: u0,
        status: STATUS-OPEN,
        settled-outcome: u0,
        long-payout-per-unit: u0,
        short-payout-per-unit: u0,
        created-at-block: current-block
      }
    )
    (map-set catastrophe-events { market-id: market-id }
      {
        event-name: event-name,
        min-severity: min-severity,
        triggered: false
      }
    )
    (map-set market-positions { market-id: market-id } { position-ids: (list) })
    (var-set next-market-id (+ market-id u1))
    (print {
      event: "market-created",
      market-id: market-id,
      market-type: MARKET-TYPE-CATASTROPHE,
      location-code: location-code,
      event-name: event-name,
      min-severity: min-severity
    })
    (ok market-id)
  )
)

;; ============================================================
;; POSITION MANAGEMENT
;; ============================================================

;; Open a derivative position (long or short) on a weather market.
;; collateral is in microSTX. A 1.5% protocol fee is deducted automatically.
(define-public (open-position
    (market-id uint)
    (side uint)
    (collateral uint))
  (let (
    (position-id (var-get next-position-id))
    (current-block stacks-block-height)
    (market (unwrap! (map-get? markets { market-id: market-id }) ERR-MARKET-NOT-FOUND))
    (fee (calc-fee collateral))
    (net-collateral (- collateral fee))
    (units (calc-units net-collateral))
    (owner-pos-data (default-to { position-ids: (list) }
                      (map-get? owner-positions { owner: tx-sender })))
    (market-pos-data (default-to { position-ids: (list) }
                       (map-get? market-positions { market-id: market-id })))
  )
    (asserts! (not-paused) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status market) STATUS-OPEN) ERR-MARKET-CLOSED)
    (asserts! (< current-block (get observation-end market)) ERR-MARKET-CLOSED)
    (asserts! (or (is-eq side SIDE-LONG) (is-eq side SIDE-SHORT)) ERR-INVALID-SIDE)
    (asserts! (> collateral u0) ERR-ZERO-AMOUNT)
    (asserts! (> collateral fee) ERR-INSUFFICIENT-FUNDS)

    ;; Transfer full collateral to contract
    (try! (stx-transfer? collateral tx-sender (as-contract tx-sender)))

    ;; Accumulate protocol fee in treasury
    (var-set treasury-balance (+ (var-get treasury-balance) fee))

    ;; Update market collateral totals (net of fee)
    (if (is-eq side SIDE-LONG)
      (map-set markets { market-id: market-id }
        (merge market { total-long-collateral: (+ (get total-long-collateral market) net-collateral) })
      )
      (map-set markets { market-id: market-id }
        (merge market { total-short-collateral: (+ (get total-short-collateral market) net-collateral) })
      )
    )

    ;; Write position record
    (map-set positions { position-id: position-id }
      {
        owner: tx-sender,
        market-id: market-id,
        side: side,
        collateral: net-collateral,
        units: units,
        claimed: false,
        opened-at-block: current-block
      }
    )

    ;; Update owner and market indexes
    (map-set owner-positions { owner: tx-sender }
      { position-ids: (append-position-id-50 (get position-ids owner-pos-data) position-id) }
    )
    (map-set market-positions { market-id: market-id }
      { position-ids: (append-position-id-200 (get position-ids market-pos-data) position-id) }
    )

    (var-set next-position-id (+ position-id u1))

    (print {
      event: "position-opened",
      position-id: position-id,
      market-id: market-id,
      owner: tx-sender,
      side: side,
      collateral: net-collateral,
      units: units
    })
    (ok position-id)
  )
)

;; Increase collateral on an existing open position.
;; additional-collateral is in microSTX; fee deducted automatically.
(define-public (add-collateral
    (position-id uint)
    (additional-collateral uint))
  (let (
    (current-block stacks-block-height)
    (pos (unwrap! (map-get? positions { position-id: position-id }) ERR-POSITION-NOT-FOUND))
    (market (unwrap! (map-get? markets { market-id: (get market-id pos) }) ERR-MARKET-NOT-FOUND))
    (fee (calc-fee additional-collateral))
    (net-add (- additional-collateral fee))
    (new-units (calc-units net-add))
  )
    (asserts! (not-paused) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq tx-sender (get owner pos)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status market) STATUS-OPEN) ERR-MARKET-CLOSED)
    (asserts! (< current-block (get observation-end market)) ERR-MARKET-CLOSED)
    (asserts! (> additional-collateral u0) ERR-ZERO-AMOUNT)
    (asserts! (not (get claimed pos)) ERR-CLAIM-ALREADY-PROCESSED)

    (try! (stx-transfer? additional-collateral tx-sender (as-contract tx-sender)))
    (var-set treasury-balance (+ (var-get treasury-balance) fee))

    (if (is-eq (get side pos) SIDE-LONG)
      (map-set markets { market-id: (get market-id pos) }
        (merge market { total-long-collateral: (+ (get total-long-collateral market) net-add) })
      )
      (map-set markets { market-id: (get market-id pos) }
        (merge market { total-short-collateral: (+ (get total-short-collateral market) net-add) })
      )
    )

    (map-set positions { position-id: position-id }
      (merge pos {
        collateral: (+ (get collateral pos) net-add),
        units: (+ (get units pos) new-units)
      })
    )

    (print {
      event: "collateral-added",
      position-id: position-id,
      added: net-add,
      new-total-collateral: (+ (get collateral pos) net-add)
    })
    (ok true)
  )
)

;; ============================================================
;; ORACLE & SETTLEMENT
;; ============================================================

;; Oracle submits the observed weather value for a market after observation ends.
;;   Temperature markets  : observed average temp * PRECISION (Celsius)
;;   Precipitation markets: observed cumulative mm * PRECISION
;;   Catastrophe markets  : severity score * PRECISION (0-100 scale)
(define-public (submit-oracle-report
    (market-id uint)
    (observed-value uint))
  (let (
    (current-block stacks-block-height)
    (market (unwrap! (map-get? markets { market-id: market-id }) ERR-MARKET-NOT-FOUND))
  )
    (asserts! (is-oracle) ERR-NOT-ORACLE)
    (asserts! (is-eq (get status market) STATUS-OPEN) ERR-MARKET-CLOSED)
    (asserts! (>= current-block (get observation-end market)) ERR-MARKET-STILL-OPEN)
    (asserts! (<= current-block (get settlement-deadline market)) ERR-POSITION-EXPIRED)

    (map-set oracle-reports { market-id: market-id }
      {
        reporter: tx-sender,
        reported-value: observed-value,
        report-block: current-block,
        finalized: false
      }
    )

    ;; For catastrophe markets, flip the triggered flag if severity >= threshold
    (if (is-eq (get market-type market) MARKET-TYPE-CATASTROPHE)
      (match (map-get? catastrophe-events { market-id: market-id })
        cat-event
          (map-set catastrophe-events { market-id: market-id }
            (merge cat-event {
              triggered: (>= observed-value (get min-severity cat-event))
            })
          )
        false
      )
      false
    )

    (print {
      event: "oracle-report-submitted",
      market-id: market-id,
      observed-value: observed-value,
      reporter: tx-sender
    })
    (ok true)
  )
)

;; Finalize settlement: compute per-unit payouts and mark market settled.
;; Permissionless - anyone can call this once an oracle report exists.
;; Winning side receives the full pool proportional to their units.
(define-public (settle-market (market-id uint))
  (let (
    (current-block stacks-block-height)
    (market (unwrap! (map-get? markets { market-id: market-id }) ERR-MARKET-NOT-FOUND))
    (report (unwrap! (map-get? oracle-reports { market-id: market-id }) ERR-MARKET-NOT-SETTLED))
    (observed-value (get reported-value report))
    (strike (get strike-value market))
    (total-long  (get total-long-collateral market))
    (total-short (get total-short-collateral market))
    (total-pool  (+ total-long total-short))
    ;; Long wins if observed value >= strike
    (long-wins (>= observed-value strike))
    (long-ppu  (if (and long-wins (> total-long u0))
                  (/ (* total-pool PRECISION) total-long)
                  u0))
    (short-ppu (if (and (not long-wins) (> total-short u0))
                  (/ (* total-pool PRECISION) total-short)
                  u0))
  )
    (asserts! (is-eq (get status market) STATUS-OPEN) ERR-MARKET-ALREADY-SETTLED)
    (asserts! (not (get finalized report)) ERR-MARKET-ALREADY-SETTLED)
    (asserts! (>= current-block (get observation-end market)) ERR-MARKET-STILL-OPEN)

    ;; Mark oracle report finalized to prevent re-settlement
    (map-set oracle-reports { market-id: market-id }
      (merge report { finalized: true })
    )

    ;; Update market with settlement data
    (map-set markets { market-id: market-id }
      (merge market {
        status: STATUS-SETTLED,
        settled-outcome: observed-value,
        long-payout-per-unit: long-ppu,
        short-payout-per-unit: short-ppu
      })
    )

    (print {
      event: "market-settled",
      market-id: market-id,
      observed-value: observed-value,
      strike: strike,
      long-wins: long-wins,
      long-payout-per-unit: long-ppu,
      short-payout-per-unit: short-ppu,
      total-pool: total-pool
    })
    (ok true)
  )
)

;; ============================================================
;; CLAIMING PAYOUTS
;; ============================================================

;; Claim payout for a winning settled position.
;; Payout = (position units * payout-per-unit) / PRECISION
(define-public (claim-payout (position-id uint))
  (let (
    (pos (unwrap! (map-get? positions { position-id: position-id }) ERR-POSITION-NOT-FOUND))
    (market (unwrap! (map-get? markets { market-id: (get market-id pos) }) ERR-MARKET-NOT-FOUND))
    (ppu (if (is-eq (get side pos) SIDE-LONG)
            (get long-payout-per-unit market)
            (get short-payout-per-unit market)))
    (gross-payout (/ (* (get units pos) ppu) PRECISION))
  )
    (asserts! (is-eq tx-sender (get owner pos)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status market) STATUS-SETTLED) ERR-MARKET-NOT-SETTLED)
    (asserts! (not (get claimed pos)) ERR-CLAIM-ALREADY-PROCESSED)
    (asserts! (> gross-payout u0) ERR-INSUFFICIENT-FUNDS)

    (map-set positions { position-id: position-id }
      (merge pos { claimed: true })
    )

    (try! (as-contract (stx-transfer? gross-payout tx-sender (get owner pos))))

    (print {
      event: "payout-claimed",
      position-id: position-id,
      owner: (get owner pos),
      market-id: (get market-id pos),
      payout: gross-payout
    })
    (ok gross-payout)
  )
)

;; Refund collateral when a market expires without oracle settlement.
;; Callable once the settlement-deadline block has passed and market is not settled.
(define-public (claim-expired-refund (position-id uint))
  (let (
    (current-block stacks-block-height)
    (pos (unwrap! (map-get? positions { position-id: position-id }) ERR-POSITION-NOT-FOUND))
    (market (unwrap! (map-get? markets { market-id: (get market-id pos) }) ERR-MARKET-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get owner pos)) ERR-NOT-AUTHORIZED)
    (asserts! (not (get claimed pos)) ERR-CLAIM-ALREADY-PROCESSED)
    (asserts! (not (is-eq (get status market) STATUS-SETTLED)) ERR-MARKET-ALREADY-SETTLED)
    (asserts! (> current-block (get settlement-deadline market)) ERR-MARKET-STILL-OPEN)

    (map-set positions { position-id: position-id }
      (merge pos { claimed: true })
    )

    (try! (as-contract (stx-transfer? (get collateral pos) tx-sender (get owner pos))))

    (print {
      event: "expired-refund",
      position-id: position-id,
      owner: (get owner pos),
      refund: (get collateral pos)
    })
    (ok (get collateral pos))
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

(define-read-only (get-market (market-id uint))
  (map-get? markets { market-id: market-id })
)

(define-read-only (get-position (position-id uint))
  (map-get? positions { position-id: position-id })
)

(define-read-only (get-oracle-report (market-id uint))
  (map-get? oracle-reports { market-id: market-id })
)

(define-read-only (get-catastrophe-event (market-id uint))
  (map-get? catastrophe-events { market-id: market-id })
)

(define-read-only (get-owner-positions (owner principal))
  (default-to { position-ids: (list) }
    (map-get? owner-positions { owner: owner }))
)

(define-read-only (get-market-positions (market-id uint))
  (default-to { position-ids: (list) }
    (map-get? market-positions { market-id: market-id }))
)

(define-read-only (get-treasury-balance)
  (var-get treasury-balance)
)

(define-read-only (get-oracle-address)
  (var-get oracle-address)
)

(define-read-only (get-next-market-id)
  (var-get next-market-id)
)

(define-read-only (get-next-position-id)
  (var-get next-position-id)
)

(define-read-only (is-paused)
  (var-get contract-paused)
)

;; Estimate payout for a position given a hypothetical settlement outcome.
;; Useful for front-end price discovery prior to oracle settlement.
(define-read-only (estimate-payout
    (position-id uint)
    (hypothetical-outcome uint))
  (match (map-get? positions { position-id: position-id })
    pos
      (match (map-get? markets { market-id: (get market-id pos) })
        market
          (let (
            (total-long  (get total-long-collateral market))
            (total-short (get total-short-collateral market))
            (total-pool  (+ total-long total-short))
            (strike      (get strike-value market))
            (long-wins   (>= hypothetical-outcome strike))
          )
            (if (is-eq (get side pos) SIDE-LONG)
              (if (and long-wins (> total-long u0))
                (ok (/ (* (get units pos) (/ (* total-pool PRECISION) total-long)) PRECISION))
                (ok u0))
              (if (and (not long-wins) (> total-short u0))
                (ok (/ (* (get units pos) (/ (* total-pool PRECISION) total-short)) PRECISION))
                (ok u0))
            )
          )
        ERR-MARKET-NOT-FOUND
      )
    ERR-POSITION-NOT-FOUND
  )
)

;; Return a rich summary of a market including pool composition ratios.
(define-read-only (get-market-summary (market-id uint))
  (match (map-get? markets { market-id: market-id })
    market
      (let (
        (total-long  (get total-long-collateral market))
        (total-short (get total-short-collateral market))
        (total-pool  (+ total-long total-short))
        ;; long-ratio: fraction of pool on the long side, PRECISION-scaled
        (long-ratio  (if (> total-pool u0)
                       (/ (* total-long PRECISION) total-pool)
                       u0))
      )
        (ok {
          market-id: market-id,
          market-type: (get market-type market),
          location-code: (get location-code market),
          description: (get description market),
          strike-value: (get strike-value market),
          status: (get status market),
          total-long-collateral: total-long,
          total-short-collateral: total-short,
          total-pool: total-pool,
          long-ratio-pct: long-ratio,
          observation-start: (get observation-start market),
          observation-end: (get observation-end market),
          settlement-deadline: (get settlement-deadline market),
          settled-outcome: (get settled-outcome market)
        })
      )
    ERR-MARKET-NOT-FOUND
  )
)
