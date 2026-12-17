import Foundation
import Combine

@MainActor
final class MarketService: ObservableObject {
    @Published private(set) var quote: Quote?
    @Published private(set) var history: [Double] = []
    private(set) var provider: QuoteProvider
    private(set) var symbol = "MGC=F"
    private var cancellable: AnyCancellable?
    private(set) var isRunning = false

    init(provider: QuoteProvider) { self.provider = provider }

    /// Change the tracked symbol; restarts the provider if it's running.
    func configure(symbol new: String) {
        let clean = new.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !clean.isEmpty, clean != symbol else { return }
        symbol = clean
        if isRunning {
            provider.stop()
            quote = nil; history = []
            provider.start(symbol: symbol)
        }
    }

    /// The provider (and its timer / network) only runs while a market widget is configured.
    func setEnabled(_ on: Bool) {
        guard on != isRunning else { return }
        isRunning = on
        if on {
            cancellable = provider.updates.sink { [weak self] in
                guard let self else { return }
                quote = provider.quote; history = provider.history
            }
            provider.start(symbol: symbol)
        } else {
            provider.stop()
            cancellable = nil
            quote = nil; history = []
        }
    }
}
