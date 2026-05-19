// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// ─────────────────────────────────────────────────────────────────────────────
// DeployLocal.s.sol — Deploy to Anvil and write addresses to apps/web/.env.local
//
// Usage:
//   anvil  (in another terminal)
//   forge script script/DeployLocal.s.sol --rpc-url http://localhost:8545 \
//         --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80 \
//         --broadcast
//
// Anvil default accounts (first key shown above):
//   Address: 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266
// ─────────────────────────────────────────────────────────────────────────────

import "forge-std/Script.sol";
import {Factory}       from "../src/Factory.sol";
import {AsterAdapter}  from "../src/AsterAdapter.sol";
import {FeeVault}      from "../src/FeeVault.sol";
import {LPLock}        from "../src/LPLock.sol";
import {InsuranceFund} from "../src/InsuranceFund.sol";
import {Router}        from "../src/Router.sol";
import {Bonding}       from "../src/Bonding.sol";
import {Zap}           from "../src/Zap.sol";
import {OpenDataInput, ApolloXPosition} from "../src/interfaces/IApolloX.sol";

// ── Local mocks (only used in DeployLocal — not deployed on BSC) ─────────────

contract MockUsdc {
    string  public name     = "USD Coin";
    string  public symbol   = "USDC";
    uint8   public decimals = 18;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    function mint(address to, uint256 amt) external {
        balanceOf[to] += amt; totalSupply += amt;
        emit Transfer(address(0), to, amt);
    }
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

contract MockAsterTrading {
    // Minimal stub — no actual trading logic for local testing
    function openMarketTrade(OpenDataInput memory) external pure {}
    function getPositionByHashV2(bytes32) external pure returns (ApolloXPosition memory p) { return p; }
}

contract MockChainlink {
    int256  public price     = 100e8; // $100
    uint256 public updatedAt;
    constructor() { updatedAt = block.timestamp; }
    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return (0, price, 0, updatedAt, 0);
    }
    /// @dev Call this from a script or keeper to refresh the staleness timestamp for local dev.
    function update() external { updatedAt = block.timestamp; }
}

contract MockPancakeFactory {
    address public immutable lpToken;
    mapping(bytes32 => address) private _pairs;

    constructor(address lp) { lpToken = lp; }

    function createPair(address a, address b) external returns (address) {
        bytes32 k = keccak256(abi.encodePacked(a < b ? a : b, a < b ? b : a));
        _pairs[k] = lpToken; return lpToken;
    }
    function getPair(address a, address b) external view returns (address) {
        bytes32 k = keccak256(abi.encodePacked(a < b ? a : b, a < b ? b : a));
        return _pairs[k];
    }
}

