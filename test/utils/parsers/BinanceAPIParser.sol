// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.30;

import { CommonBase } from "forge-std/Base.sol";
import "@openzeppelin/contracts/utils/Strings.sol";

import { BaseAPIParser } from "./BaseAPIParser.sol";

/// @title BinanceAPIParser
/// @notice Helper for calling the Binance Web3 Trading API (DEX aggregator) from Solidity tests.
/// @dev The API requires an HMAC-signed GET (`X-OC-APIKEY` / `X-OC-TIMESTAMP` / `X-OC-SIGN`), which
///      surl cannot produce, so the request goes through `vm.ffi` → `binance_quote_and_swap.sh`
///      (curl + openssl). The script prints the raw JSON body; this contract reads it with the JSON
///      cheatcodes (no substring matching): the status first, then `data.tx` and the route.
///      Env: `BINANCE_WEB3_API_KEY`, `BINANCE_WEB3_SECRET_KEY`, optional `BINANCE_WEB3_API_BASE`.
abstract contract BinanceAPIParser is CommonBase, BaseAPIParser {
    using Strings for uint256;

    string internal constant BINANCE_API_KEY_ENV = "BINANCE_WEB3_API_KEY";
    string internal constant BINANCE_SECRET_KEY_ENV = "BINANCE_WEB3_SECRET_KEY";
    string internal constant BINANCE_FFI_SCRIPT = "test/utils/parsers/binance_quote_and_swap.sh";

    /// @dev API status codes a caller may wait on and retry: the same request twice in one second, the rate
    ///      limit, and a transient server error seen under parallel load
    uint256 internal constant BINANCE_CODE_DUPLICATE_REQUEST = 40_103;
    uint256 internal constant BINANCE_CODE_RATE_LIMIT = 42_900;
    uint256 internal constant BINANCE_CODE_INTERNAL_ERROR = 40_465;

    /// @dev The subset of `data.tx` the hook needs, plus whether the route has a market-maker leg.
    struct BinanceSwapTx {
        address to;
        bytes data;
        uint256 value;
        uint256 minReceiveAmount;
        /// @dev A route source named `Rfq <maker>` (e.g. `Rfq Neptunex`): filled by a market maker, not a pool
        bool makerLeg;
    }

    /// @notice Transport failure: the ffi command produced no body. The only condition a test may skip on.
    error EmptyResponse();
    /// @notice The API answered with a status other than success (`code != 0` or `success != true`).
    error ApiError(uint256 code, string body);
    /// @notice The API answered with something other than a standard swap (e.g. a standalone RFQ order).
    error UnexpectedExecutionMode(string body);
    /// @notice A success body without one of the fields this parser reads: the response shape changed.
    error MissingField(string path);

    function binanceCredentialsPresent() internal view returns (bool) {
        return bytes(vm.envOr(BINANCE_API_KEY_ENV, string(""))).length != 0
            && bytes(vm.envOr(BINANCE_SECRET_KEY_ENV, string(""))).length != 0;
    }

    /// @notice GET /api/v1/dex/aggregator/quote-and-swap with `vendor=LiquidMesh`.
    /// @dev `enableRFQ` decides whether market makers may fill part of the route. Either way the response must
    ///      be a standard swap (`executionMode` SWAP, no `rfq` object): the hook only takes router calldata, and
    ///      a standalone RFQ order (typed data for the taker to sign) reverts here as `UnexpectedExecutionMode`.
    ///      bStock pairs default to RFQ on when the flag is absent or misspelled.
    /// @param chainId Binance chain id (56 = BSC)
    /// @param fromToken Sell token
    /// @param toToken Buy token
    /// @param amount Sell amount, smallest unit
    /// @param wallet Transaction sender / receiver
    /// @param slippagePercent e.g. "1" for 1%
    /// @param enableRFQ true: market makers may fill legs of the route; false: pools only
    function binanceQuoteAndSwap(
        uint64 chainId,
        address fromToken,
        address toToken,
        uint256 amount,
        address wallet,
        string memory slippagePercent,
        bool enableRFQ
    )
        internal
        returns (BinanceSwapTx memory swapTx)
    {
        string memory json = string(
            vm.ffi(_binanceCommand(chainId, fromToken, toToken, amount, wallet, slippagePercent, enableRFQ, false))
        );
        // Transport-level failure (no body at all) → callers may SKIP. Everything else is a FAILURE:
        // an API error body, a changed response shape or a parse problem must never read as green.
        if (bytes(json).length == 0) revert EmptyResponse();
        return binanceParseQuoteAndSwap(json);
    }

    /// @notice The exact query string the script signs and sends, without sending it. No credentials needed.
    /// @dev What a deterministic test pins: the parameter names (`enableRFQ` in that casing) and their order
    function binanceQuoteAndSwapQuery(
        uint64 chainId,
        address fromToken,
        address toToken,
        uint256 amount,
        address wallet,
        string memory slippagePercent,
        bool enableRFQ
    )
        internal
        returns (string memory)
    {
        return string(
            vm.ffi(_binanceCommand(chainId, fromToken, toToken, amount, wallet, slippagePercent, enableRFQ, true))
        );
    }

    /// @notice Reads a `quote-and-swap` response body.
    /// @dev Order matters: the status is validated before any field is trusted.
    ///      Error bodies: {"code":40001,"msg":"Parameter [amount]
    /// error…","data":null,"success":false,"timestamp":…}
    ///                    {"data":"","code":40103,"timestamp":…,"msg":"Duplicate request detected"}
    ///      Success body: {"code":0,"msg":"success","success":true,"data":{"executionMode":"SWAP","rfq":null,
    ///                     "routerResult":{"dexRouterList":[{"dexProtocol":{"dexName":"Uniswap V3",...},...}]},
    ///                     "tx":{"to":"0x…","data":"0x…","value":"0","minReceiveAmount":"…",...}}}
    function binanceParseQuoteAndSwap(string memory json) internal view returns (BinanceSwapTx memory swapTx) {
        // Gateway-level errors (throttling, bad key) carry `code` and no `success` field, so `code` is read first
        _requireField(json, ".code");
        uint256 code = vm.parseJsonUint(json, ".code");
        if (code != 0) revert ApiError(code, json);
        _requireField(json, ".success");
        if (!vm.parseJsonBool(json, ".success")) revert ApiError(code, json);

        _requireField(json, ".data.executionMode");
        _requireField(json, ".data.rfq");
        // `rfq` must be JSON null: an object there is an order for the taker to sign, which the hook cannot use
        if (
            keccak256(bytes(vm.parseJsonString(json, ".data.executionMode"))) != keccak256("SWAP")
                || !_isJsonNull(json, ".data.rfq")
        ) revert UnexpectedExecutionMode(json);

        _requireField(json, ".data.tx.to");
        _requireField(json, ".data.tx.data");
        _requireField(json, ".data.tx.value");
        _requireField(json, ".data.tx.minReceiveAmount");
        _requireField(json, ".data.routerResult.dexRouterList");
        swapTx.to = vm.parseJsonAddress(json, ".data.tx.to");
        swapTx.data = vm.parseJsonBytes(json, ".data.tx.data");
        swapTx.value = vm.parseJsonUint(json, ".data.tx.value");
        swapTx.minReceiveAmount = vm.parseJsonUint(json, ".data.tx.minReceiveAmount");

        // Every source of the route, by index: a wildcard path cannot be read as a typed array
        uint256 sources;
        for (;; ++sources) {
            string memory hop = string.concat(".data.routerResult.dexRouterList[", sources.toString(), "]");
            if (!vm.keyExistsJson(json, hop)) break;
            string memory namePath = string.concat(hop, ".dexProtocol.dexName");
            _requireField(json, namePath);
            if (_startsWith(vm.parseJsonString(json, namePath), "Rfq ")) swapTx.makerLeg = true;
        }
        if (sources == 0) revert MissingField(".data.routerResult.dexRouterList[0]");
    }

    /// @notice The status code of a reverted `binanceQuoteAndSwap`, when the revert is an `ApiError`
    function binanceApiErrorCode(bytes memory reason) internal pure returns (bool isApiError, uint256 code) {
        if (reason.length < 36 || bytes4(reason) != ApiError.selector) return (false, 0);
        assembly {
            code := mload(add(reason, 36))
        }
        return (true, code);
    }

    /// @notice Only a duplicate request, the rate limit and a transient server error are worth a retry; any
    ///         other API error, a changed response shape or a parse problem must fail the test
    function binanceIsThrottle(bytes memory reason) internal pure returns (bool) {
        (bool isApiError, uint256 code) = binanceApiErrorCode(reason);
        return isApiError
            && (code == BINANCE_CODE_DUPLICATE_REQUEST
                || code == BINANCE_CODE_RATE_LIMIT
                || code == BINANCE_CODE_INTERNAL_ERROR);
    }

    /*//////////////////////////////////////////////////////////////
                                INTERNALS
    //////////////////////////////////////////////////////////////*/

    function _binanceCommand(
        uint64 chainId,
        address fromToken,
        address toToken,
        uint256 amount,
        address wallet,
        string memory slippagePercent,
        bool enableRFQ,
        bool printQueryOnly
    )
        private
        pure
        returns (string[] memory cmd)
    {
        cmd = new string[](printQueryOnly ? 10 : 9);
        cmd[0] = "bash";
        cmd[1] = BINANCE_FFI_SCRIPT;
        cmd[2] = uint256(chainId).toString();
        cmd[3] = toChecksumString(fromToken);
        cmd[4] = toChecksumString(toToken);
        cmd[5] = amount.toString();
        cmd[6] = toChecksumString(wallet);
        cmd[7] = slippagePercent;
        cmd[8] = enableRFQ ? "true" : "false";
        if (printQueryOnly) cmd[9] = "--print-query";
    }

    function _requireField(string memory json, string memory path) private view {
        if (!vm.keyExistsJson(json, path)) revert MissingField(path);
    }

    /// @dev `parseJson` encodes null as one zero word. An object never passes: `{}` encodes as empty bytes, and
    ///      an object whose encoding happens to be a zero word (`{"x":0}`) has a child key
    function _isJsonNull(string memory json, string memory path) private view returns (bool) {
        return keccak256(vm.parseJson(json, path)) == keccak256(abi.encode(uint256(0)))
            && !vm.keyExistsJson(json, string.concat(path, ".*"));
    }

    function _startsWith(string memory s, string memory prefix) private pure returns (bool) {
        bytes memory a = bytes(s);
        bytes memory b = bytes(prefix);
        if (a.length < b.length) return false;
        for (uint256 i; i < b.length; ++i) {
            if (a[i] != b[i]) return false;
        }
        return true;
    }
}
