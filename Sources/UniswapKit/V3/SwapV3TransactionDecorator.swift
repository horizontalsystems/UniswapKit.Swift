import BigInt
import Eip20Kit
import EvmKit

class SwapV3TransactionDecorator {
    private let wethAddress: Address

    init(wethAddress: Address) {
        self.wethAddress = wethAddress
    }

    private func totalTokenAmount(userAddress: Address, tokenAddress: Address, eventInstances: [ContractEventInstance], collectIncomingAmounts: Bool) -> BigUInt {
        var amountIn: BigUInt = 0
        var amountOut: BigUInt = 0

        for eventInstance in eventInstances {
            if eventInstance.contractAddress == tokenAddress, let transferEventInstance = eventInstance as? TransferEventInstance {
                if transferEventInstance.from == userAddress {
                    amountIn += transferEventInstance.value
                }

                if transferEventInstance.to == userAddress {
                    amountOut += transferEventInstance.value
                }
            }
        }

        return collectIncomingAmounts ? amountIn : amountOut
    }

    private func totalETHIncoming(userAddress: Address, transactions: [InternalTransaction]) -> BigUInt {
        var amountOut: BigUInt = 0
        for transaction in transactions {
            if transaction.to == userAddress {
                amountOut += transaction.value
            }
        }

        return amountOut
    }

    private func eip20Token(address: Address, eventInstances: [ContractEventInstance]) -> SwapDecoration.Token {
        .eip20Coin(
            address: address,
            tokenInfo: eventInstances.compactMap { $0 as? TransferEventInstance }.first { $0.contractAddress == address }?.tokenInfo
        )
    }
}

extension SwapV3TransactionDecorator: ITransactionDecorator {
    public func decoration(from: Address?, to: Address?, value: BigUInt?, contractMethod: ContractMethod?, internalTransactions: [InternalTransaction], eventInstances: [ContractEventInstance]) -> TransactionDecoration? {
        guard let from, let to, let value, let contractMethod else {
            return nil
        }

        var tokenOutIsEther = false
        var recipientOverride: Address? = nil
        var swapMethod = contractMethod

        if let contractMethod = contractMethod as? MulticallMethod {
            guard let parts = Self.multicallParts(methods: contractMethod.methods) else {
                return nil
            }

            if parts.unwrapMethod != nil, !unwrapsSwapOutput(swapMethod: parts.swapMethod, to: to) {
                return nil
            }

            swapMethod = parts.swapMethod
            tokenOutIsEther = parts.unwrapMethod != nil
            recipientOverride = parts.unwrapMethod?.recipient
        }

        return decoration(
            from: from,
            to: to,
            value: value,
            contractMethod: swapMethod,
            internalTransactions: internalTransactions,
            eventInstances: eventInstances,
            tokenOutIsEther: tokenOutIsEther,
            recipientOverride: recipientOverride
        )
    }

    /// Whether an `unwrapWETH9` in the same multicall pays out what the swap bought: the swap must buy WETH and leave it in the
    /// router, otherwise the unwrap pays out something else (or nothing) while the decoration would show the swap's amount as
    /// ETH to the unwrap's recipient.
    private func unwrapsSwapOutput(swapMethod: ContractMethod, to: Address) -> Bool {
        let output: (tokenOut: Address, recipient: Address)

        switch swapMethod {
        case let method as ExactInputSingleMethod: output = (method.tokenOut, method.recipient)
        case let method as ExactOutputSingleMethod: output = (method.tokenOut, method.recipient)
        case let method as ExactInputMethod: output = (method.tokenOut, method.recipient)
        case let method as ExactOutputMethod: output = (method.tokenOut, method.recipient)
        default: return false
        }

        return output.tokenOut == wethAddress && (output.recipient == SwapRouter.addressThis || output.recipient == to)
    }