contract MockLPToken {
    string  public name     = "LP Token";
    string  public symbol   = "LP";
    uint8   public decimals = 18;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    function mint(address to, uint256 amt) external {
        balanceOf[to] += amt; totalSupply += amt;
        emit Transfer(address(0), to, amt);
    }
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

contract MockPancakeRouter {
    address public immutable _factory;

    constructor(address f) { _factory = f; }

    function factory() external view returns (address) { return _factory; }

    function addLiquidity(
        address tokenA, address tokenB,
        uint256 amountADesired, uint256 amountBDesired,
        uint256, uint256,
        address to, uint256
    ) external returns (uint256, uint256, uint256 liquidity) {
        // pull both tokens
        (bool okA,) = tokenA.call(abi.encodeWithSignature(
            "transferFrom(address,address,uint256)", msg.sender, address(this), amountADesired));
        (bool okB,) = tokenB.call(abi.encodeWithSignature(
            "transferFrom(address,address,uint256)", msg.sender, address(this), amountBDesired));
        require(okA && okB, "MockRouter: pull failed");

        liquidity = 1_000e18;
        address lp = MockPancakeFactory(_factory).lpToken();
        MockLPToken(lp).mint(to, liquidity);
        return (amountADesired, amountBDesired, liquidity);
    }
}

// ── Deploy script ─────────────────────────────────────────────────────────────

contract DeployLocal is Script {

    // BSC USDC address — we will etch a mock here
    address constant USDC = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;

    // Mock underlying asset for the demo token
    address constant DEMO_ASSET = address(0xCAFEBABE);

    struct Deployed {
        address factory;
        address feeVault;
        address router;
        address insuranceFund;
        address bonding;
        address zap;
        address mockFeed;
    }

    function run() external {
        uint256 pk       = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(pk);
        vm.startBroadcast(pk);
        Deployed memory d = _deployAll(deployer);
        _wireAll(d, deployer);
        vm.stopBroadcast();
        _writeEnv(d);
    }

    function _deployAll(address deployer) internal returns (Deployed memory d) {
        // ── 1. Etch USDC mock at BSC address ──────────────────────────────────
        { MockUsdc mockUsdc = new MockUsdc();
          vm.etch(USDC, address(mockUsdc).code); }
        MockUsdc(USDC).mint(deployer, 1_000_000e18);

        // ── 2. Mock external protocols ─────────────────────────────────────────
        MockPancakeRouter pancakeRouter;
        { MockLPToken       lpToken       = new MockLPToken();
          MockPancakeFactory pf            = new MockPancakeFactory(address(lpToken));
          pancakeRouter = new MockPancakeRouter(address(pf)); }
        d.mockFeed = address(new MockChainlink());

        // ── 3. Protocol contracts ──────────────────────────────────────────────
        d.factory  = address(new Factory(deployer));
        d.feeVault = address(new FeeVault(deployer, deployer, deployer));

        // Pre-compute Bonding address (nonce + 4 from here).
        address predictedBonding;
        { uint256 nonce = vm.getNonce(deployer);
          predictedBonding = vm.computeCreateAddress(deployer, nonce + 4); }

        address asterAdapter;
        { MockAsterTrading at = new MockAsterTrading();
          asterAdapter = address(new AsterAdapter(address(at), predictedBonding, deployer)); }

        d.router = address(new Router(predictedBonding));
        address lpLock        = address(new LPLock(predictedBonding, deployer));
        d.insuranceFund       = address(new InsuranceFund(deployer, asterAdapter, deployer));

        d.bonding = address(new Bonding(
            d.factory, d.router, asterAdapter, lpLock, d.insuranceFund,
            address(pancakeRouter), deployer
        ));
        require(d.bonding == predictedBonding, "DeployLocal: nonce drift");

        d.zap = address(new Zap(d.bonding, d.feeVault, d.insuranceFund, d.factory));
    }

    function _wireAll(Deployed memory d, address deployer) internal {
        Factory(d.factory).setBonding(d.bonding);
        FeeVault(d.feeVault).setZap(d.zap);
        InsuranceFund(d.insuranceFund).setZap(d.zap);
        Bonding(payable(d.bonding)).setChainlinkFeed(DEMO_ASSET, d.mockFeed);

        console2.log("=== ASTRAL.FUN LOCAL DEPLOY ===");
        console2.log("Deployer:       ", deployer);
        console2.log("USDC (mock):    ", USDC);
        console2.log("Factory:        ", d.factory);
        console2.log("Bonding:        ", d.bonding);
        console2.log("Router:         ", d.router);
        console2.log("Zap:            ", d.zap);
        console2.log("FeeVault:       ", d.feeVault);
        console2.log("InsuranceFund:  ", d.insuranceFund);
        console2.log("Demo asset:     ", DEMO_ASSET);
        console2.log("Deployer USDC:  1,000,000 (minted)");
    }

    function _writeEnv(Deployed memory d) internal {
        string memory part1 = string(abi.encodePacked(
            "NEXT_PUBLIC_CHAIN=anvil\n",
            "NEXT_PUBLIC_ZAP_ADDRESS=",     vm.toString(d.zap),     "\n",
            "NEXT_PUBLIC_BONDING_ADDRESS=", vm.toString(d.bonding), "\n",
            "NEXT_PUBLIC_FACTORY_ADDRESS=", vm.toString(d.factory), "\n"
        ));
        string memory part2 = string(abi.encodePacked(
            "NEXT_PUBLIC_ROUTER_ADDRESS=",    vm.toString(d.router),        "\n",
            "NEXT_PUBLIC_FEEVAULT_ADDRESS=",  vm.toString(d.feeVault),      "\n",
            "NEXT_PUBLIC_INSURANCE_ADDRESS=", vm.toString(d.insuranceFund), "\n",
            "NEXT_PUBLIC_WALLETCONNECT_PROJECT_ID=demo\n"
        ));
        vm.writeFile("../../apps/web/.env.local", string(abi.encodePacked(part1, part2)));
        console2.log(".env.local written to apps/web/");
        console2.log("\nNext: cd apps/web && npm install && npm run dev");
    }
}
