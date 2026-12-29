// SPDX-License-Identifier: MIT
pragma solidity ^0.8.4;

/**
 * @title Independent test: Arbitrum AnyTrust Data Availability Committee keyset gate
 * @notice Not part of the upstream OffchainLabs/nitro-contracts repository. Written to
 *         check one specific claim made about Arbitrum Orbit/AnyTrust chains in a
 *         third-party article on permissioned EVM networks for banks: that an AnyTrust
 *         chain's Data Availability Committee is a trust anchor the chain owner controls
 *         on-chain, and that only batch posters the owner approved, and only DAC keysets
 *         the owner registered, are accepted.
 *
 * It reuses the upstream repository's own Foundry fixture (SequencerInboxTest and its
 * deployRollup() helper, both from SequencerInbox.t.sol, unmodified) to deploy a real
 * SequencerInbox and Bridge. This file only adds new test functions; every call in it
 * goes through the real, unmodified SequencerInbox's own public, access-controlled entry
 * points (addSequencerL2BatchFromOrigin, setIsBatchPoster, setValidKeyset), acting either
 * as the chain owner the fixture already grants admin rights to, or as an ordinary
 * address attempting the same call. Nothing here bypasses, forges, or spoofs a keyset or
 * batch-poster status; the "fake DAC keyset" used below is just an arbitrary byte string
 * whose hash is registered through the contract's own intended registration function, the
 * same way a real DAC's public-key bundle would be.
 */

import "../SequencerInbox.t.sol";

contract SequencerInbox_AnyTrustKeysetGate_Test is SequencerInboxTest {
    function _computeKeysetHash(
        bytes memory keysetBytes
    ) internal pure returns (bytes32) {
        // Mirrors SequencerInbox.setValidKeyset's own hash formula exactly, so the test
        // can predict, before registration, the hash a given keyset will be stored under.
        uint256 ksWord = uint256(keccak256(bytes.concat(hex"fe", keccak256(keysetBytes))));
        return bytes32(ksWord ^ (1 << 255));
    }

    // ===================================================================
    // 1) Only an allowlisted batch poster may post a batch at all. An address the chain
    //    owner never approved is rejected before any DAC/keyset logic is even reached.
    // ===================================================================
    function test_batchPoster_rejectsNonAllowlistedPoster() public {
        (SequencerInbox seqInbox,,) = deployRollup(false, false, bufferConfigDefault);

        vm.prank(rollupOwner);
        seqInbox.setIsBatchPoster(tx.origin, false); // explicitly revoke the fixture's default grant

        bytes memory data = bytes.concat(seqInbox.BROTLI_MESSAGE_HEADER_FLAG(), bytes("hello"));
        vm.expectRevert(abi.encodeWithSelector(NotBatchPoster.selector));
        vm.prank(tx.origin);
        seqInbox.addSequencerL2BatchFromOrigin(0, data, 0, IGasRefunder(address(0)), 0, 0);
    }

    // ===================================================================
    // 2) An AnyTrust (DAS) batch that claims a keyset hash the chain owner never
    //    registered is rejected, even though it comes from a fully allowlisted batch
    //    poster. The rejection names the exact hash it could not find.
    // ===================================================================
    function test_dasBatch_rejectsUnregisteredKeyset() public {
        (SequencerInbox seqInbox,,) = deployRollup(false, false, bufferConfigDefault);

        bytes32 claimedKeysetHash = keccak256("an unregistered DAC keyset");
        bytes memory data = bytes.concat(seqInbox.DAS_MESSAGE_HEADER_FLAG(), claimedKeysetHash);

        vm.expectRevert(abi.encodeWithSelector(NoSuchKeyset.selector, claimedKeysetHash));
        vm.prank(tx.origin);
        seqInbox.addSequencerL2BatchFromOrigin(0, data, 0, IGasRefunder(address(0)), 0, 0);
    }

    // ===================================================================
    // 3) Once the chain owner registers that exact keyset via setValidKeyset (the only
    //    function that can mark a keyset hash valid), the identical batch is accepted.
    // ===================================================================
    function test_dasBatch_acceptsOnceOwnerRegistersMatchingKeyset() public {
        (SequencerInbox seqInbox, IBridge bridge,) = deployRollup(false, false, bufferConfigDefault);

        bytes memory keysetBytes = bytes("a stand-in DAC public-key bundle, for this test only");
        bytes32 expectedHash = _computeKeysetHash(keysetBytes);

        vm.prank(rollupOwner);
        seqInbox.setValidKeyset(keysetBytes);
        assertTrue(seqInbox.isValidKeysetHash(expectedHash));

        bytes memory data = bytes.concat(seqInbox.DAS_MESSAGE_HEADER_FLAG(), expectedHash);
        uint256 countBefore = bridge.sequencerMessageCount();

        vm.prank(tx.origin);
        seqInbox.addSequencerL2BatchFromOrigin(0, data, 0, IGasRefunder(address(0)), 0, 0);

        assertEq(bridge.sequencerMessageCount(), countBefore + 1);
    }

    // ===================================================================
    // 4) Only the chain owner may register a keyset at all; an ordinary address
    //    (including one that happens to be an approved batch poster) cannot add its own
    //    DAC to the trusted set.
    // ===================================================================
    function test_setValidKeyset_revertsForNonOwner() public {
        (SequencerInbox seqInbox,,) = deployRollup(false, false, bufferConfigDefault);

        address outsider = makeAddr("outsider_dac_operator");
        bytes memory keysetBytes = bytes("an outsider's own keyset, never approved");

        vm.prank(outsider);
        vm.expectRevert(abi.encodeWithSelector(NotOwner.selector, outsider, rollupOwner));
        seqInbox.setValidKeyset(keysetBytes);
    }

    // ===================================================================
    // 5) Likewise, only the chain owner (or a batch-poster manager the owner delegated
    //    to, which this fixture never sets) may grant or revoke batch-poster status.
    // ===================================================================
    function test_setIsBatchPoster_revertsForNonOwner() public {
        (SequencerInbox seqInbox,,) = deployRollup(false, false, bufferConfigDefault);

        address outsider = makeAddr("outsider_wannabe_poster");
        vm.prank(outsider);
        vm.expectRevert(abi.encodeWithSelector(NotBatchPosterManager.selector, outsider));
        seqInbox.setIsBatchPoster(outsider, true);
    }

    // ===================================================================
    // 6) A previously valid keyset can be invalidated by the owner (e.g. the DAC's
    //    membership changed), and the same batch that worked in test (3) is rejected
    //    again afterwards.
    // ===================================================================
    function test_dasBatch_revertsAgainAfterOwnerInvalidatesKeyset() public {
        (SequencerInbox seqInbox,,) = deployRollup(false, false, bufferConfigDefault);

        bytes memory keysetBytes = bytes("a DAC keyset that will later be retired");
        bytes32 expectedHash = _computeKeysetHash(keysetBytes);

        vm.prank(rollupOwner);
        seqInbox.setValidKeyset(keysetBytes);

        vm.prank(rollupOwner);
        seqInbox.invalidateKeysetHash(expectedHash);
        assertFalse(seqInbox.isValidKeysetHash(expectedHash));

        bytes memory data = bytes.concat(seqInbox.DAS_MESSAGE_HEADER_FLAG(), expectedHash);
        vm.expectRevert(abi.encodeWithSelector(NoSuchKeyset.selector, expectedHash));
        vm.prank(tx.origin);
        seqInbox.addSequencerL2BatchFromOrigin(0, data, 0, IGasRefunder(address(0)), 0, 0);
    }
}