    /// The swap and the unwrap of a multicall, or nil unless it holds exactly one swap, at most one `unwrapWETH9` and at most
    /// one `refundETH`, and nothing else. Anything more would not be shown in the decoration, yet would be signed.
    private static func multicallParts(methods: [ContractMethod]) -> (swapMethod: ContractMethod, unwrapMethod: UnwrapWeth9Method?)? {
        let swapMethods = methods.filter {
            $0 is ExactInputMethod ||
                $0 is ExactInputSingleMethod ||
                $0 is ExactOutputMethod ||
                $0 is ExactOutputSingleMethod
        }
        let unwrapMethods = methods.compactMap { $0 as? UnwrapWeth9Method }
        let refundMethodCount = methods.filter { $0 is RefundEthMethod }.count

        guard swapMethods.count == 1, unwrapMethods.count <= 1, refundMethodCount <= 1,
              methods.count == swapMethods.count + unwrapMethods.count + refundMethodCount
        else {
            return nil
        }

        return (swapMethod: swapMethods[0], unwrapMethod: unwrapMethods.first)
    }

    private func decoration(from: Address, to: Address, value: BigUInt, contractMethod: ContractMethod, internalTransactions: [InternalTransaction], eventInstances: [ContractEventInstance], tokenOutIsEther: Bool, recipientOverride: Address?) -> TransactionDecoration? {
        let swapType = { (tokenIn: Address) in
            if tokenOutIsEther {
                return SwapType.tokenToEth
            } else if value > 0, tokenIn == self.wethAddress {
                return SwapType.ethToToken
            } else {
                return SwapType.tokenToToken
            }
        }

        switch contractMethod {
        case let method as ExactInputSingleMethod:
            return exactIn(
                from: from,
                to: to,
                value: value,
                internalTransactions: internalTransactions,
                eventInstances: eventInstances,
                tokenIn: method.tokenIn,
                tokenOut: method.tokenOut,
                amountIn: method.amountIn,
                amountOutMinimum: method.amountOutMinimum,
                recipient: recipientOverride ?? method.recipient,
                swapType: swapType(method.tokenIn)
            )
        case let method as ExactInputSingleMethodV1:
            return exactIn(
                from: from,
                to: to,
                value: value,
                internalTransactions: internalTransactions,
                eventInstances: eventInstances,
                tokenIn: method.tokenIn,
                tokenOut: method.tokenOut,
                amountIn: method.amountIn,
                amountOutMinimum: method.amountOutMinimum,
                recipient: recipientOverride ?? method.recipient,
                swapType: swapType(method.tokenIn),
                deadline: method.deadline
            )
        case let method as ExactInputMethod:
            return exactIn(
                from: from,
                to: to,
                value: value,
                internalTransactions: internalTransactions,
                eventInstances: eventInstances,
                tokenIn: method.tokenIn,
                tokenOut: method.tokenOut,
                amountIn: method.amountIn,
                amountOutMinimum: method.amountOutMinimum,
                recipient: recipientOverride ?? method.recipient,
                swapType: swapType(method.tokenIn)
            )
        case let method as ExactOutputSingleMethod:
            return exactOut(
                from: from,
                to: to,
                value: value,
                internalTransactions: internalTransactions,
                eventInstances: eventInstances,
                tokenIn: method.tokenIn,
                tokenOut: method.tokenOut,
                amountOut: method.amountOut,
                amountInMaximum: method.amountInMaximum,
                recipient: recipientOverride ?? method.recipient,
                swapType: swapType(method.tokenIn)
            )
        case let method as ExactOutputSingleMethodV1:
            return exactOut(
                from: from,
                to: to,
                value: value,
                internalTransactions: internalTransactions,
                eventInstances: eventInstances,
                tokenIn: method.tokenIn,
                tokenOut: method.tokenOut,
                amountOut: method.amountOut,
                amountInMaximum: method.amountInMaximum,
                recipient: recipientOverride ?? method.recipient,
                swapType: swapType(method.tokenIn),
                deadline: method.deadline
            )
        case let method as ExactOutputMethod:
            return exactOut(
                from: from,
                to: to,
                value: value,
                internalTransactions: internalTransactions,
                eventInstances: eventInstances,
                tokenIn: method.tokenIn,
                tokenOut: method.tokenOut,
                amountOut: method.amountOut,
                amountInMaximum: method.amountInMaximum,
                recipient: recipientOverride ?? method.recipient,
                swapType: swapType(method.tokenIn)
            )
        default: return nil
        }
    }

