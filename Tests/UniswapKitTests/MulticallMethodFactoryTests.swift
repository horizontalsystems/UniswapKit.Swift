import EvmKit
@testable import UniswapKit
import XCTest

final class MulticallMethodFactoryTests: XCTestCase {
    private let factories = SwapV3ContractMethodFactories.shared
    private let recipient = Address(raw: Data(repeating: 1, count: 20))
    private let tokenA = Address(raw: Data(repeating: 2, count: 20))
    private let tokenB = Address(raw: Data(repeating: 3, count: 20))

    private func unwrapMethod() -> ContractMethod {
        UnwrapWeth9Method(amountMinimum: 1000, recipient: recipient)
    }

    private func swapMethod() -> ContractMethod {
        ExactInputSingleMethod(tokenIn: tokenA, tokenOut: tokenB, fee: 500, recipient: recipient, amountIn: 1000, amountOutMinimum: 900, sqrtPriceLimitX96: 0)
    }

    /// `levels` multicalls wrapped around one inner call.
    private func nestedInput(levels: Int) -> Data {
        var method = unwrapMethod()

        for _ in 0 ..< levels {
            method = MulticallMethod(methods: [method])
        }

        return method.encodedABI()
    }

    func testFlatMulticallIsDecoded() throws {
        let input = MulticallMethod(methods: [swapMethod(), unwrapMethod(), RefundEthMethod()]).encodedABI()
        let method = try XCTUnwrap(factories.createMethod(input: input) as? MulticallMethod)

        XCTAssertEqual(method.methods.count, 3)
        XCTAssertTrue(method.methods[0] is ExactInputSingleMethod)
        XCTAssertTrue(method.methods[1] is UnwrapWeth9Method)
        XCTAssertTrue(method.methods[2] is RefundEthMethod)
    }

    func testNestedMulticallIsNotDecoded() {
        for levels in [2, 3, 200] {
            XCTAssertNil(factories.createMethod(input: nestedInput(levels: levels)), "\(levels) levels")
        }
    }

    func testNestedMulticallNextToOtherCallsIsNotDecoded() {
        let input = MulticallMethod(methods: [swapMethod(), MulticallMethod(methods: [unwrapMethod()])]).encodedABI()

        XCTAssertNil(factories.createMethod(input: input))
    }

    func testMulticallWithUnknownCallIsNotDecoded() {
        let unknownCall = Data([0xDE, 0xAD, 0xBE, 0xEF]) + Data(repeating: 0, count: 32)
        let input = ContractMethodHelper.encodedABI(
            methodId: ContractMethodHelper.methodId(signature: MulticallMethod.methodSignature),
            arguments: [ContractMethodHelper.MulticallParameters([swapMethod().encodedABI(), unknownCall])]
        )

        XCTAssertNil(factories.createMethod(input: input))
    }

    func testRefundEthWithArgumentsIsNotDecoded() {
        let input = RefundEthMethod().encodedABI() + Data(repeating: 0, count: 32)

        XCTAssertNil(factories.createMethod(input: input))
    }
}
