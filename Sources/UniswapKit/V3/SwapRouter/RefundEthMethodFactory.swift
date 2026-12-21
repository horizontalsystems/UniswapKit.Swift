import EvmKit
import Foundation

class RefundEthMethodFactory: IContractMethodFactory {
    let methodId: Data = ContractMethodHelper.methodId(signature: RefundEthMethod.methodSignature)

    func createMethod(inputArguments: Data) throws -> ContractMethod {
        guard inputArguments.isEmpty else {
            throw ContractMethodFactories.DecodeError.invalidABI
        }

        return RefundEthMethod()
    }
}