    private func exactIn(from: Address, to: Address, value: BigUInt, internalTransactions: [InternalTransaction], eventInstances: [ContractEventInstance], tokenIn: Address, tokenOut: Address, amountIn: BigUInt, amountOutMinimum: BigUInt, recipient: Address, swapType: SwapType, deadline: BigUInt? = nil) -> SwapDecoration {
        switch swapType {
        case .ethToToken:
            let amountOut = eventInstances.isEmpty ?
                SwapDecoration.Amount.extremum(value: amountOutMinimum) :
                SwapDecoration.Amount.exact(value:
                    totalTokenAmount(
                        userAddress: recipient,
                        tokenAddress: tokenOut,
                        eventInstances: eventInstances,
                        collectIncomingAmounts: false
                    )
                )
            return SwapDecoration(
                contractAddress: to,
                amountIn: .exact(value: value),
                amountOut: amountOut,
                tokenIn: .evmCoin,
                tokenOut: eip20Token(address: tokenOut, eventInstances: eventInstances),
                recipient: recipient == from ? nil : recipient,
                deadline: deadline
            )
        case .tokenToEth:
            let amountOut = internalTransactions.isEmpty ?
                SwapDecoration.Amount.extremum(value: amountOutMinimum) :
                SwapDecoration.Amount.exact(value:
                    totalETHIncoming(
                        userAddress: recipient,
                        transactions: internalTransactions
                    )
                )
            return SwapDecoration(
                contractAddress: to,
                amountIn: .exact(value: amountIn),
                amountOut: amountOut,
                tokenIn: eip20Token(address: tokenIn, eventInstances: eventInstances),
                tokenOut: .evmCoin,
                recipient: recipient == from ? nil : recipient,
                deadline: deadline
            )
        case .tokenToToken:
            let amountOut = eventInstances.isEmpty ?
                SwapDecoration.Amount.extremum(value: amountOutMinimum) :
                SwapDecoration.Amount.exact(value:
                    totalTokenAmount(
                        userAddress: recipient,
                        tokenAddress: tokenOut,
                        eventInstances: eventInstances,
                        collectIncomingAmounts: false
                    )
                )
            return SwapDecoration(
                contractAddress: to,
                amountIn: .exact(value: amountIn),
                amountOut: amountOut,
                tokenIn: eip20Token(address: tokenIn, eventInstances: eventInstances),
                tokenOut: eip20Token(address: tokenOut, eventInstances: eventInstances),
                recipient: recipient == from ? nil : recipient,
                deadline: deadline
            )
        }
    }

    private func exactOut(from: Address, to: Address, value _: BigUInt, internalTransactions: [InternalTransaction], eventInstances: [ContractEventInstance], tokenIn: Address, tokenOut: Address, amountOut: BigUInt, amountInMaximum: BigUInt, recipient: Address, swapType: SwapType, deadline: BigUInt? = nil) -> SwapDecoration {
        switch swapType {
        case .ethToToken:
            let amountIn = internalTransactions.isEmpty ?
                SwapDecoration.Amount.extremum(value: amountInMaximum) :
                SwapDecoration.Amount.exact(value: totalETHIncoming(userAddress: recipient, transactions: internalTransactions))

            return SwapDecoration(
                contractAddress: to,
                amountIn: amountIn,
                amountOut: .exact(value: amountOut),
                tokenIn: SwapDecoration.Token.evmCoin,
                tokenOut: eip20Token(address: tokenOut, eventInstances: eventInstances),
                recipient: recipient == from ? nil : recipient,
                deadline: deadline
            )
        case .tokenToEth, .tokenToToken:
            let amountIn = eventInstances.isEmpty ?
                SwapDecoration.Amount.extremum(value: amountInMaximum) :
                SwapDecoration.Amount.exact(value:
                    totalTokenAmount(
                        userAddress: recipient,
                        tokenAddress: tokenIn,
                        eventInstances: eventInstances,
                        collectIncomingAmounts: true
                    )
                )
            let tokenOut = swapType == .tokenToToken ? eip20Token(address: tokenOut, eventInstances: eventInstances) : .evmCoin
            return SwapDecoration(
                contractAddress: to,
                amountIn: amountIn,
                amountOut: .exact(value: amountOut),
                tokenIn: eip20Token(address: tokenIn, eventInstances: eventInstances),
                tokenOut: tokenOut,
                recipient: recipient == from ? nil : recipient,
                deadline: deadline
            )
        }
    }
}

extension SwapV3TransactionDecorator {
    enum SwapType {
        case ethToToken, tokenToEth, tokenToToken
    }
}
