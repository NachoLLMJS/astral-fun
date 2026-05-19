// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import {Bonding} from "../src/Bonding.sol";
import {Factory, LaunchParams} from "../src/Factory.sol";
import {Router} from "../src/Router.sol";
import {Pair} from "../src/Pair.sol";
import {Token} from "../src/Token.sol";
import {LPLock} from "../src/LPLock.sol";
import {InsuranceFund} from "../src/InsuranceFund.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";

// ── Mocks ─────────────────────────────────────────────────────────────────────

/// @dev Minimal ERC-20 used both for USDC (etched) and LP tokens.
contract MockERC20 {
    string  public name;
    string  public symbol;
    uint8   public constant decimals = 18;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    constructor(string memory _n, string memory _s) { name = _n; symbol = _s; }

    function mint(address to, uint256 amt) external {
        balanceOf[to] += amt; totalSupply += amt;
        emit Transfer(address(0), to, amt);
    }

    function transfer(address to, uint256 amt) external returns (bool) {
        balanceOf[msg.sender] -= amt; balanceOf[to] += amt;
        emit Transfer(msg.sender, to, amt); return true;
    }

    function transferFrom(address from, address to, uint256 amt) external returns (bool) {
        if (allowance[from][msg.sender] != type(uint256).max)
            allowance[from][msg.sender] -= amt;
        balanceOf[from] -= amt; balanceOf[to] += amt;
        emit Transfer(from, to, amt); return true;
    }

    function approve(address sp, uint256 amt) external returns (bool) {
        allowance[msg.sender][sp] = amt;
        emit Approval(msg.sender, sp, amt); return true;
    }
}

/// @dev AsterAdapter mock: configurable canOpenPositions, pulls USDC on openPosition.
contract MockAsterAdapter {
    address constant USDC = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;
    bool public _canOpen = true;
    bool public _paused  = false;

    function canOpenPositions() external view returns (bool) {
        if (_paused) return false;
        return _canOpen;
    }

    function openPosition(
        address, uint256 usdcAmount, uint8, bool, address, uint64
    ) external {
        // Pull USDC from caller (Bonding approved before calling)
        IERC20(USDC).transferFrom(msg.sender, address(this), usdcAmount);
    }

    function getMarginRatio(address) external pure returns (uint256) { return 10_000; }

    function setCanOpen(bool v)  external { _canOpen = v; }
    function setPaused(bool v)   external { _paused = v; }
}

/// @dev PancakeSwap factory mock: always returns the same LP token address.
contract MockPancakeFactory {
    address public immutable lpToken;
    mapping(bytes32 => address) private _pairs;

    constructor(address _lp) { lpToken = _lp; }

    function createPair(address a, address b) external returns (address) {
        _store(a, b); return lpToken;
    }

    function getPair(address a, address b) external view returns (address) {
        return _pairs[_key(a, b)];
    }

    function _store(address a, address b) internal {
        _pairs[_key(a, b)] = lpToken;
        _pairs[_key(b, a)] = lpToken;
    }

    function _key(address a, address b) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(a, b));
    }
}

/// @dev PancakeSwap router mock: pulls tokens, mints LP to recipient.
contract MockPancakeRouter {
    address constant USDC = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;
    address public immutable _factory;

    constructor(address f) { _factory = f; }

    function factory() external view returns (address) { return _factory; }

    function addLiquidity(
        address tokenA,
        address tokenB,
        uint256 amountADesired,
        uint256 amountBDesired,
        uint256, uint256,          // min amounts (ignored)
        address to,
        uint256                    // deadline (ignored)
    ) external returns (uint256 amountA, uint256 amountB, uint256 liquidity) {
        // Pull both tokens from caller (Bonding approved before calling)
        IERC20(tokenA).transferFrom(msg.sender, address(this), amountADesired);
        IERC20(tokenB).transferFrom(msg.sender, address(this), amountBDesired);

        // Mint a fixed LP amount to recipient
        liquidity = 1_000e18;
        address lp = MockPancakeFactory(_factory).lpToken();
        MockERC20(lp).mint(to, liquidity);

        return (amountADesired, amountBDesired, liquidity);
    }
}

