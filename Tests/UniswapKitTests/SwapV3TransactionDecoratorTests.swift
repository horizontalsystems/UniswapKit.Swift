import EvmKit
@testable import UniswapKit
import XCTest

final class SwapV3TransactionDecoratorTests: XCTestCase {
    private let chain = Chain.ethereum
    private let user = Address(raw: Data(repeating: 1, count: 20))
    private let weth = Address(raw: Data(repeating: 2, count: 20))
    private let tokenA = Address(raw: Data(repeating: 3, count: 20))
    private let tokenB = Address(raw: Data(repeating: 4, count: 20))
    private let attacker = Address(raw: Data(repeating: 9, count: 20))

    private lazy var eth = Token.eth(wethAddress: weth)
    private lazy var erc20A = Token.erc20(address: tokenA, decimals: 18)
    private lazy var erc20B = Token.erc20(address: tokenB, decimals: 18)

    private func transactionData(type: TradeType, tokenIn: Token, tokenOut: Token, hops: Int) throws -> TransactionData {
        // Like `QuoterV2`: an exact-out path runs from the output token to the input token.
        let middle = tokenOut.address == tokenB ? tokenA : tokenB
        let forward = hops == 1 ? [tokenIn.address, tokenOut.address] : [tokenIn.address, middle, tokenOut.address]
        let tokens = type == .exactIn ? forward : forward.reversed()
        let path = zip(tokens, tokens.dropFirst()).map { SwapPathItem(token1: $0, token2: $1, fee: .low) }
        let trade = TradeV3(tradeType: type, swapPath: SwapPath(path), amountIn: 1000, amountOut: 2000, tokenIn: tokenIn, tokenOut: tokenOut, slotPrices: [])
        let tradeData = TradeDataV3(trade: trade, options: TradeOptions())

        return try SwapRouter(dexType: .uniswap).transactionData(receiveAddress: user, chain: chain, tradeData: tradeData, tradeOptions: TradeOptions())
    }

    private func decoration(_ transactionData: TransactionData) -> TransactionDecoration? {
        let method = SwapV3ContractMethodFactories.shared.createMethod(input: transactionData.input)

        return SwapV3TransactionDecorator(wethAddress: weth).decoration(
            from: user,
            to: transactionData.to,
            value: transactionData.value,
            contractMethod: method,
            internalTransactions: [],
            eventInstances: []
        )
    }

    private func multicall(_ methods: [ContractMethod]) throws -> TransactionData {
        try TransactionData(to: DexType.uniswap.routerAddress(chain: chain), value: 0, input: MulticallMethod(methods: methods).encodedABI())
    }

    private func exactInputSingle(tokenOut: Address, recipient: Address) -> ContractMethod {
        ExactInputSingleMethod(tokenIn: tokenA, tokenOut: tokenOut, fee: 500, recipient: recipient, amountIn: 1000, amountOutMinimum: 900, sqrtPriceLimitX96: 0)
    }

    func testKitBuiltSwapsDecode() throws {
        let cases: [(type: TradeType, tokenIn: Token, tokenOut: Token, hops: Int, multicallCount: Int)] = [
            (.exactIn, erc20A, erc20B, 1, 0),
            (.exactOut, erc20A, erc20B, 1, 0),
            (.exactIn, erc20A, erc20B, 2, 0),
            (.exactOut, erc20A, erc20B, 2, 0),
            (.exactIn, eth, erc20B, 1, 0),
            (.exactOut, eth, erc20B, 1, 2),
            (.exactOut, eth, erc20B, 2, 2),
            (.exactIn, erc20A, eth, 1, 2),
            (.exactOut, erc20A, eth, 1, 2),
            (.exactIn, erc20A, eth, 2, 2),
            (.exactOut, erc20A, eth, 2, 2),
        ]

        for item in cases {
            let transactionData = try transactionData(type: item.type, tokenIn: item.tokenIn, tokenOut: item.tokenOut, hops: item.hops)
            let message = "\(item.type) \(item.tokenIn) -> \(item.tokenOut), \(item.hops) hops"
            let method = try XCTUnwrap(SwapV3ContractMethodFactories.shared.createMethod(input: transactionData.input), message)

            if item.multicallCount > 0 {
                XCTAssertEqual((method as? MulticallMethod)?.methods.count, item.multicallCount, message)
            } else {
                XCTAssertFalse(method is MulticallMethod, message)
            }

            XCTAssertTrue(decoration(transactionData) is SwapDecoration, message)
        }
    }

    func testMulticallWithExtraCallsIsNotDecorated() throws {
        let swap = exactInputSingle(tokenOut: weth, recipient: SwapRouter.addressThis)
        let unwrap = UnwrapWeth9Method(amountMinimum: 900, recipient: user)
        let cases: [[ContractMethod]] = [
            [swap, swap],
            [swap, unwrap, unwrap],
            [swap, RefundEthMethod(), RefundEthMethod()],
            [unwrap],
        ]

        for methods in cases {
            XCTAssertNil(try decoration(multicall(methods)), "\(methods.map(\.methodSignature))")
        }
    }

    func testUnwrapAfterSwapToRouterIsDecorated() throws {
        let unwrap = UnwrapWeth9Method(amountMinimum: 900, recipient: user)
        let router = try DexType.uniswap.routerAddress(chain: chain)

        XCTAssertTrue(try decoration(multicall([exactInputSingle(tokenOut: weth, recipient: SwapRouter.addressThis), unwrap])) is SwapDecoration)
        XCTAssertTrue(try decoration(multicall([exactInputSingle(tokenOut: weth, recipient: router), unwrap])) is SwapDecoration)
    }

    func testUnwrapAfterSwapToOtherRecipientIsNotDecorated() throws {
        let unwrap = UnwrapWeth9Method(amountMinimum: 0, recipient: user)

        XCTAssertNil(try decoration(multicall([exactInputSingle(tokenOut: weth, recipient: attacker), unwrap])))
    }

    func testUnwrapAfterSwapToOtherTokenIsNotDecorated() throws {
        let unwrap = UnwrapWeth9Method(amountMinimum: 0, recipient: user)

        XCTAssertNil(try decoration(multicall([exactInputSingle(tokenOut: tokenB, recipient: SwapRouter.addressThis), unwrap])))
    }
}
