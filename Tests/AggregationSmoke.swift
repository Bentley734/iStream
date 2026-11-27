import Foundation

final class AggregationFixture: URLProtocol {
    static var failNOVA = false
    private let lock = NSLock()
    private var stopped = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let nova = request.url?.host == "novahd.cc"
        let failed = nova && Self.failNOVA
        let delay = nova ? 0.35 : 0.01
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.lock.lock(); let stopped = self.stopped; self.lock.unlock()
            guard !stopped else { return }
            let json = nova
                ? #"{"sources":[{"url":"https://video.example/nova.m3u8","language":"en","type":"hls"}]}"#
                : #"""
                {
                  "primarySources": [
                    {"url":"https://video.example/cineruv.m3u8","language":"fr","type":"hls"},
                    {"url":"/api/proxy/cinejoy.m3u8","type":"hls"}
                  ],
                  "allProviders": {
                    "cinejoy": [
                      {"url":"/api/proxy/cinejoy.m3u8","type":"hls","requiresProxy":true,"headers":{"Referer":"https://video.example"}},
                      {"url":"https://video.example/restricted.m3u8","type":"hls","headers":{"Authorization":"fixture"}},
                      {"url":"https://video.example/player","type":"iframe"}
                    ]
                  }
                }
                """#
            self.client?.urlProtocol(self, didReceive: HTTPURLResponse(url: self.request.url!, statusCode: failed ? 503 : 200, httpVersion: nil, headerFields: ["Content-Type":"application/json"])!, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: Data(json.utf8))
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() { lock.lock(); stopped = true; lock.unlock() }
}
@main
struct AggregationSmoke {
    static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AggregationFixture.self]
        let http = HTTPClient(session: URLSession(configuration: config))
        let sources = WebsiteSource.defaults.filter { ["nova", "cineruv"].contains($0.id) }
        let provider = StreamingProvider(http: http, addons: AddonProvider(addons: []), websites: sources)
        let media = Media(id: "tt1375666", provider: "addons", type: "movie", title: "Inception", tmdbID: 27205)
        var reports: [StreamReport] = []
        for await report in provider.reports(media, episode: nil) { reports.append(report) }
        precondition(reports.count == 2 && reports[0].streams[0].name.hasPrefix("Cineruv"))
        AggregationFixture.failNOVA = true
        let partial = try await provider.streams(media, episode: nil)
        precondition(partial.streams.count == 1 && partial.streams[0].name.hasPrefix("Cineruv"))
        precondition(partial.messages.contains { $0.contains("503") })
        let related = WebsiteSource.defaults.filter(\.sharesCineruvLookup)
        let both = StreamingProvider(http: http, addons: AddonProvider(addons: []), websites: related)
        var sharedReports: [StreamReport] = []
        for await report in both.reports(media, episode: nil) { sharedReports.append(report) }
        precondition(sharedReports.count == 1 && sharedReports[0].streams.count == 2)
        precondition(sharedReports[0].streams.filter { $0.name.hasPrefix("Cinejoy via Cineruv") }.count == 1)
        var cinejoyOnly = both
        cinejoyOnly.websites = related.map { source in
            var source = source
            source.enabled = source.id == "cinejoy"
            return source
        }
        let separated = try await cinejoyOnly.streams(media, episode: nil)
        precondition(separated.streams.count == 1 && separated.streams[0].url.path == "/api/proxy/cinejoy.m3u8")
        let consumer = Task {
            for await _ in provider.reports(media, episode: nil) {
                if Task.isCancelled { break }
            }
        }
        try await Task.sleep(for: .milliseconds(20))
        consumer.cancel()
        await consumer.value
        print("PASS: progressive delivery, independent failures, cancellation, and shared Cineruv lookup with independent Cinejoy settings")
    }
}