/// @dev Chainlink feed mock: configurable price and timestamp.
contract MockChainlink {
    int256  public price;
    uint256 public updatedAt;

    constructor(int256 _price) { price = _price; updatedAt = block.timestamp; }

    function latestRoundData() external view returns (
        uint80, int256 answer, uint256, uint256 _updatedAt, uint80
    ) {
        return (0, price, 0, updatedAt, 0);
    }

    function setPrice(int256 p)     external { price = p; updatedAt = block.timestamp; }
    function setStale(uint256 ago)  external { updatedAt = block.timestamp - ago; }
}

// ── Test contract ─────────────────────────────────────────────────────────────

contract BondingTest is Test {
    address constant USDC           = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;
    uint256 constant GRADUATION     = 12_000e18;
    uint64  constant PRICE_E8       = 100e8;   // $100 oracle price (unused in mock calcs)
    int256  constant FEED_PRICE     = 100e8;

    // Mock underlying asset address (no real contract needed — just an address)
    address constant NVDA = address(0xCAFE);

    Bonding bonding;
    Factory factory;
    Router  router;
    LPLock  lpLock;
    InsuranceFund  insuranceFund;

    MockAsterAdapter   mockAdapter;
    MockERC20          mockLP;
    MockPancakeFactory mockPancakeFactory;
    MockPancakeRouter  mockPancake;
    MockChainlink      mockFeed;

    address owner   = address(this);
    address creator;
    address buyer;

    bytes32 vanitySalt;

    // ─── Setup ───────────────────────────────────────────────────────────────

    function setUp() public {
        creator = makeAddr("creator");
        buyer   = makeAddr("buyer");

        // Advance time so stale-oracle tests don't underflow (block.timestamp starts at 1)
        vm.warp(100_000);

        // Give creator enough BNB for the 0.01 ether creation fee
        vm.deal(creator, 1 ether);

        // 1. Etch a minimal ERC-20 at the BSC USDC address (18-decimal mock)
        vm.etch(USDC, address(new MockERC20("USDC", "USDC")).code);

        // 2. Deploy mocks (each increments this contract's nonce)
        mockAdapter        = new MockAsterAdapter();
        mockLP             = new MockERC20("LP", "LP");
        mockPancakeFactory = new MockPancakeFactory(address(mockLP));
        mockPancake        = new MockPancakeRouter(address(mockPancakeFactory));
        mockFeed           = new MockChainlink(FEED_PRICE);

        // 3. Deploy Factory (deploys Token+Pair impls internally — doesn't affect
        //    our nonce counter since those deploys happen inside Factory's constructor)
        factory = new Factory(owner);

        // 4. Pre-compute Bonding address so Router + LPLock can reference it
        //    at construction time (they take it as an immutable / constructor arg).
        //    After factory deploy: next 4 deploys are router, lpLock, insuranceFund, bonding.
        address bondingAddr = vm.computeCreateAddress(
            address(this), vm.getNonce(address(this)) + 3
        );

        // 5. Deploy remaining infrastructure
        router        = new Router(bondingAddr);
        lpLock        = new LPLock(bondingAddr, owner);
        insuranceFund = new InsuranceFund(address(this), address(mockAdapter), owner);
        bonding       = new Bonding(
            address(factory),
            address(router),
            address(mockAdapter),
            address(lpLock),
            address(insuranceFund),
            address(mockPancake),
            owner
        );
        assertEq(address(bonding), bondingAddr, "nonce prediction off");

        // 6. Wire Factory → Bonding
        factory.setBonding(address(bonding));

        // 7. Register Chainlink feed for NVDA
        bonding.setChainlinkFeed(NVDA, address(mockFeed));

        // 8. Mine a vanity salt (token address must end in 00000 hex)
        vanitySalt = _mineVanitySalt();

        // 9. Fund creator + buyer with USDC
        MockERC20(USDC).mint(creator, 100_000e18);
        MockERC20(USDC).mint(buyer,   200_000e18);

        vm.prank(creator);
        IERC20(USDC).approve(address(bonding), type(uint256).max);
        vm.prank(buyer);
        IERC20(USDC).approve(address(bonding), type(uint256).max);
    }

    // ─── Helpers ─────────────────────────────────────────────────────────────

    /// @dev Brute-force find a salt that produces a vanity token address (5 trailing zero hex).
    function _mineVanitySalt() internal view returns (bytes32) {
        address impl = factory.tokenImplementation();
        for (uint256 i = 0; ; i++) {
            bytes32 salt = bytes32(i);
            address predicted = Clones.predictDeterministicAddress(impl, salt, address(factory));
            if (uint160(predicted) & 0xFFFFF == 0) return salt;
        }
    }

    function _defaultParams() internal view returns (LaunchParams memory p) {
        p = LaunchParams({
            name:               "Test Token",
            symbol:             "TEST",
            underlyingAsset:    NVDA,
            direction:          Pair.Direction.LONG,
            leverageTenths:     15,
            virtualUsdcReserve: 3_000e18,         // overwritten by Bonding
            tokenSalt:          vanitySalt,
            minMarkPrice:       0,
            maxMarkPrice:       type(uint64).max
        });
    }

    /// @dev Launch a token with the creator wallet. Returns (token, pair).
    function _launch() internal returns (address token, address pair) {
        LaunchParams memory p = _defaultParams();
        vm.prank(creator);
        bonding.launchToken{value: 0.01 ether}(p, 50e18, creator); // $50 seed buy
        token = factory.predictTokenAddress(vanitySalt);
        pair  = factory.pairOf(token);
    }

    /// @dev Simulate Zap sending netUsdc to Bonding then calling buy().
    ///      In production Zap does this; for unit tests we inject USDC directly.
    function _buy(address token, uint256 netUsdc, address _buyer) internal {
        MockERC20(USDC).mint(address(bonding), netUsdc);
        vm.prank(_buyer);
        bonding.buy(token, netUsdc, 0, block.timestamp + 60, _buyer);
    }

    /// @dev Graduate by injecting enough USDC to cross $12K threshold.
    function _triggerGraduation(address token) internal {
        Pair p = Pair(factory.pairOf(token));
        uint256 raised = p.usdcRealRaised();
        uint256 needed = GRADUATION - raised + 1e18; // +$1 buffer
        _buy(token, needed, buyer);
        assertEq(uint8(p.state()), uint8(Pair.State.GRADUATING), "not GRADUATING");
    }

    // ─── launchToken tests ───────────────────────────────────────────────────

    function test_launch_createsTokenAndPair() public {
        (address token, address pair) = _launch();

        // Token and pair are registered
        assertEq(factory.pairOf(token), pair);
        assertEq(factory.tokenOf(pair), token);

        // Pair state is CURVE
        assertEq(uint8(Pair(pair).state()), uint8(Pair.State.CURVE));

        // Pair token reserve = CURVE_SUPPLY - seedBuyTokens (some tokens sold in seed)
        assertLt(Pair(pair).tokenReserve(), 750_000_000e18);
    }

    function test_launch_creatorReceivesTokens() public {
        (address token,) = _launch();
        assertGt(IERC20(token).balanceOf(creator), 0);
    }

    function test_launch_revertsOnInsufficientBNB() public {
        LaunchParams memory p = _defaultParams();
        MockERC20(USDC).mint(creator, 100e18);

        vm.prank(creator);
        vm.expectRevert(
            abi.encodeWithSelector(Bonding.InsufficientCreationFee.selector, 0, 0.01 ether)
        );
        bonding.launchToken{value: 0}(p, 50e18, creator);
    }

    function test_launch_revertsOnOraclePriceOutOfBand() public {
        LaunchParams memory p = _defaultParams();
        // Price = $100 (feed), set band to [$200, $300] → price below band
        p.minMarkPrice = 200e8;
        p.maxMarkPrice = 300e8;

        vm.prank(creator);
        vm.expectRevert(); // OraclePriceOutOfBand
        bonding.launchToken{value: 0.01 ether}(p, 50e18, creator);
    }

    function test_launch_revertsOnSeedTooSmall() public {
        LaunchParams memory p = _defaultParams();

        vm.prank(creator);
        vm.expectRevert(); // InsufficientAmount
        bonding.launchToken{value: 0.01 ether}(p, 1e18, creator); // $1 < $20 MIN_SEED_USDC
    }

    function test_launch_revertsOnStaleOracle() public {
        mockFeed.setStale(3_601); // sets updatedAt = now - 3601 (safe since block.timestamp = 100_000)
        LaunchParams memory p = _defaultParams();

        vm.prank(creator);
        vm.expectRevert(); // OracleStale
        bonding.launchToken{value: 0.01 ether}(p, 50e18, creator);
    }

    // ─── buy tests ───────────────────────────────────────────────────────────

    function test_buy_buyerReceivesTokens() public {
        (address token,) = _launch();

        uint256 buyUsdc = 100e18;
        uint256 before  = IERC20(token).balanceOf(buyer);

        _buy(token, buyUsdc, buyer);

        assertGt(IERC20(token).balanceOf(buyer), before);
    }

    function test_buy_usdcStaysInBonding() public {
        (address token,) = _launch();


        uint256 buyUsdc = 100e18;
        // We mint directly to bonding; after buy, USDC stays in Bonding (not yet used)
        MockERC20(USDC).mint(address(bonding), buyUsdc);
        uint256 beforeBal = IERC20(USDC).balanceOf(address(bonding));

        vm.prank(buyer);
        bonding.buy(token, buyUsdc, 0, block.timestamp + 60, buyer);

        // USDC balance should still be at least beforeBal (we didn't mint more in this call)
        assertEq(IERC20(USDC).balanceOf(address(bonding)), beforeBal);
    }

    function test_buy_revertsWhenGlobalPaused() public {
        (address token,) = _launch();


        bonding.setGlobalPause(true);

        MockERC20(USDC).mint(address(bonding), 100e18);
        vm.prank(buyer);
        vm.expectRevert(Bonding.Paused.selector);
        bonding.buy(token, 100e18, 0, block.timestamp + 60, buyer);
    }

    function test_buy_revertsWhenAssetPaused() public {
        (address token,) = _launch();


        bonding.setAssetPause(NVDA, true);

        MockERC20(USDC).mint(address(bonding), 100e18);
        vm.prank(buyer);
        vm.expectRevert(Bonding.Paused.selector);
        bonding.buy(token, 100e18, 0, block.timestamp + 60, buyer);
    }

    function test_buy_revertsWhenAsterUnavailable() public {
        (address token,) = _launch();

        mockAdapter.setCanOpen(false);

        MockERC20(USDC).mint(address(bonding), 100e18);
        vm.prank(buyer);
        vm.expectRevert(Bonding.AsterUnavailable.selector);
        bonding.buy(token, 100e18, 0, block.timestamp + 60, buyer);
    }

    function test_buy_revertsOnSlippage() public {
        (address token, address pair) = _launch();


        // Preview what we'd get
        (uint256 expectedOut,,) = router.previewBuy(pair, 100e18);

        MockERC20(USDC).mint(address(bonding), 100e18);
        vm.prank(buyer);
        vm.expectRevert(); // InsufficientAmount — minTokens too high
        bonding.buy(token, 100e18, expectedOut + 1, block.timestamp + 60, buyer);
    }

    function test_buy_revertsOnDeadline() public {
        (address token,) = _launch();


        MockERC20(USDC).mint(address(bonding), 100e18);
        vm.prank(buyer);
        vm.expectRevert(); // Router: expired
        bonding.buy(token, 100e18, 0, block.timestamp - 1, buyer);
    }

    function test_buy_triggersGraduating() public {
        (address token, address pair) = _launch();


        _triggerGraduation(token);

        assertEq(uint8(Pair(pair).state()), uint8(Pair.State.GRADUATING));
    }

    function test_buy_revertsInGraduatingState() public {
        (address token,) = _launch();


        _triggerGraduation(token);

        // Should revert because token is in GRADUATING state
        MockERC20(USDC).mint(address(bonding), 100e18);
        vm.prank(buyer);
        vm.expectRevert(); // WrongState
        bonding.buy(token, 100e18, 0, block.timestamp + 60, buyer);
    }

    // ─── sell tests ──────────────────────────────────────────────────────────

    function test_sell_returnsUSDCToSeller() public {
        (address token,) = _launch();


        // Give buyer some tokens first
        _buy(token, 500e18, buyer);
        uint256 tokenBal = IERC20(token).balanceOf(buyer);
        assertGt(tokenBal, 0, "buyer has no tokens");

        // Approve bonding for tokens
        vm.prank(buyer);
        IERC20(token).approve(address(bonding), tokenBal);

        uint256 usdcBefore = IERC20(USDC).balanceOf(buyer);

        vm.prank(buyer);
        bonding.sell(token, tokenBal / 2, 0, block.timestamp + 60, buyer);

        assertGt(IERC20(USDC).balanceOf(buyer), usdcBefore, "seller got no USDC");
    }

    function test_sell_revertsWhenPaused() public {
        (address token,) = _launch();


        _buy(token, 100e18, buyer);
        uint256 tokenBal = IERC20(token).balanceOf(buyer);

        vm.prank(buyer);
        IERC20(token).approve(address(bonding), tokenBal);

        bonding.setGlobalPause(true);

        vm.prank(buyer);
        vm.expectRevert(Bonding.Paused.selector);
        bonding.sell(token, tokenBal, 0, block.timestamp + 60, buyer);
    }

    function test_sell_revertsOnSlippage() public {
        (address token, address pair) = _launch();


        _buy(token, 500e18, buyer);
        uint256 tokenBal = IERC20(token).balanceOf(buyer);

        vm.prank(buyer);
        IERC20(token).approve(address(bonding), tokenBal);

        (uint256 expectedUsdc,,) = router.previewSell(pair, tokenBal / 2);

        vm.prank(buyer);
        vm.expectRevert(); // slippage
        bonding.sell(token, tokenBal / 2, expectedUsdc + 1e18, block.timestamp + 60, buyer);
    }

    function test_sell_revertsOnDeadline() public {
        (address token,) = _launch();


        _buy(token, 100e18, buyer);
        uint256 tokenBal = IERC20(token).balanceOf(buyer);
        vm.prank(buyer);
        IERC20(token).approve(address(bonding), tokenBal);

        vm.prank(buyer);
        vm.expectRevert(Bonding.DeadlineExpired.selector);
        bonding.sell(token, tokenBal, 0, block.timestamp - 1, buyer);
    }

    // ─── finalizeGraduation tests ─────────────────────────────────────────────

    function test_graduation_requiresGraduatingState() public {
        (address token,) = _launch();

        vm.expectRevert(); // WrongState
        bonding.finalizeGraduation(token, PRICE_E8, 0, block.timestamp + 60);
    }

    function test_graduation_burnsUnsoldTokens() public {
        (address token, address pair) = _launch();


        _triggerGraduation(token);
        // Capture tokenReserve AFTER the graduation buy (which reduces the reserve)
        uint256 unsold = Pair(pair).tokenReserve();

        // Before finalize: total supply = Token.TOTAL_SUPPLY
        uint256 supplyBefore = Token(token).totalSupply();

        bonding.finalizeGraduation(token, PRICE_E8, 0, block.timestamp + 60);

        // After: unsold tokens burned
        uint256 supplyAfter = Token(token).totalSupply();
        assertEq(supplyBefore - supplyAfter, unsold, "wrong burn amount");
    }

    function test_graduation_setsGraduatedState() public {
        (address token, address pair) = _launch();


        _triggerGraduation(token);
        bonding.finalizeGraduation(token, PRICE_E8, 0, block.timestamp + 60);

        assertEq(uint8(Pair(pair).state()), uint8(Pair.State.GRADUATED));
    }

    function test_graduation_locksLP() public {
        (address token,) = _launch();


        _triggerGraduation(token);
        bonding.finalizeGraduation(token, PRICE_E8, 0, block.timestamp + 60);

        // LPLock should have a record
        (address lpTok,, uint256 lockedAt) = lpLock.locks(token);
        assertGt(lockedAt, 0, "LP not locked");
        assertEq(lpTok, address(mockLP), "wrong LP token");
    }

    function test_graduation_sendsUSDCToAsterAdapter() public {
        (address token,) = _launch();


        _triggerGraduation(token);

        uint256 adapterBefore = IERC20(USDC).balanceOf(address(mockAdapter));

        bonding.finalizeGraduation(token, PRICE_E8, 0, block.timestamp + 60);

        // Mock adapter should have received asterUsdc
        assertGt(IERC20(USDC).balanceOf(address(mockAdapter)), adapterBefore);
    }

    function test_graduation_revertsOnLPSlippage() public {
        (address token,) = _launch();


        _triggerGraduation(token);

        vm.expectRevert(); // LP slippage — asking for more LP than mock returns
        bonding.finalizeGraduation(token, PRICE_E8, type(uint256).max, block.timestamp + 60);
    }

    // ─── Pause tests ─────────────────────────────────────────────────────────

    function test_pause_onlyOwner() public {
        vm.prank(buyer);
        vm.expectRevert(); // Ownable: not owner
        bonding.setGlobalPause(true);
    }

    function test_assetPause_onlyPausesSpecificAsset() public {
        (address token,) = _launch();


        // Pause a DIFFERENT asset
        bonding.setAssetPause(address(0xDEAD), true);

        // Buy on NVDA token should still work
        _buy(token, 100e18, buyer);
        assertGt(IERC20(token).balanceOf(buyer), 0);
    }

    // ─── Oracle tests ─────────────────────────────────────────────────────────

    function test_oracle_noFeedReverts() public {
        // Use an asset with no registered feed
        LaunchParams memory p = _defaultParams();
        p.underlyingAsset = address(0xBEEF); // no feed registered

        MockERC20(USDC).mint(creator, 100e18);
        vm.prank(creator);
        vm.expectRevert(); // NoFeedForAsset
        bonding.launchToken{value: 0.01 ether}(p, 50e18, creator);
    }

    function test_setChainlinkFeed_onlyOwner() public {
        vm.prank(buyer);
        vm.expectRevert();
        bonding.setChainlinkFeed(NVDA, address(mockFeed));
    }

    // ─── Admin tests ─────────────────────────────────────────────────────────

    function test_withdrawBNB() public {
        vm.deal(address(bonding), 1 ether);
        uint256 before = address(this).balance;
        bonding.withdrawBNB(payable(address(this)));
        assertEq(address(this).balance, before + 1 ether);
    }

    function test_setAsterAdapter_onlyOwner() public {
        vm.prank(buyer);
        vm.expectRevert();
        bonding.setAsterAdapter(address(1));
    }

    receive() external payable {}
}
