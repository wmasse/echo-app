import Foundation
import Testing
@testable import SFCore

@Test func trackIdentityIgnoresVersions() {
    #expect(TrackIdentity.key(name: "Song (Remastered 2011)", artist: "A, B") == TrackIdentity.key(name: "Song", artist: "A"))
    #expect(TrackIdentity.key(name: "Song - Live", artist: "Béyonce") == TrackIdentity.key(name: "song", artist: "beyonce"))
}

@MainActor @Test func addCreditsExistingPick() {
    let store = LibraryStore(fileURL: nil)
    let a = store.addFriend(name: "A"), b = store.addFriend(name: "B")
    let item = MusicItem(kind: .track, name: "X", artistNames: ["Y"], spotifyID: "1")
    store.add(item, from: [a.id])
    var other = item; other.spotifyID = nil; other.appleMusicID = "9"
    store.add(other, from: [b.id])
    #expect(store.picks.count == 1)
    #expect(store.picks[0].friendIDs == [a.id, b.id])
    #expect(store.picks[0].item.appleMusicID == "9")
}

@Test func migratesV1() throws {
    let json = """
    {"people":[{"id":"6F1C7B3A-0000-0000-0000-000000000001","name":"Maya","emoji":"","colorIndex":2,"notes":"","createdAt":"2025-01-01T00:00:00Z"}],
     "recommendations":[{"id":"6F1C7B3A-0000-0000-0000-000000000002","item":{"kind":"track","spotifyID":"abc","name":"S","artistNames":["A"]},
       "personIDs":["6F1C7B3A-0000-0000-0000-000000000001"],"note":"","addedAt":"2025-01-02T00:00:00Z","reaction":"loved"}],
     "version":1}
    """
    let file = try LibraryStore.decodeAnyVersion(Data(json.utf8))
    #expect(file.friends.first?.name == "Maya")
    #expect(file.picks.first?.item.spotifyID == "abc")
    #expect(file.picks.first?.reaction == .loved)
}
