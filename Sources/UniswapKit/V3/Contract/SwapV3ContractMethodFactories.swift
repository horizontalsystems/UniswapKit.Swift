import EvmKit

class SwapV3ContractMethodFactories: ContractMethodFactories {
    static let shared = SwapV3ContractMethodFactories()

    /// Decodes the calls inside a `multicall`. It has no multicall factory, so a nested multicall does not decode.
    static let multicallCalls = SwapV3ContractMethodFactories(includesMulticall: false)

    /// All factories are registered here and never later, so one instance can be read from any thread.
    init(includesMulticall: Bool = true) {
        super.init()

        var factories: [IContractMethodFactory] = [
            ExactInputSingleMethodFactory(),
            ExactOutputSingleMethodFactory(),
            ExactInputSingleMethodV1Factory(),
            ExactOutputSingleMethodV1Factory(),
            ExactInputMethodFactory(),
            ExactOutputMethodFactory(),
            UnwrapWeth9MethodFactory(),
            RefundEthMethodFactory(),
        ]

        if includesMulticall {
            factories.append(MulticallMethodFactory())
        }

        register(factories: factories)
    }
}
