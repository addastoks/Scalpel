# Scalpel

Medical Device Design IP Tracker built on the Stacks blockchain. Scalpel records every iteration of a medical device's design lifecycle — from initial concept sketches through regulatory approval and market release — with each revision permanently timestamped, attributed to its author, and linked to a cryptographic hash of the off-chain design artifact.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Development Stages](#development-stages)
- [Contract Architecture](#contract-architecture)
  - [Data Maps](#data-maps)
  - [Public Functions](#public-functions)
  - [Read-Only Functions](#read-only-functions)
  - [Error Codes](#error-codes)
- [Installation](#installation)
- [Running Tests](#running-tests)
- [Deployment](#deployment)
- [Usage Examples](#usage-examples)
- [Security Considerations](#security-considerations)
- [License](#license)

---

## Overview

Intellectual property disputes and regulatory compliance failures in medical device development often stem from inadequate version control and unclear attribution of design contributions. Scalpel solves this by anchoring design provenance on-chain.

Each device project progresses through seven defined stages. At every stage, contributors submit design iterations that record a SHA-256 artifact hash of the design file stored off-chain (IPFS, institutional storage, etc.). Regulatory milestones — such as FDA 510(k) clearance or CE Mark certification — are recorded as approval events tied to the exact iteration that received them. Once a device reaches final market status, the record can be permanently locked against further modification.

---

## Features

- Register medical device design projects with owner attribution and block-height timestamps
- Enforce a seven-stage development lifecycle from concept through market release
- Submit versioned design iterations with off-chain artifact integrity hashes
- Verify artifact integrity on-chain by comparing a supplied hash against the stored record
- Record regulatory and milestone approvals tied to specific device iterations
- Enforce one approval per development stage per device
- Grant and revoke collaborator write access at the device level
- Transfer device project ownership to a new principal
- Lock devices permanently to prevent any further mutations after final approval
- Query aggregate contract statistics (total devices, iterations, approvals)

---

## Development Stages

Stages are represented as unsigned integers and must progress in order, though the owner may set a stage explicitly for corrections.

| Value | Stage Name              | Description                                    |
|-------|-------------------------|------------------------------------------------|
| 0     | CONCEPT                 | Initial design concept and feasibility         |
| 1     | PROTOTYPE               | Physical or digital prototype development      |
| 2     | TESTING                 | Bench testing and verification                 |
| 3     | CLINICAL-TRIAL          | Human clinical trials and evaluation           |
| 4     | REGULATORY-SUBMISSION   | Dossier submitted to regulatory authority      |
| 5     | APPROVED                | Regulatory approval received                   |
| 6     | MARKET                  | Released to market                             |

---

## Contract Architecture

### Data Maps

**devices**
Stores the canonical record for each registered device project.

| Field           | Type              | Description                                    |
|-----------------|-------------------|------------------------------------------------|
| device-id       | uint (key)        | Auto-incremented unique identifier             |
| name            | string-ascii 128  | Human-readable device name                    |
| description     | string-ascii 256  | Project description                            |
| owner           | principal         | Current project owner                         |
| created-at      | uint              | Block height at registration                  |
| current-stage   | uint              | Active development stage (0-6)                |
| locked          | bool              | Whether the device record is frozen            |
| iteration-count | uint              | Total number of submitted iterations           |
| latest-iter-id  | uint              | Iteration ID of the most recent submission     |

**iterations**
Stores each design revision submitted for a device.

| Field            | Type             | Description                                         |
|------------------|------------------|-----------------------------------------------------|
| iteration-id     | uint (key)       | Auto-incremented unique identifier                  |
| device-id        | uint             | Parent device reference                             |
| iteration-number | uint             | 1-based index within the device's iteration history |
| author           | principal        | Transaction sender who submitted the iteration      |
| stage            | uint             | Development stage at the time of submission         |
| title            | string-ascii 128 | Short title for this revision                       |
| description      | string-ascii 256 | Detailed description of changes                     |
| artifact-hash    | string-ascii 64  | Hex-encoded SHA-256 of the off-chain design file    |
| notes            | string-ascii 256 | Additional notes                                    |
| created-at       | uint             | Block height at submission                          |
| block-height     | uint             | Block height at submission (redundant for queries)  |

**approvals**
Stores regulatory and milestone approval records.

| Field         | Type             | Description                                       |
|---------------|------------------|---------------------------------------------------|
| approval-id   | uint (key)       | Auto-incremented unique identifier                |
| device-id     | uint             | Device this approval applies to                   |
| iteration-id  | uint             | Iteration that received approval                  |
| approver      | principal        | Owner who recorded the approval                   |
| stage         | uint             | Stage for which approval is granted               |
| authority     | string-ascii 128 | Regulatory body (e.g., "FDA 510(k)", "CE Mark")   |
| reference-num | string-ascii 64  | Official reference or submission number           |
| notes         | string-ascii 256 | Additional context                                |
| approved-at   | uint             | Block height when recorded                        |
| block-height  | uint             | Block height when recorded                        |

**collaborators**
Maps (device-id, principal) pairs to grant write access.

| Field        | Type      | Description                          |
|--------------|-----------|--------------------------------------|
| device-id    | uint (key)| Device the collaborator has access to |
| collaborator | principal | Collaborator's principal address      |
| added-at     | uint      | Block height when access was granted  |
| added-by     | principal | Owner who granted access              |

**device-iterations**
Secondary index mapping (device-id, 1-based index) to an iteration-id for sequential lookups.

**device-stage-approval**
Secondary index mapping (device-id, stage) to an approval-id, enforcing one approval per stage per device.

---

### Public Functions

#### register-device

```
(register-device (name (string-ascii 128)) (description (string-ascii 256)))
```

Registers a new medical device design project. The transaction sender becomes the owner. The device is initialized at stage CONCEPT (0) and is unlocked.

Returns: `(ok uint)` — the new device-id on success.

Errors: `ERR-INVALID-INPUT` if name is empty.

---

#### transfer-device-ownership

```
(transfer-device-ownership (device-id uint) (new-owner principal))
```

Transfers ownership of a device project to a new principal. Only the current owner may call this. The device must not be locked.

Returns: `(ok true)` on success.

Errors: `ERR-DEVICE-NOT-FOUND`, `ERR-NOT-OWNER`, `ERR-DEVICE-LOCKED`.

---

#### advance-stage

```
(advance-stage (device-id uint))
```

Increments the device's current stage by one. Only the device owner may call this. The device must not be locked and must not already be at the maximum stage (MARKET, 6).

Returns: `(ok uint)` — the new stage value on success.

Errors: `ERR-DEVICE-NOT-FOUND`, `ERR-NOT-OWNER`, `ERR-DEVICE-LOCKED`, `ERR-INVALID-STAGE`.

---

#### set-stage

```
(set-stage (device-id uint) (stage uint))
```

Explicitly sets the device's development stage to any valid value (0-6). Intended for corrections or rollbacks. Only the device owner may call this. The device must not be locked.

Returns: `(ok true)` on success.

Errors: `ERR-DEVICE-NOT-FOUND`, `ERR-NOT-OWNER`, `ERR-DEVICE-LOCKED`, `ERR-INVALID-STAGE`.

---

#### lock-device

```
(lock-device (device-id uint))
```

Permanently locks the device record, preventing any further writes including new iterations, stage changes, ownership transfers, and collaborator modifications. Intended for use after final market release. Only the device owner may call this.

Returns: `(ok true)` on success.

Errors: `ERR-DEVICE-NOT-FOUND`, `ERR-NOT-OWNER`.

---

#### add-collaborator

```
(add-collaborator (device-id uint) (collaborator principal))
```

Grants a principal write access to submit iterations for the specified device. Only the device owner may call this. The device must not be locked and the collaborator must not already be registered.

Returns: `(ok true)` on success.

Errors: `ERR-DEVICE-NOT-FOUND`, `ERR-NOT-OWNER`, `ERR-DEVICE-LOCKED`, `ERR-COLLABORATOR-EXISTS`.

---

#### remove-collaborator

```
(remove-collaborator (device-id uint) (collaborator principal))
```

Revokes a collaborator's write access to the specified device. Only the device owner may call this. The collaborator must currently be registered.

Returns: `(ok true)` on success.

Errors: `ERR-DEVICE-NOT-FOUND`, `ERR-NOT-OWNER`, `ERR-COLLABORATOR-NOT-FOUND`.

---

#### submit-iteration

```
(submit-iteration
  (device-id     uint)
  (stage         uint)
  (title         (string-ascii 128))
  (description   (string-ascii 256))
  (artifact-hash (string-ascii 64))
  (notes         (string-ascii 256))
)
```

Submits a new design iteration for a device. Both the device owner and any registered collaborator may call this. The `artifact-hash` parameter must be the lowercase hex-encoded SHA-256 digest of the design file stored off-chain. The device must not be locked.

Returns: `(ok uint)` — the new iteration-id on success.

Errors: `ERR-DEVICE-NOT-FOUND`, `ERR-NOT-AUTHORIZED`, `ERR-DEVICE-LOCKED`, `ERR-INVALID-STAGE`, `ERR-INVALID-INPUT` (if title or artifact-hash is empty).

---

#### record-approval

```
(record-approval
  (device-id     uint)
  (iteration-id  uint)
  (stage         uint)
  (authority     (string-ascii 128))
  (reference-num (string-ascii 64))
  (notes         (string-ascii 256))
)
```

Records a regulatory or milestone approval tied to a specific device iteration. The cited iteration must belong to the specified device. Only one approval may be recorded per (device, stage) pair. Only the device owner may call this.

Returns: `(ok uint)` — the new approval-id on success.

Errors: `ERR-DEVICE-NOT-FOUND`, `ERR-ITERATION-NOT-FOUND`, `ERR-NOT-OWNER`, `ERR-INVALID-STAGE`, `ERR-INVALID-INPUT` (if authority is empty or iteration does not belong to device), `ERR-APPROVAL-EXISTS`.

---

### Read-Only Functions

#### get-device

```
(get-device (device-id uint))
```

Returns the full device record as an optional tuple, or `none` if the device does not exist.

---

#### get-iteration

```
(get-iteration (iteration-id uint))
```

Returns a single iteration record by its global iteration-id, or `none` if not found.

---

#### get-iteration-by-index

```
(get-iteration-by-index (device-id uint) (index uint))
```

Returns an iteration record by device-id and 1-based iteration number. Useful for paginating through a device's full history sequentially. Returns `none` if the index is out of range.

---

#### get-latest-iteration

```
(get-latest-iteration (device-id uint))
```

Returns the most recently submitted iteration record for the device, or `none` if no iterations exist yet.

---

#### get-approval

```
(get-approval (approval-id uint))
```

Returns an approval record by its global approval-id, or `none` if not found.

---

#### get-stage-approval

```
(get-stage-approval (device-id uint) (stage uint))
```

Returns the approval record associated with a specific device and development stage, or `none` if no approval has been recorded for that combination.

---

#### get-collaborator-info

```
(get-collaborator-info (device-id uint) (collaborator principal))
```

Returns the collaborator metadata tuple (added-at, added-by) for the given (device, principal) pair, or `none` if the principal is not a registered collaborator.

---

#### check-write-access

```
(check-write-access (device-id uint) (who principal))
```

Returns `true` if the given principal is the device owner or a registered collaborator, `false` otherwise.

---

#### get-current-stage

```
(get-current-stage (device-id uint))
```

Returns `(some uint)` containing the device's current development stage, or `none` if the device does not exist.

---

#### verify-artifact-hash

```
(verify-artifact-hash (iteration-id uint) (expected-hash (string-ascii 64)))
```

Compares the stored artifact hash for the given iteration against a supplied value. Intended for off-chain integrity verification: compute the SHA-256 of a local design file and pass the hex digest to confirm it matches the on-chain record.

Returns: `(ok true)` if hashes match, `(ok false)` if they differ, or `ERR-ITERATION-NOT-FOUND` if the iteration does not exist.

---

#### get-stats

```
(get-stats)
```

Returns a tuple with aggregate counts of all entities tracked by the contract.

```
{
  total-devices:    uint,
  total-iterations: uint,
  total-approvals:  uint
}
```

---

### Error Codes

| Code | Constant                   | Description                                              |
|------|----------------------------|----------------------------------------------------------|
| u100 | ERR-NOT-AUTHORIZED         | Caller is not the owner or a collaborator                |
| u101 | ERR-DEVICE-NOT-FOUND       | No device exists with the given device-id                |
| u102 | ERR-ITERATION-NOT-FOUND    | No iteration exists with the given iteration-id          |
| u103 | ERR-DEVICE-ALREADY-EXISTS  | Reserved; device uniqueness is enforced by auto-increment|
| u104 | ERR-INVALID-STAGE          | Stage value is outside the valid range 0-6               |
| u105 | ERR-INVALID-INPUT          | A required string field is empty or a reference mismatch |
| u106 | ERR-NOT-OWNER              | Caller is not the device owner                           |
| u107 | ERR-DEVICE-LOCKED          | Device is locked and no further mutations are permitted   |
| u108 | ERR-COLLABORATOR-EXISTS    | Principal is already a registered collaborator           |
| u109 | ERR-COLLABORATOR-NOT-FOUND | Principal is not a registered collaborator               |
| u110 | ERR-APPROVAL-EXISTS        | An approval already exists for this device and stage     |

---

## Installation

### Prerequisites

- [Node.js](https://nodejs.org/) v18 or later
- [Clarinet](https://github.com/hirosystems/clarinet) v2 or later

Install Clarinet via the installer script or Homebrew:

```bash
# macOS / Linux via Homebrew
brew install clarinet

# Or using the official installer
curl -L https://install.clarinet.sh | bash
```

Verify the installation:

```bash
clarinet --version
```

### Project Setup

Clone the repository and initialize the project:

```bash
git clone https://github.com/your-org/scalpel.git
cd scalpel
```

If starting from scratch, initialize a new Clarinet project and place the contract source:

```bash
clarinet new scalpel
cd scalpel
# Copy scalpel.clar into contracts/
cp path/to/scalpel.clar contracts/scalpel.clar
```

Register the contract in `Clarinet.toml` if it is not already present:

```toml
[contracts.scalpel]
path = "contracts/scalpel.clar"
clarity_version = 3
epoch = "3.0"
```

Check the contract for syntax and type errors:

```bash
clarinet check
```

---

## Running Tests

Launch the interactive Clarinet console to test functions manually against a local simulated blockchain:

```bash
clarinet console
```

Example session inside the console:

```clarity
;; Register a device
(contract-call? .scalpel register-device "CardioClip v1" "Minimally invasive cardiac clamp")

;; Submit a first iteration
(contract-call? .scalpel submit-iteration u1 u0 "Initial Sketch" "Concept-phase hand drawings" "a3f1...64hex...chars" "Scanned and hashed on 2026-03-22")

;; Advance to prototype stage
(contract-call? .scalpel advance-stage u1)

;; Check current stage
(contract-call? .scalpel get-current-stage u1)

;; Retrieve contract statistics
(contract-call? .scalpel get-stats)
```

Run the automated test suite (requires tests in the `tests/` directory):

```bash
clarinet test
```

---

## Deployment

### Testnet Deployment

1. Ensure you have a funded Stacks testnet wallet. Obtain testnet STX from the [Stacks faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

2. Configure your deployer account in `settings/Devnet.toml` or create a `settings/Testnet.toml` file:

```toml
[network]
name = "testnet"

[accounts.deployer]
mnemonic = "your twenty four word mnemonic phrase goes here"
```

3. Deploy to testnet using the Clarinet CLI:

```bash
clarinet deployments generate --testnet
clarinet deployments apply --testnet
```

Clarinet will output the deployed contract identifier in the format:

```
ST1XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX.scalpel
```

Record this identifier — it is required for all subsequent contract calls.

### Mainnet Deployment

1. Fund a mainnet Stacks wallet with sufficient STX to cover transaction fees.

2. Generate and review the mainnet deployment plan:

```bash
clarinet deployments generate --mainnet
```

3. Inspect the generated plan in `deployments/` and confirm the contract source and fee settings are correct.

4. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

Confirm the deployment on the [Stacks Explorer](https://explorer.hiro.so/).

### Post-Deployment Verification

After deployment, verify the contract is live by querying the stats endpoint:

```bash
stx call_read_only_fn \
  --contract ST1XXXXXXXXXX.scalpel \
  --function get-stats \
  --arguments '[]' \
  --network mainnet
```

Expected response:

```json
{ "total-devices": 0, "total-iterations": 0, "total-approvals": 0 }
```

---

## Usage Examples

### Full Device Lifecycle

```clarity
;; 1. Owner registers a new device project
(contract-call? .scalpel register-device
  "NeuroPatch 3000"
  "Implantable neural stimulation patch for chronic pain management"
)
;; => (ok u1)

;; 2. Add a collaborator (biomedical engineer)
(contract-call? .scalpel add-collaborator u1
  'ST2COLLABORATORADDRESSXXXXXXXXXX
)
;; => (ok true)

;; 3. Submit concept-stage iteration
(contract-call? .scalpel submit-iteration
  u1
  u0
  "Concept Drawings Rev A"
  "Initial hand-drawn schematics and size constraints"
  "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
  "Digitized from lab notebook pages 12-18"
)
;; => (ok u1)

;; 4. Advance to prototype stage
(contract-call? .scalpel advance-stage u1)
;; => (ok u1)

;; 5. Submit prototype iteration (called by collaborator)
(contract-call? .scalpel submit-iteration
  u1
  u1
  "3D CAD Model Rev B"
  "SolidWorks model with revised electrode geometry"
  "b94d27b9934d3e08a52e52d7da7dabfac484efe04294e576f6c5c9e4b4f2d93a"
  "Exported as STEP file, archived in institutional repository"
)
;; => (ok u2)

;; 6. Record regulatory submission approval
(contract-call? .scalpel record-approval
  u1
  u2
  u4
  "FDA 510(k)"
  "K261234"
  "Substantial equivalence to predicate device K201234 confirmed"
)
;; => (ok u1)

;; 7. Advance to approved stage and lock the record
(contract-call? .scalpel advance-stage u1)
(contract-call? .scalpel advance-stage u1)
(contract-call? .scalpel lock-device u1)
;; => (ok true)
```

### Verifying an Artifact Off-Chain

```clarity
;; Compute SHA-256 of a local file and compare to on-chain record
(contract-call? .scalpel verify-artifact-hash
  u2
  "b94d27b9934d3e08a52e52d7da7dabfac484efe04294e576f6c5c9e4b4f2d93a"
)
;; => (ok true)  — file is intact and matches the on-chain record
```

---

## Security Considerations

**Owner privilege**: The contract owner at deploy time (`CONTRACT-OWNER`) holds no special global privileges beyond what each device owner holds over their own records. Access control is scoped to individual devices.

**Locking is irreversible**: Once `lock-device` is called, no function can unlock the record. Ensure all required iterations and approvals are recorded before locking.

**Off-chain artifact storage**: Scalpel records only a SHA-256 hash of design files. Storage of the actual artifacts (IPFS, institutional servers, etc.) is the responsibility of the deploying organization. Loss of the off-chain file does not affect the on-chain proof, but it will prevent future hash verification.

**One approval per stage**: The contract enforces a single approval record per (device, stage) pair. If an approval record must be corrected, the current design does not support overwriting it. Plan approval submissions carefully.

**Collaborator trust**: Collaborators can submit iterations but cannot change device stage, transfer ownership, add other collaborators, or record approvals. Revoking a collaborator does not erase iterations they have already submitted.

**Stage rollback**: `set-stage` allows the owner to set any valid stage value, including lower values than the current stage. This is intentional for corrections but should be used with care in regulated environments.

---

## License

This project is released under the MIT License. See [LICENSE](LICENSE) for details.