import Foundation
import Combine

/// Parses the public chart JSON (`/v8/finance/chart/<symbol>`): last price, previous close and
/// the intraday closes used for the sparkline. Pure so it can be fixture-tested.
enum ChartQuoteParser {
    struct Result: Equatable {
        var quote: Quote
        var closes: [Double]
    }

    static func parse(_ data: Data, requestedSymbol: String) -> Result? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let chart = root["chart"] as? [String: Any],
              let result = (chart["result"] as? [[String: Any]])?.first,
              let meta = result["meta"] as? [String: Any],
              let price = (meta["regularMarketPrice"] as? NSNumber)?.doubleValue else { return nil }
        let prev = (meta["chartPreviousClose"] as? NSNumber)?.doubleValue
            ?? (meta["previousClose"] as? NSNumber)?.doubleValue ?? price
        let closes = (((result["indicators"] as? [String: Any])?["quote"] as? [[String: Any]])?.first?["close"] as? [Any] ?? [])
            .compactMap { ($0 as? NSNumber)?.doubleValue }
        let symbol = meta["symbol"] as? String ?? requestedSymbol
        let isFuture = (meta["instrumentType"] as? String) == "FUTURE" || symbol.uppercased().hasSuffix("=F")
        return Result(quote: Quote(symbol: symbol, price: price, previousClose: prev,
                                   name: meta["shortName"] as? String, isFuture: isFuture),
                      closes: Array(closes.suffix(60)))
    }
}

/// Live quotes for one symbol (default MGC=F, Micro Gold futures) from a public, keyless chart
/// endpoint. The endpoint is unofficial and may change or rate-limit; the URL is configurable.
/// Polls only while running; a failed request keeps the last good value.
@MainActor
final class ChartQuoteProvider: QuoteProvider {
    private(set) var quote: Quote?
    private(set) var history: [Double] = []
    private let subject = PassthroughSubject<Void, Never>()
    var updates: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }

    var interval: TimeInterval = 15
    var endpoint = "https://query1.finance.yahoo.com/v8/finance/chart/"
    private var task: Task<Void, Never>?
    private(set) var lastError: String?

    func start(symbol: String) {
        stop()
        let clean = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.fetch(clean)
                try? await Task.sleep(nanoseconds: UInt64((self?.interval ?? 15) * 1e9))
            }
        }
    }

    func stop() {
        task?.cancel(); task = nil
        quote = nil; history = []
    }

    private func fetch(_ symbol: String) async {
        let encoded = symbol.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? symbol
        guard let url = URL(string: endpoint + encoded + "?interval=5m&range=1d") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Mozilla/5.0 SmartNotch", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let parsed = ChartQuoteParser.parse(data, requestedSymbol: symbol) else {
            lastError = "Couldn't load \(symbol)"
            return
        }
        lastError = nil
        quote = parsed.quote
        history = parsed.closes
        subject.send()
    }
}
