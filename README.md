# Arbitrum Orbit/AnyTrust: does the validator allowlist and the DAC keyset actually gate anything?

Independent, reproducible test of claims made about Arbitrum Orbit/AnyTrust chains in a
third-party article on permissioned EVM networks for banks: that the chain owner approves
which addresses may act as validators, and that an AnyTrust chain's Data Availability
Committee (DAC) is a trust anchor the chain owner controls, not an open set anyone can
join.

This repository is **not** affiliated with Arbitrum / OffchainLabs and is not part of the
`nitro-contracts` repository. It adds two new Foundry test files and runs them against the
real, unmodified contracts from that repository at a pinned commit, reusing that
repository's own test fixtures (`RollupTest` in `test/foundry/Rollup.t.sol` and
`SequencerInboxTest` in `test/foundry/SequencerInbox.t.sol`) rather than building new mocks.

## What was tested

### 1. Validator allowlist (`RollupUserLogic` / `RollupCore`)

A real `Rollup` is deployed through the upstream repository's own `RollupCreator`, with the
validator whitelist left at its default (enabled) setting, and `validator1/2/3` plus
`address(this)` already approved by the fixture's own setup.

| # | Question | Result |
|---|----------|--------|
| 1 | Is the validator whitelist on by default? | Yes |
| 2 | Can an address the chain owner never approved stake and assert new state? | No — reverts `"NOT_VALIDATOR"`, even with correctly formed assertion data and sufficient stake token |
| 3 | Can an approved validator do that same call? | Yes (reuses the upstream suite's own already-passing `testSuccessCreateAssertion()` as the positive control) |
| 4 | Can an address other than the chain owner add itself (or anyone) to the validator allowlist? | No — reverts |
| 5 | If the owner explicitly disables the whitelist, does the exact same call that failed in (2) now succeed for the exact same address? | Yes — confirming (2)'s rejection was the whitelist, not some unrelated failure |

Result: **75 passed, 0 failed, 0 skipped** (5 new tests above, plus all 70 of the upstream
fixture's own inherited tests, which still pass unchanged — see
[`results/validator-allowlist.log`](results/validator-allowlist.log)).

### 2. AnyTrust DAC keyset gate (`SequencerInbox`)

A real `SequencerInbox` + `Bridge` pair is deployed through the upstream repository's own
`deployRollup()` helper, with a batch poster already approved by the fixture's own setup.

| # | Question | Result |
|---|----------|--------|
| 1 | Can an address the chain owner never approved as a batch poster submit a batch? | No — reverts `NotBatchPoster()` |
| 2 | Can an approved batch poster submit a DAS (AnyTrust) batch that claims a DAC keyset hash the owner never registered? | No — reverts `NoSuchKeyset(hash)`, naming the exact hash |
| 3 | Once the owner registers that exact keyset via `setValidKeyset()` (the only function that can mark a hash valid), does the identical batch succeed? | Yes |
| 4 | Can an address other than the owner register its own keyset? | No — reverts `NotOwner(...)` |
| 5 | Can an address other than the owner (or a delegated batch-poster manager) grant batch-poster status? | No — reverts `NotBatchPosterManager(...)` |
| 6 | After the owner invalidates a previously valid keyset, does the same batch that worked in (3) get rejected again? | Yes |

Result: **30 passed, 0 failed, 0 skipped**: the 6 new tests above plus 24 tests inherited
from the upstream fixture (see [`results/anytrust-keyset-gate.log`](results/anytrust-keyset-gate.log)).

## Versions

| Component | Version |
|---|---|
| `nitro-contracts` | commit `efa8ce397d5c843c6fcf874a759613025a01e96e` (2026-12-21) |
| Foundry (`forge`) | 1.7.1 (`4072e48705af9d93e3c0f6e29e93b5e9a40caed8`) |
| Solidity compiler | 0.8.17 (static Linux binary from the official solc releases — the exact version the upstream repo's `foundry.toml` pins) |
| Node.js | 22 (for `yarn install`, needed only so `@openzeppelin/contracts{,-upgradeable}` Solidity sources are present for the compiler) |

## Limitations

- From reading the source (not tested here): the validator whitelist does not only come off
  when the owner disables it. `RollupUserLogic` also has `removeWhitelistAfterFork()` and
  `removeWhitelistAfterValidatorAfk()`, which anyone may call once their condition holds
  (the chain ID changed, or validators have been inactive too long).
- The accepted DAS batches in this test carry only a header flag and a keyset hash, with no
  committee signatures. The L1 contract checks that the hash is registered, nothing more.
- The "fake DAC keyset" registered in test 2.3/2.6 is an arbitrary byte string, not a real
  Data Availability Committee's public-key bundle. The on-chain contract never parses or
  verifies DAC member keys itself; it only stores and checks a hash of whatever bytes the
  owner registers. That hash check is exactly what this test exercises. Whether off-chain
  DAC nodes actually sign and serve data for a given keyset is outside what any L1 contract
  can enforce, and outside what this repository tests.
- These tests run against the contracts directly with Foundry's cheatcodes (`vm.prank`,
  `makeAddr`), not against a running Arbitrum Orbit devnode or a deployed L1 testnet. They
  confirm the access-control logic in the contracts themselves, not the full node/sequencer
  software stack or the DAC's off-chain signing protocol.
- No attempt was made to bypass, forge, or spoof validator status, batch-poster status, or
  keyset registration. Every test either calls the gated functions as the authorized owner
  account would, or confirms that an unauthorized account is rejected. Nothing here
  demonstrates or claims a vulnerability.
- This is a fresh, independent test, not a reused test from any earlier article or
  repository.

## Steps to reproduce

### Option A — GitHub Actions (no local setup, works from a phone browser)

1. Open this repository on GitHub.
2. Go to the **Actions** tab → **Reproduce Arbitrum Orbit/AnyTrust permissioning tests** → **Run workflow**.
3. Once it finishes, open the run and download the `arbitrum-orbit-anytrust-logs` artifact,
   or expand the two **Run the ... test** steps to read the output directly.

### Option B — locally, with Foundry, Node.js 22 and Yarn installed

Start in the root of this repository.

```bash
git clone https://github.com/OffchainLabs/nitro-contracts.git
cd nitro-contracts
git checkout efa8ce397d5c843c6fcf874a759613025a01e96e
git submodule update --init --recursive
yarn install --frozen-lockfile --ignore-scripts
mkdir -p test/foundry/independent-test
cp ../test/RollupUserLogic_ValidatorAllowlist.t.sol test/foundry/independent-test/
cp ../test/SequencerInbox_AnyTrustKeysetGate.t.sol test/foundry/independent-test/

curl -fsSL -o solc-0.8.17 https://github.com/ethereum/solidity/releases/download/v0.8.17/solc-static-linux
chmod +x solc-0.8.17

export FOUNDRY_OFFLINE=true FOUNDRY_SOLC="$(pwd)/solc-0.8.17" FOUNDRY_PROFILE=test
forge test --match-path "test/foundry/independent-test/RollupUserLogic_ValidatorAllowlist.t.sol" -vv
forge test --match-path "test/foundry/independent-test/SequencerInbox_AnyTrustKeysetGate.t.sol" -vv
```

## License

The test files in this repository are provided under the MIT license. `nitro-contracts`
itself is licensed by Offchain Labs under its own repository license; this repository does
not redistribute its source, only a GitHub Actions workflow that checks it out at a pinned
commit.
