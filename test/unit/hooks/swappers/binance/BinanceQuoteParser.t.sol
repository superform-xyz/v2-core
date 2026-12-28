// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";

import { BinanceAPIParser } from "../../../../utils/parsers/BinanceAPIParser.sol";

/// @title BinanceQuoteParserTest
/// @notice Deterministic (no network, no credentials): what `BinanceAPIParser` accepts and refuses, and the
///         exact query string the ffi script signs. Runs in CI; the suites that call the live API do not.
contract BinanceQuoteParserTest is Test, BinanceAPIParser {
    address internal constant USDT = 0x55d398326f99059fF775485246999027B3197955;
    address internal constant AAPLB = 0x431a3BEE82E2ca41e49895CbECE5bB0F76A89b7A;
    address internal constant ROUTER = 0xB44446b0c8E56988c34f7Ff73Ae904982b5FdDA5;
    address internal constant WALLET = 0x000000000000000000000000000000000000dEaD;

    string internal constant TX =
        '{"from":"0x000000000000000000000000000000000000dEaD","to":"0xB44446b0c8E56988c34f7Ff73Ae904982b5FdDA5","data":"0xad43f73d0102","value":"0","minReceiveAmount":"2844448273131991037","slippagePercent":"1"}';

    /*//////////////////////////////////////////////////////////////
                           A RECORDED RESPONSE
    //////////////////////////////////////////////////////////////*/

    /// @notice A body the API returned on 2026-12-28 for 1,000 USDT -> AAPLB (pools only), stored verbatim
    function test_Parse_RecordedPoolsResponse() public view {
        string memory json = vm.readFile("test/integration/binance/fixtures/quote_and_swap_pools.json");
        BinanceSwapTx memory q = binanceParseQuoteAndSwap(json);
        assertEq(q.to, ROUTER, "tx.to");
        assertEq(bytes4(q.data), bytes4(0xad43f73d), "LiquidMesh swap selector");
        assertGt(q.data.length, 4, "calldata body");
        assertEq(q.value, 0, "tx.value");
        assertEq(q.minReceiveAmount, 2_844_448_273_131_991_037, "tx.minReceiveAmount");
        assertFalse(q.makerLeg, "Uniswap V3 / PancakeSwap sources: no maker leg");
    }

    /*//////////////////////////////////////////////////////////////
                               MAKER LEGS
    //////////////////////////////////////////////////////////////*/

    function test_Parse_MakerLeg_FromTheRouteSources() public view {
        assertFalse(binanceParseQuoteAndSwap(_ok(_route("Uniswap V3", "PancakeSwap V3"))).makerLeg, "pools only");
        assertTrue(binanceParseQuoteAndSwap(_ok(_route("Uniswap V3", "Rfq Neptunex"))).makerLeg, "second source");
        assertTrue(binanceParseQuoteAndSwap(_ok(_route("Rfq Neptunex", "Uniswap V3"))).makerLeg, "first source");
        // The label is the `Rfq ` prefix of a source name, not the letters anywhere in the body
        assertFalse(binanceParseQuoteAndSwap(_ok(_route("Uniswap V3", "PancakeSwap Rfq"))).makerLeg, "not a prefix");
        assertFalse(binanceParseQuoteAndSwap(_ok(_route("Uniswap V3", "Rfqish"))).makerLeg, "prefix needs the space");
    }

    /// @notice The old substring parser read `"dexName":"Rfq ` anywhere in the body. A token symbol or a message
    ///         carrying that text is not a route source
    function test_Parse_MakerLeg_IgnoresTheLabelOutsideTheRoute() public view {
        string memory json = string.concat(
            '{"code":0,"msg":"\\"dexName\\":\\"Rfq Neptunex\\"","success":true,"data":{"executionMode":"SWAP","rfq":null,',
            '"routerResult":{"dexRouterList":',
            _route("Uniswap V3", "PancakeSwap V3"),
            '},"tx":',
            TX,
            "}}"
        );
        assertFalse(binanceParseQuoteAndSwap(json).makerLeg, "text in another field is not a maker leg");
    }

    /*//////////////////////////////////////////////////////////////
                          STATUS IS CHECKED FIRST
    //////////////////////////////////////////////////////////////*/

    function test_Parse_ErrorBody_IsAnApiError() public {
        string memory json =
            '{"code":40001,"msg":"Parameter [amount] error","data":null,"timestamp":1798447117166,"success":false}';
        vm.expectRevert(abi.encodeWithSelector(ApiError.selector, 40_001, json));
        this.parse(json);
    }

    /// @notice A complete `tx` object under a failing status is still a failure. The old parser accepted any
    ///         body that contained `"tx":{`
    function test_Parse_FailingStatusWithATxObject_IsAnApiError() public {
        string memory json = _body("40465", "false", "SWAP", "null", _route("Uniswap V3", "PancakeSwap V3"), TX);
        vm.expectRevert(abi.encodeWithSelector(ApiError.selector, 40_465, json));
        this.parse(json);

        json = _body("0", "false", "SWAP", "null", _route("Uniswap V3", "PancakeSwap V3"), TX);
        vm.expectRevert(abi.encodeWithSelector(ApiError.selector, 0, json));
        this.parse(json);
    }

    /// @notice The gateway's own errors (throttling, bad key) have no `success` field. They are API errors with
    ///         their code, which is what lets `_quote` wait and retry on a duplicate request
    function test_Parse_GatewayErrorBody_WithoutSuccessField_IsAnApiError() public {
        string memory json = '{"data":"","code":40103,"timestamp":1798447117166,"msg":"Duplicate request detected"}';
        vm.expectRevert(abi.encodeWithSelector(ApiError.selector, 40_103, json));
        this.parse(json);
        try this.parse(json) {
            fail();
        } catch (bytes memory reason) {
            assertTrue(binanceIsThrottle(reason), "a duplicate request is retried");
        }
    }

    function test_Parse_NoStatus_IsAMissingField() public {
        vm.expectRevert(abi.encodeWithSelector(MissingField.selector, ".code"));
        this.parse('{"data":{"tx":{}}}');
        vm.expectRevert(abi.encodeWithSelector(MissingField.selector, ".success"));
        this.parse('{"code":0,"data":{"tx":{}}}');
    }

    /*//////////////////////////////////////////////////////////////
                       ONLY A STANDARD SWAP IS USABLE
    //////////////////////////////////////////////////////////////*/

    function test_Parse_RfqExecutionMode_Refused() public {
        string memory json = _body("0", "true", "RFQ", "null", _route("Rfq Neptunex", "Uniswap V3"), TX);
        vm.expectRevert(abi.encodeWithSelector(UnexpectedExecutionMode.selector, json));
        this.parse(json);
    }

    /// @notice An `rfq` object is an order for the taker to sign: the Strategy cannot sign, the hook cannot use it
    function test_Parse_RfqObject_Refused() public {
        string memory json =
            _body("0", "true", "SWAP", '{"typedDataToSign":{}}', _route("Rfq Neptunex", "Uniswap V3"), TX);
        vm.expectRevert(abi.encodeWithSelector(UnexpectedExecutionMode.selector, json));
        this.parse(json);

        // however little the object holds
        json = _body("0", "true", "SWAP", "{}", _route("Rfq Neptunex", "Uniswap V3"), TX);
        vm.expectRevert(abi.encodeWithSelector(UnexpectedExecutionMode.selector, json));
        this.parse(json);
        json = _body("0", "true", "SWAP", '{"nonce":0}', _route("Rfq Neptunex", "Uniswap V3"), TX);
        vm.expectRevert(abi.encodeWithSelector(UnexpectedExecutionMode.selector, json));
        this.parse(json);
    }

    function test_Parse_MissingTxField_IsAMissingField() public {
        string memory noMin =
            '{"from":"0x000000000000000000000000000000000000dEaD","to":"0xB44446b0c8E56988c34f7Ff73Ae904982b5FdDA5","data":"0xad43f73d0102","value":"0"}';
        vm.expectRevert(abi.encodeWithSelector(MissingField.selector, ".data.tx.minReceiveAmount"));
        this.parse(_body("0", "true", "SWAP", "null", _route("Uniswap V3", "PancakeSwap V3"), noMin));

        // a route with no source, and a source without a name
        vm.expectRevert(abi.encodeWithSelector(MissingField.selector, ".data.routerResult.dexRouterList[0]"));
        this.parse(_body("0", "true", "SWAP", "null", "[]", TX));
        vm.expectRevert(
            abi.encodeWithSelector(MissingField.selector, ".data.routerResult.dexRouterList[1].dexProtocol.dexName")
        );
        this.parse(
            _body("0", "true", "SWAP", "null", '[{"dexProtocol":{"dexName":"Uniswap V3"}},{"poolAddress":"0x00"}]', TX)
        );
    }

    /*//////////////////////////////////////////////////////////////
                         WHAT A CALLER MAY RETRY
    //////////////////////////////////////////////////////////////*/

    function test_Throttle_OnlyTheThreeTransientCodes() public pure {
        assertTrue(binanceIsThrottle(abi.encodeWithSelector(ApiError.selector, 40_103, "dup")), "duplicate request");
        assertTrue(binanceIsThrottle(abi.encodeWithSelector(ApiError.selector, 42_900, "rate")), "rate limit");
        assertTrue(binanceIsThrottle(abi.encodeWithSelector(ApiError.selector, 40_465, "ise")), "transient server");
        assertFalse(binanceIsThrottle(abi.encodeWithSelector(ApiError.selector, 40_101, "key")), "invalid API key");
        assertFalse(binanceIsThrottle(abi.encodeWithSelector(ApiError.selector, 40_001, "param")), "bad parameter");
        // A code quoted inside another error's text is not a status
        assertFalse(
            binanceIsThrottle(abi.encodeWithSelector(UnexpectedExecutionMode.selector, '"code":40103')), "other error"
        );
        assertFalse(binanceIsThrottle(abi.encodeWithSelector(EmptyResponse.selector)), "empty response");
        assertFalse(binanceIsThrottle(""), "no reason");
    }

    /*//////////////////////////////////////////////////////////////
                        THE REQUEST THAT IS SIGNED
    //////////////////////////////////////////////////////////////*/

    /// @notice Pins the query string byte for byte. The API reads only the key spelled `enableRFQ`: any other
    ///         casing is ignored and bStock pairs then default to RFQ on, so a pools-only request would silently
    ///         come back with market-maker legs
    function test_Query_EnableRFQ_ExactParameter() public {
        string memory head = "amount=10000000000000000000000&binanceChainId=56&enableRFQ=";
        string memory tail = string.concat(
            "&fromTokenAddress=0x55d398326f99059ff775485246999027b3197955&slippagePercent=1",
            "&toTokenAddress=0x431a3bee82e2ca41e49895cbece5bb0f76a89b7a",
            "&userWalletAddress=0x000000000000000000000000000000000000dead&vendor=LiquidMesh"
        );
        assertEq(
            binanceQuoteAndSwapQuery(56, USDT, AAPLB, 10_000e18, WALLET, "1", false),
            string.concat(head, "false", tail),
            "pools only"
        );
        assertEq(
            binanceQuoteAndSwapQuery(56, USDT, AAPLB, 10_000e18, WALLET, "1", true),
            string.concat(head, "true", tail),
            "market makers allowed"
        );
    }

    /*//////////////////////////////////////////////////////////////
                                 HELPERS
    //////////////////////////////////////////////////////////////*/

    function parse(string memory json) external view returns (BinanceSwapTx memory) {
        return binanceParseQuoteAndSwap(json);
    }

    function _ok(string memory route) internal pure returns (string memory) {
        return _body("0", "true", "SWAP", "null", route, TX);
    }

    function _route(string memory a, string memory b) internal pure returns (string memory) {
        return string.concat(
            '[{"dexProtocol":{"dexName":"',
            a,
            '","percent":"20.00"}},{"dexProtocol":{"dexName":"',
            b,
            '","percent":"80.00"}}]'
        );
    }

    function _body(
        string memory code,
        string memory success,
        string memory mode,
        string memory rfq,
        string memory route,
        string memory swapTx
    )
        internal
        pure
        returns (string memory)
    {
        return string.concat(
            string.concat('{"code":', code, ',"msg":"m","success":', success, ',"data":{"executionMode":"', mode),
            string.concat('","rfq":', rfq, ',"routerResult":{"dexRouterList":', route, '},"tx":', swapTx, "}}")
        );
    }
}
