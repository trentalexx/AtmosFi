# AtmosFi

On-chain weather derivative protocol built on the Stacks blockchain. AtmosFi synthesizes derivative positions spanning temperature swings, precipitation events, and catastrophe triggers, enabling permissionless hedging and speculation on real-world weather outcomes.

---

## Features

- Three market types: temperature, precipitation, and catastrophe
- Long and short positions backed by STX collateral
- 1.5% protocol fee collected at position open, routed to an on-chain treasury
- Oracle-submitted settlement values with a configurable deadline window
- Permissionless settlement finalization once an oracle report exists
- Proportional payout distribution: winning side captures the full pool
- Expired-market refunds when settlement deadline passes unsettled
- Read-only payout estimator for front-end price discovery
- Owner-gated pause switch and treasury withdrawal

---

## Contract Functions

### Admin

#### `set-oracle`
```
(set-oracle (new-oracle principal)) -> (response principal uint)
```
Sets the authorized oracle address. Only the contract owner can call this.

| Parameter | Type | Description |
|-----------|------|-------------|
| new-oracle | principal | Address that will be permitted to submit oracle reports |

---

#### `set-paused`
```
(set-paused (paused bool)) -> (response bool uint)
```
Pauses or unpauses all market and position interactions. Only the contract owner can call this.

| Parameter | Type | Description |
|-----------|------|-------------|
| paused | bool | true to pause, false to resume |

---

#### `withdraw-treasury`
```
(withdraw-treasury (amount uint) (recipient principal)) -> (response bool uint)
```
Transfers accumulated protocol fees from the contract treasury. Only the contract owner can call this.

| Parameter | Type | Description |
|-----------|------|-------------|
| amount | uint | Amount in microSTX to withdraw |
| recipient | principal | Destination address |

---

### Market Creation

#### `create-temperature-market`
```
(create-temperature-market
  (location-code (string-ascii 16))
  (description (string-ascii 128))
  (strike-celsius uint)
  (observation-start uint)
  (observation-end uint)
  (settlement-deadline uint)) -> (response uint uint)
```
Creates a temperature-swing derivative market. Long positions pay out when the observed average temperature meets or exceeds the strike.

| Parameter | Type | Description |
|-----------|------|-------------|
| location-code | string-ascii 16 | Location identifier, e.g. `"NYC"` or `"LON-HEATHROW"` |
| description | string-ascii 128 | Human-readable market description |
| strike-celsius | uint | Threshold temperature in degrees Celsius multiplied by 1,000,000 (e.g., 30 C = `u30000000`) |
| observation-start | uint | Stacks block height at which observation begins |
| observation-end | uint | Stacks block height at which observation ends |
| settlement-deadline | uint | Stacks block height by which the oracle must report |

Returns the new market ID.

---

#### `create-precipitation-market`
```
(create-precipitation-market
  (location-code (string-ascii 16))
  (description (string-ascii 128))
  (strike-mm uint)
  (observation-start uint)
  (observation-end uint)
  (settlement-deadline uint)) -> (response uint uint)
```
Creates a precipitation derivative market. Long positions pay out when observed cumulative rainfall meets or exceeds the strike.

| Parameter | Type | Description |
|-----------|------|-------------|
| location-code | string-ascii 16 | Location identifier |
| description | string-ascii 128 | Human-readable market description |
| strike-mm | uint | Cumulative rainfall threshold in millimetres multiplied by 1,000,000 |
| observation-start | uint | Stacks block height at which observation begins |
| observation-end | uint | Stacks block height at which observation ends |
| settlement-deadline | uint | Stacks block height by which the oracle must report |

Returns the new market ID.

---

#### `create-catastrophe-market`
```
(create-catastrophe-market
  (location-code (string-ascii 16))
  (description (string-ascii 128))
  (event-name (string-ascii 64))
  (min-severity uint)
  (observation-start uint)
  (observation-end uint)
  (settlement-deadline uint)) -> (response uint uint)
```
Creates a catastrophe-trigger derivative market. Long positions pay out when a qualifying event occurs with severity at or above the minimum threshold.

| Parameter | Type | Description |
|-----------|------|-------------|
| location-code | string-ascii 16 | Location identifier |
| description | string-ascii 128 | Human-readable market description |
| event-name | string-ascii 64 | Name of the catastrophe event being tracked |
| min-severity | uint | Minimum severity score on a 0-100 scale multiplied by 1,000,000 |
| observation-start | uint | Stacks block height at which observation begins |
| observation-end | uint | Stacks block height at which observation ends |
| settlement-deadline | uint | Stacks block height by which the oracle must report |

