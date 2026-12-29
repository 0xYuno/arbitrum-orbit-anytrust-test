// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

/**
 * @title Independent test: Arbitrum Orbit validator allowlist
 * @notice Not part of the upstream OffchainLabs/nitro-contracts repository. Written to
 *         check one specific claim made about Arbitrum Orbit chains in a third-party
 *         article on permissioned EVM networks for banks: that the chain owner approves
 *         which addresses may act as validators, and only those addresses can stake and
 *         assert new state.
 *
 * It reuses the upstream repository's own Foundry fixture (RollupTest in Rollup.t.sol,
 * unmodified) to deploy a real RollupCreator-produced Rollup, with real RollupUserLogic
 * and RollupAdminLogic contracts, exactly as that fixture already does for the rest of
 * the upstream test suite. This file only adds new test functions; every call in it goes
 * through the contracts' own public, access-controlled entry points, acting as the chain
 * owner (the account the fixture already grants admin rights to) or as an ordinary
 * address attempting the same call. Nothing here bypasses, forges, or spoofs validator
 * status.
 */

import "../Rollup.t.sol";

contract RollupUserLogic_ValidatorAllowlist_Test is RollupTest {
    function _buildFirstAssertionInputs(address withdrawalAddress)
        internal
        returns (AssertionInputs memory assertion, bytes32 expectedAssertionHash)
    {
        _createNewBatch();

        AssertionState memory beforeState;
        beforeState.machineStatus = MachineStatus.FINISHED;
        AssertionState memory afterState;
        afterState.machineStatus = MachineStatus.FINISHED;
        afterState.globalState.bytes32Vals[0] = FIRST_ASSERTION_BLOCKHASH;
        afterState.globalState.bytes32Vals[1] = FIRST_ASSERTION_SENDROOT;
        afterState.globalState.u64Vals[0] = 1;
        afterState.globalState.u64Vals[1] = 0;

        expectedAssertionHash = RollupLib.assertionHash({
            parentAssertionHash: genesisHash,
            afterState: afterState,
            inboxAcc: userRollup.bridge().sequencerInboxAccs(0)
        });

        assertion = AssertionInputs({
            beforeStateData: BeforeStateData({
                sequencerBatchAcc: bytes32(0),
                prevPrevAssertionHash: bytes32(0),
                configData: ConfigData({
                    wasmModuleRoot: WASM_MODULE_ROOT,
                    requiredStake: BASE_STAKE,
                    challengeManager: address(challengeManager),
                    confirmPeriodBlocks: CONFIRM_PERIOD_BLOCKS,
                    nextInboxPosition: afterState.globalState.u64Vals[0]
                })
            }),
            beforeState: beforeState,
            afterState: afterState
        });
    }

    // ===================================================================
    // 1) Baseline: the chain is deployed with the validator whitelist ON by default.
    // ===================================================================
    function test_validatorWhitelist_isEnabledByDefault() public {
        assertFalse(userRollup.validatorWhitelistDisabled());
    }

    // ===================================================================
    // 2) An address the chain owner never approved cannot stake or assert new state,
    //    even if it supplies a perfectly well-formed assertion and enough stake token.
    // ===================================================================
    function test_outsider_cannotStake_whileWhitelistEnabled() public {
        address outsider = makeAddr("outsider_bank");
        token.transfer(outsider, 1 ether);
        vm.prank(outsider);
        token.approve(address(userRollup), type(uint256).max);

        (AssertionInputs memory assertion, bytes32 expectedAssertionHash) =
            _buildFirstAssertionInputs(outsider);

        vm.prank(outsider);
        vm.expectRevert("NOT_VALIDATOR");
        userRollup.newStakeOnNewAssertion({
            tokenAmount: BASE_STAKE,
            assertion: assertion,
            expectedAssertionHash: expectedAssertionHash,
            _withdrawalAddress: outsider
        });
    }

    // ===================================================================
    // 3) An address the chain owner DID approve (validator1, added to the allowlist in
    //    the fixture's own setUp via adminRollup.setValidator) can do exactly that.
    //    This reuses the upstream suite's own already-passing helper as the positive
    //    control: the same call, the same contracts, only the caller differs from (2).
    // ===================================================================
    function test_allowlistedValidator_canStake() public {
        (bytes32 assertionHash,,) = testSuccessCreateAssertion();
        assertTrue(assertionHash != bytes32(0));
        assertEq(uint8(userRollup.getAssertion(assertionHash).status), uint8(AssertionStatus.Pending));
    }

    // ===================================================================
    // 4) Only the chain owner (here: the UpgradeExecutor the fixture wires up as
    //    `owner()`) can change who is on the validator allowlist in the first place.
    // ===================================================================
    function test_setValidator_revertsForNonOwner() public {
        address[] memory addrs = new address[](1);
        addrs[0] = makeAddr("outsider_bank");
        bool[] memory flags_ = new bool[](1);
        flags_[0] = true;

        vm.prank(addrs[0]);
        vm.expectRevert();
        adminRollup.setValidator(addrs, flags_);
    }

    // ===================================================================
    // 5) The owner can also turn the whitelist off entirely (e.g. to make the chain
    //    permissionless). Once off, the very same call that reverted in test (2) for an
    //    unapproved address now succeeds for that same address, with no other change.
    //    This confirms (2)'s rejection was the whitelist specifically, not some
    //    unrelated reason the outsider's call might have failed for.
    // ===================================================================
    function test_onceWhitelistDisabledByOwner_sameOutsiderCanStakeToo() public {
        vm.prank(upgradeExecutorAddr);
        adminRollup.setValidatorWhitelistDisabled(true);
        assertTrue(userRollup.validatorWhitelistDisabled());

        address outsider = makeAddr("outsider_bank");
        token.transfer(outsider, 1 ether);
        vm.prank(outsider);
        token.approve(address(userRollup), type(uint256).max);

        (AssertionInputs memory assertion, bytes32 expectedAssertionHash) =
            _buildFirstAssertionInputs(outsider);

        vm.prank(outsider);
        userRollup.newStakeOnNewAssertion({
            tokenAmount: BASE_STAKE,
            assertion: assertion,
            expectedAssertionHash: expectedAssertionHash,
            _withdrawalAddress: outsider
        });

        assertEq(
            uint8(userRollup.getAssertion(expectedAssertionHash).status), uint8(AssertionStatus.Pending)
        );
    }
}
