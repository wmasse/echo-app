import Foundation
import SFCore

/// PLACEHOLDER — the echo session replaces this with the Swift port of Echo's engine.
/// Keep the type name and init signature.
@MainActor
public final class LiveEchoBackend: EchoBackend {
    private let mock = MockEchoBackend()
    public let lastFMKey: String?
    public init(lastFMKey: String?) { self.lastFMKey = lastFMKey }
    public func buildMix(_ request: EchoRequest, catalog: MusicHub, progress: @escaping @MainActor (EchoProgress) -> Void) async throws -> Mix {
        try await mock.buildMix(request, catalog: catalog, progress: progress)
    }
    public func replaceTrack(_ trackID: String, in mix: Mix, request: EchoRequest, catalog: MusicHub) async throws -> Mix {
        try await mock.replaceTrack(trackID, in: mix, request: request, catalog: catalog)
    }
    public func tasteMatch(_ a: TasteProfile, _ b: TasteProfile) -> TasteMatch { mock.tasteMatch(a, b) }
    public func summarize(_ profile: TasteProfile, picks: [Pick]) -> TasteSummary { mock.summarize(profile, picks: picks) }
    public func tags(forArtists artists: [String]) async -> [String: [String]] { [:] }
}