Returns the new market ID.

---

### Position Management

#### `open-position`
```
(open-position (market-id uint) (side uint) (collateral uint)) -> (response uint uint)
```
Opens a long or short derivative position on an active market. The 1.5% protocol fee is deducted from the submitted collateral before recording the net position size.

| Parameter | Type | Description |
|-----------|------|-------------|
| market-id | uint | ID of the target market |
| side | uint | `u1` for long (outcome >= strike), `u2` for short (outcome < strike) |
| collateral | uint | Gross collateral in microSTX; fee is deducted automatically |

Returns the new position ID.

---

#### `add-collateral`
```
(add-collateral (position-id uint) (additional-collateral uint)) -> (response bool uint)
```
Increases the collateral and unit size of an existing open position. The 1.5% fee applies to the additional amount. Can only be called by the position owner while the market is still open.

| Parameter | Type | Description |
|-----------|------|-------------|
| position-id | uint | ID of the position to top up |
| additional-collateral | uint | Additional gross collateral in microSTX |

---

### Oracle and Settlement

#### `submit-oracle-report`
```
(submit-oracle-report (market-id uint) (observed-value uint)) -> (response bool uint)
```
Submits the observed weather data for a market after the observation window closes. Callable only by the authorized oracle address. For catastrophe markets the triggered flag is set automatically based on the reported severity.

| Parameter | Type | Description |
|-----------|------|-------------|
| market-id | uint | ID of the market to report on |
| observed-value | uint | Observed measurement multiplied by 1,000,000. Temperature in Celsius, precipitation in mm, catastrophe severity on 0-100 scale |

---

#### `settle-market`
```
(settle-market (market-id uint)) -> (response bool uint)
```
Finalizes settlement for a market that has an oracle report. Permissionless; any account may call this once the observation period has ended. Computes per-unit payouts for the winning side and marks the market settled.

| Parameter | Type | Description |
|-----------|------|-------------|
| market-id | uint | ID of the market to settle |

---

### Claiming

#### `claim-payout`
```
(claim-payout (position-id uint)) -> (response uint uint)
```
Transfers the winning payout to the position owner after market settlement. Returns the gross payout amount in microSTX.

| Parameter | Type | Description |
|-----------|------|-------------|
| position-id | uint | ID of the settled position to claim |

---

#### `claim-expired-refund`
```
(claim-expired-refund (position-id uint)) -> (response uint uint)
```
Refunds net collateral to the position owner when a market expires without oracle settlement. Callable only after the settlement deadline block has passed. Returns the refunded amount in microSTX.

| Parameter | Type | Description |
|-----------|------|-------------|
| position-id | uint | ID of the expired position to refund |

---

### Read-Only

| Function | Parameters | Returns |
|----------|-----------|---------|
| `get-market` | `market-id uint` | Full market data tuple or none |
| `get-position` | `position-id uint` | Full position data tuple or none |
| `get-oracle-report` | `market-id uint` | Oracle report tuple or none |
| `get-catastrophe-event` | `market-id uint` | Catastrophe event tuple or none |
| `get-owner-positions` | `owner principal` | List of position IDs (up to 50) |
| `get-market-positions` | `market-id uint` | List of position IDs (up to 200) |
| `get-treasury-balance` | — | Accumulated fees in microSTX |
| `get-oracle-address` | — | Current oracle principal |
| `get-next-market-id` | — | Next market ID to be assigned |
| `get-next-position-id` | — | Next position ID to be assigned |
| `is-paused` | — | Contract pause state |
| `estimate-payout` | `position-id uint`, `hypothetical-outcome uint` | Estimated payout in microSTX given a simulated settlement value |
| `get-market-summary` | `market-id uint` | Market overview including pool totals and long/short ratio |

---

## Error Codes

