// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import {Router} from "../src/Router.sol";
import {Pair} from "../src/Pair.sol";
import {Token} from "../src/Token.sol";
import {Factory, LaunchParams} from "../src/Factory.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";

// ── Minimal mock used only in Router tests ─────────────────────────────────

contract MockUSDCForRouter {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);
    uint8 public constant decimals = 18;
    function mint(address to, uint256 amt) external { balanceOf[to] += amt; }
    function transfer(address to, uint256 amt) external returns (bool) {
        balanceOf[msg.sender] -= amt; balanceOf[to] += amt;
        emit Transfer(msg.sender, to, amt); return true;
    }
    function transferFrom(address f, address t, uint256 a) external returns (bool) {
        if (allowance[f][msg.sender] != type(uint256).max) allowance[f][msg.sender] -= a;
        balanceOf[f] -= a; balanceOf[t] += a; emit Transfer(f, t, a); return true;
    }
    function approve(address sp, uint256 a) external returns (bool) {
        allowance[msg.sender][sp] = a; emit Approval(msg.sender, sp, a); return true;
    }
}

// ── Router test ───────────────────────────────────────────────────────────────

contract RouterTest is Test {
    address constant USDC           = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;
    uint256 constant VIRTUAL_SEED   = 3_000e18;
    uint256 constant CURVE_SUPPLY   = 750_000_000e18;
    uint256 constant LP_SUPPLY      = 250_000_000e18;
    uint256 constant GRADUATION     = 12_000e18;

    Router  router;
    address pair;
    address token;

    function setUp() public {
        // Etch USDC mock
        vm.etch(USDC, address(new MockUSDCForRouter()).code);

        // Deploy Factory + implementations
        Factory factory = new Factory(address(this));

        // Router needs bonding address; we are "bonding" in this test
        // so router.bonding = address(this)
        router = new Router(address(this));

        // Mine a vanity salt
        bytes32 salt = _mineVanitySalt(factory.tokenImplementation(), address(factory));

        // Deploy pair via factory (factory needs bonding set to us)
        factory.setBonding(address(this));

        LaunchParams memory p = LaunchParams({
            name:               "RouterTest",
            symbol:             "RT",
            underlyingAsset:    address(0x1),
            direction:          Pair.Direction.LONG,
            leverageTenths:     10,
            virtualUsdcReserve: VIRTUAL_SEED,
            tokenSalt:          salt,
            minMarkPrice:       0,
            maxMarkPrice:       type(uint64).max
        });

        (token, pair) = factory.createPair(p, address(this));
    }

    function _mineVanitySalt(address impl, address deployer) internal view returns (bytes32) {
        for (uint256 i = 0; ; i++) {
            bytes32 s = bytes32(i);
            if (uint160(Clones.predictDeterministicAddress(impl, s, deployer)) & 0xFFFFF == 0)
                return s;
        }
    }

    // ─── Initial state ────────────────────────────────────────────────────────

    function test_initialPrice() public view {
        // price = virtualSeed / CURVE_SUPPLY = 3000/750M = 4e-9 USDC/token (in 1e18 units)
        uint256 price = router.spotPrice(pair);
        uint256 expected = VIRTUAL_SEED * 1e18 / CURVE_SUPPLY; // ≈ 4e-9 * 1e18 = 4000
        assertEq(price, expected);
    }

    function test_invariant_k_preserved_after_buy() public {
        Pair p = Pair(pair);
        uint256 kBefore = p.tokenReserve() * (p.virtualUsdcReserve() + p.usdcRealRaised());

        uint256 netUsdc = 1_000e18;
        (,uint256 newRaised, uint256 newTokenReserve,) = router.buy(pair, netUsdc, block.timestamp + 60);
        Pair(pair).updateReserves(newTokenReserve, newRaised);

        uint256 kAfter = p.tokenReserve() * (p.virtualUsdcReserve() + p.usdcRealRaised());

        // k might vary by 1 due to integer division — allow rounding
        assertApproxEqAbs(kAfter, kBefore, kBefore / 1e6);
    }

    // ─── Buy math ─────────────────────────────────────────────────────────────

    function test_buy_tokensOutDecreaseWithPrice() public {
        // Second buy is at higher price, so gets fewer tokens per USDC
        uint256 usdc = 500e18;

        (uint256 out1, uint256 raised1, uint256 res1,) = router.buy(pair, usdc, block.timestamp + 60);
        Pair(pair).updateReserves(res1, raised1);

        (uint256 out2,,,) = router.buy(pair, usdc, block.timestamp + 60);

        assertLt(out2, out1, "second buy should yield fewer tokens");
    }

    function test_buy_previewMatchesExecute() public {
        uint256 usdc = 2_000e18;

        (uint256 previewOut, uint256 previewRaised, uint256 previewRes) = router.previewBuy(pair, usdc);
        (uint256 execOut, uint256 execRaised, uint256 execRes,) = router.buy(pair, usdc, block.timestamp + 60);

        assertEq(previewOut,    execOut);
        assertEq(previewRaised, execRaised);
        assertEq(previewRes,    execRes);
    }

    function test_buy_triggersGraduation() public {
        (,uint256 raised, uint256 res, bool graduated) = router.buy(pair, GRADUATION + 1e18, block.timestamp + 60);
        assertEq(graduated, raised >= GRADUATION);
        assertTrue(graduated, "should trigger graduation");
    }

    function test_buy_exactGraduationThreshold() public {
        // Buy exactly the threshold
        (,uint256 raised,, bool graduated) = router.buy(pair, GRADUATION, block.timestamp + 60);
        assertEq(raised, GRADUATION);
        assertTrue(graduated);
    }

    function test_buy_revertsOnExpiredDeadline() public {
        vm.expectRevert("Router: expired");
        router.buy(pair, 100e18, block.timestamp - 1);
    }

    function test_buy_revertsIfNotBonding() public {
        vm.prank(address(0xDEAD));
        vm.expectRevert("Router: not bonding");
        router.buy(pair, 100e18, block.timestamp + 60);
    }

    // ─── Sell math ────────────────────────────────────────────────────────────

    function test_sell_previewMatchesExecute() public {
        // First buy some tokens
        (uint256 tokensOut, uint256 raised, uint256 res,) = router.buy(pair, 1_000e18, block.timestamp + 60);
        Pair(pair).updateReserves(res, raised);

        // Preview sell
        (uint256 previewUsdc, uint256 previewRaised, uint256 previewRes) =
            router.previewSell(pair, tokensOut / 2);
        (uint256 execUsdc, uint256 execRaised, uint256 execRes) =
            router.sell(pair, tokensOut / 2, block.timestamp + 60);

        assertEq(previewUsdc,   execUsdc);
        assertEq(previewRaised, execRaised);
        assertEq(previewRes,    execRes);
    }

    function test_sell_usdcCappedAtRealRaised() public {
        // With fresh pair (tiny real reserve), selling large amounts should not drain virtual seed
        uint256 bigBuy = 100e18;
        (uint256 tokensOut, uint256 raised, uint256 res,) = router.buy(pair, bigBuy, block.timestamp + 60);
        Pair(pair).updateReserves(res, raised);

        // Try to sell all tokens back — output capped at usdcRealRaised
        (uint256 usdcOut,,) = router.sell(pair, tokensOut, block.timestamp + 60);
        assertLe(usdcOut, raised, "sell output must not exceed real USDC raised");
    }

    function test_sell_buyThenSellRoundtrip_noGain() public {
        // Buy then immediately sell same tokens → user cannot extract more than they paid.
        // (With virtual-seed cap design, roundtrip may be lossless but never profitable.)
        uint256 startUsdc = 1_000e18;

        (uint256 tokensOut, uint256 raised, uint256 res,) = router.buy(pair, startUsdc, block.timestamp + 60);
        Pair(pair).updateReserves(res, raised);

        (uint256 usdcBack,,) = router.sell(pair, tokensOut, block.timestamp + 60);

        assertLe(usdcBack, startUsdc, "roundtrip must not be profitable");
    }

    function test_sell_revertsOnExpiredDeadline() public {
        (uint256 tokensOut, uint256 raised, uint256 res,) = router.buy(pair, 100e18, block.timestamp + 60);
        Pair(pair).updateReserves(res, raised);

        vm.expectRevert("Router: expired");
        router.sell(pair, tokensOut, block.timestamp - 1);
    }

    // ─── computeGraduationSplit ────────────────────────────────────────────────

    function test_graduationSplit_positiveAsterAlloc() public {
        // Buy enough to trigger graduation
        (,uint256 raised, uint256 res,) = router.buy(pair, GRADUATION, block.timestamp + 60);
        Pair(pair).updateReserves(res, raised);

        (uint256 lpUsdc, uint256 asterUsdc) = router.computeGraduationSplit(pair);

        assertGt(lpUsdc,    0, "LP must get some USDC");
        assertGt(asterUsdc, 0, "Aster must get some USDC");
        assertEq(lpUsdc + asterUsdc, raised, "split must sum to raised");
    }

    function test_graduationSplit_lpUsesAveragePrice() public {
        // After buying all curve for $12K:
        //   avg price = raised / tokensSold
        //   lpUsdc = LP_SUPPLY * avgPrice
        (,uint256 raised, uint256 res,) = router.buy(pair, GRADUATION, block.timestamp + 60);
        Pair(pair).updateReserves(res, raised);

        (uint256 lpUsdc,) = router.computeGraduationSplit(pair);

        Pair p = Pair(pair);
        uint256 tokensSold    = Router(address(router)).CURVE_SUPPLY() - p.tokenReserve();
        uint256 expectedLpUsdc = LP_SUPPLY * raised / tokensSold;
        // Clamp at raised
        if (expectedLpUsdc > raised) expectedLpUsdc = raised;

        assertEq(lpUsdc, expectedLpUsdc, "LP USDC should use real average price");
    }

    function test_graduationSplit_sumsToRaised() public {
        (,uint256 raised, uint256 res,) = router.buy(pair, GRADUATION + 500e18, block.timestamp + 60);
        Pair(pair).updateReserves(res, raised);

        (uint256 lpUsdc, uint256 asterUsdc) = router.computeGraduationSplit(pair);
        assertEq(lpUsdc + asterUsdc, raised);
    }

    // ─── Fuzz ────────────────────────────────────────────────────────────────

    function testFuzz_buy_tokenReserveDecreases(uint256 netUsdc) public {
        netUsdc = bound(netUsdc, 1e18, 1_000_000e18);

        uint256 resBefore = Pair(pair).tokenReserve();
        (,uint256 raised, uint256 resAfter,) = router.buy(pair, netUsdc, block.timestamp + 60);
        Pair(pair).updateReserves(resAfter, raised);

        assertLt(resAfter, resBefore);
    }

    function testFuzz_sell_usdcNeverExceedsRaised(uint256 buyUsdc) public {
        buyUsdc = bound(buyUsdc, 100e18, 11_999e18); // stay under graduation

        (uint256 tokensOut, uint256 raised, uint256 res,) = router.buy(pair, buyUsdc, block.timestamp + 60);
        Pair(pair).updateReserves(res, raised);

        (uint256 usdcBack,,) = router.sell(pair, tokensOut, block.timestamp + 60);
        assertLe(usdcBack, raised);
    }
}
