import EvmKit
import Foundation

/// Decodes `multicall(bytes[])` only when every call in it decodes, so what is shown matches what is signed.
///
/// A nested `multicall` is not accepted: the kit's own router builds a single flat one (`SwapRouter.transactionData`), and
/// `SwapV3TransactionDecorator` reads only the top level, so the calls of a nested one would be hidden. Not recursing also
/// keeps crafted input, which can come from any decorated transaction or dApp request, from overflowing the stack.
class MulticallMethodFactory: IContractMethodFactory {
    let methodId: Data = ContractMethodHelper.methodId(signature: MulticallMethod.methodSignature)

    func createMethod(inputArguments: Data) throws -> ContractMethod {
        let parsedArguments = ContractMethodHelper.decodeABI(inputArguments: inputArguments, argumentTypes: [
            ContractMethodHelper.MulticallParameters.self,
        ])

        guard parsedArguments.count > 0, let calls = parsedArguments[0] as? [Data], !calls.isEmpty else {
            throw ParseError.cantParseMethods
        }

        let methods = try calls.map { call -> ContractMethod in
            guard let method = SwapV3ContractMethodFactories.multicallCalls.createMethod(input: call) else {
                throw ParseError.cantParseMethods
            }

            return method
        }

        return MulticallMethod(methods: methods)
    }
}

extension MulticallMethodFactory {
    enum ParseError: Error {
        case cantParseMethods
    }
}