| Code | Constant | Description |
|------|----------|-------------|
| u100 | ERR-NOT-AUTHORIZED | Caller is not permitted to perform this action |
| u101 | ERR-INVALID-PARAMS | One or more parameters failed validation |
| u102 | ERR-POSITION-NOT-FOUND | Position ID does not exist |
| u103 | ERR-MARKET-NOT-FOUND | Market ID does not exist |
| u104 | ERR-MARKET-CLOSED | Market is not in an open state |
| u105 | ERR-MARKET-NOT-SETTLED | Market has not been settled yet |
| u106 | ERR-MARKET-ALREADY-SETTLED | Market is already settled |
| u107 | ERR-INSUFFICIENT-FUNDS | Insufficient balance or payout is zero |
| u108 | ERR-POSITION-ALREADY-EXISTS | Position already registered |
| u109 | ERR-INVALID-SIDE | Side must be u1 (long) or u2 (short) |
| u110 | ERR-ZERO-AMOUNT | Amount must be greater than zero |
| u111 | ERR-POSITION-EXPIRED | Settlement deadline has passed |
| u112 | ERR-NOT-ORACLE | Caller is not the authorized oracle |
| u113 | ERR-ORACLE-ALREADY-SET | Oracle address already configured |
| u114 | ERR-CLAIM-ALREADY-PROCESSED | Payout or refund already claimed |
| u115 | ERR-MARKET-STILL-OPEN | Observation window has not yet closed |
| u116 | ERR-INVALID-MARKET-TYPE | Unrecognized market type constant |

---

## Precision and Fees

All strike values, observed values, and severity scores are scaled by a precision factor of **1,000,000** (six decimal places). For example:

- 25.5 degrees Celsius is represented as `u25500000`
- 100 mm of rainfall is represented as `u100000000`
- Severity score of 75 out of 100 is represented as `u75000000`

The protocol fee is **1.5%** (150 basis points) of the gross collateral submitted and is deducted before the net amount is recorded against the position.

---

## Payout Mechanics

At settlement the winning side is determined by comparing the oracle-reported value against the market strike:

- If `observed-value >= strike`, long positions win.
- If `observed-value < strike`, short positions win.

The entire pool (long collateral + short collateral, net of fees) is distributed proportionally among winning positions based on their unit size:

```
payout-per-unit = (total-pool * PRECISION) / total-winning-collateral
gross-payout    = (position-units * payout-per-unit) / PRECISION
```

Losing positions receive nothing. If a market expires without an oracle report after the settlement deadline, all positions can reclaim their net collateral via `claim-expired-refund`.

---

## Installation

**Prerequisites**

- [Clarinet](https://github.com/hirosystems/clarinet) >= 2.0
- Node.js >= 18 (optional, for frontend integration)

**Clone and set up**

```bash
git clone https://github.com/your-org/atmosfi
cd atmosfi
clarinet check
```

**Run tests**

```bash
clarinet test
```

**Open the REPL**

```bash
clarinet console
```

---

## Deployment

### Testnet

1. Configure your deployer account in `settings/Testnet.toml` with a funded STX address.

2. Deploy the contract:

```bash
clarinet deployments apply --manifest deployments/default.devnet-plan.yaml
```

Or deploy directly with the Stacks CLI:

```bash
stx deploy_contract atmosfi.clar atmosfi \
  --testnet \
  --fee 10000 \
  --nonce <YOUR_NONCE> \
  --key <YOUR_PRIVATE_KEY>
```

3. After deployment, set the oracle address:

```bash
stx call_contract_func <CONTRACT_ADDRESS> atmosfi set-oracle \
  '(principal "<ORACLE_ADDRESS>")' \
  --testnet \
  --key <YOUR_PRIVATE_KEY>
```

### Mainnet

1. Audit the contract and oracle infrastructure before mainnet deployment.

2. Update `settings/Mainnet.toml` with your deployer credentials.

3. Deploy:

```bash
stx deploy_contract atmosfi.clar atmosfi \
  --mainnet \
  --fee 50000 \
  --nonce <YOUR_NONCE> \
  --key <YOUR_PRIVATE_KEY>
```

4. Immediately set the oracle address and verify the treasury withdrawal address is secured.

---

## Oracle Integration

The oracle component is an off-chain service responsible for fetching weather data from trusted data providers and submitting signed reports on-chain via `submit-oracle-report`. The oracle must:

1. Monitor market observation-end block heights.
2. Fetch verified weather data for each market's location code and market type.
3. Scale the observed value by 1,000,000 before submission.
4. Call `submit-oracle-report` before the `settlement-deadline` block.
5. After reporting, call `settle-market` or allow any party to finalize settlement.

The authorized oracle address can be updated by the contract owner at any time via `set-oracle`.

---

## License

MIT