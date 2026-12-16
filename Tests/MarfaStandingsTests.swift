import Foundation
import Marfa
import MarfaTesting
import Testing
@testable import Memos

@Suite struct MarfaStandingsTests {
    static let item = UUID.memoID().marfaID
    static let grant = Refusal(reason: "forbidden", code: "forbidden", message: "The key can't write notes.",
                               grant: MissingGrant(kind: .type, name: MarfaPlace.noteType, level: .write))
    static let unclaimed = Refusal(reason: "forbidden", code: "forbidden", message: "The key doesn't claim this source.")

    static func write(_ id: String, _ kind: WriteKind, verdict: Verdict? = nil, dependsOn: [String] = [],
                      body: JSONObject = [:]) -> QueuedWrite {
        QueuedWrite(id: id, kind: kind, itemId: item, tag: kind == .addTag ? MarfaPlace.favoriteTag : nil,
                    idempotencyKey: "key-\(id)", dependsOn: dependsOn, verdict: verdict, waiting: verdict == nil && !dependsOn.isEmpty,
                    body: body, queuedAt: MarfaFixture.changed)
    }

    static let note: JSONObject = ["type": .string(MarfaPlace.noteType)]

    // The driver classifies the writes; `neverReleasing` stands for a write it already released once.
    static func standings(of writes: [QueuedWrite], neverReleasing: Set<String> = []) async throws -> [String: WriteStanding] {
        let fake = WorkingCopy.fake(items: [], itemTypes: [try await MarfaFixture.noteType()])
        let driver = CopyDriver(copy: fake.copy, hydrating: CopyHydration(types: [MarfaPlace.noteType], tier: .library),
                                answeredWrites: .clearedByApp, neverReleasing: neverReleasing)
        let standings = driver.standings(of: writes)
        await driver.close()
        return standings
    }

    struct Root: Sendable, CustomTestStringConvertible {
        var write: QueuedWrite
        var refusedItems: Set<String> = []
        var neverReleasing: Set<String> = []
        var reason: MarfaStatus.Stuck
        var testDescription: String { "\(write.kind) \(String(describing: write.verdict)) counts as \(reason)" }
    }

    static let roots = [
        Root(write: write("root", .createItem, verdict: .refused(MarfaMemoStoreTests.refusals[0]), body: note),
             refusedItems: [item], reason: .refused),
        Root(write: write("root", .createItem, verdict: .blocked(reason: .failingAlone), body: note), reason: .heldBack),
        Root(write: write("root", .updateItem, verdict: .dead), reason: .heldBack),
        Root(write: write("root", .deleteItem, verdict: .refused(Refusal(reason: "forbidden", code: "forbidden"))), reason: .deletes),
        Root(write: write("root", .addTag, verdict: .blocked(reason: .failingAlone)), reason: .tagsOrImages),
        Root(write: write("root", .deleteItem, verdict: .blocked(reason: .instanceChanged)), reason: .heldForOtherInstance),
        Root(write: write("root", .updateItem, verdict: .blocked(reason: .instanceChanged)), reason: .heldBack),
        Root(write: write("root", .updateItem, verdict: .blocked(reason: .keySpent)), neverReleasing: ["root"], reason: .spentAgain),
        Root(write: write("root", .deleteItem, verdict: .blocked(reason: .keySpent)), neverReleasing: ["root"], reason: .spentAgain),
        Root(write: write("root", .addTag, verdict: .blocked(reason: .keySpent)), neverReleasing: ["root"], reason: .spentAgain),
        Root(write: write("root", .createItem, verdict: .blocked(reason: .credentialRefused, refusal: grant), body: note),
             reason: .needsPermission),
        Root(write: write("root", .createItem, verdict: .blocked(reason: .credentialRefused, refusal: unclaimed),
                          body: ["type": .string(MarfaPlace.noteType), "source": .string("elsewhere")]),
             reason: .sourceUnclaimed),
        Root(write: write("root", .createItem, verdict: .blocked(reason: .credentialRefused), body: note), reason: .signIn),
    ]

    @Test(arguments: roots)
    func aWriteHeldBehindAStuckWriteIsCountedWithIt(root: Root) async throws {
        let behind = Self.write("behind", .updateItem, dependsOn: ["root"])
        let writes = [root.write, behind]
        let standings = try await Self.standings(of: writes, neverReleasing: root.neverReleasing)
        #expect(standings["behind"] == (root.reason == .signIn ? .waitsForSignIn : .waitsOn("root")))

        let count = MarfaMemoStore.count(writes, standings: standings, refusedItems: root.refusedItems)
        #expect(count.stuck == [root.reason: 2])
        #expect(count.waiting == 0)
    }

    @Test func writesTheDriverSendsByItselfAreWaiting() async throws {
        let writes = [Self.write("new", .createItem, body: Self.note),
                      Self.write("spent", .updateItem, verdict: .blocked(reason: .keySpent))]
        let standings = try await Self.standings(of: writes)
        #expect(standings == ["new": .willSend, "spent": .willRelease])

        let count = MarfaMemoStore.count(writes, standings: standings, refusedItems: [])
        #expect(count == MarfaMemoStore.UnsentCount(unsent: 2, waiting: 2))
    }

    @Test func refusedAndDeadWritesAreNotUnsent() async throws {
        let writes = [Self.write("refused", .createItem, verdict: .refused(MarfaMemoStoreTests.refusals[0]), body: Self.note),
                      Self.write("dead", .updateItem, verdict: .dead),
                      Self.write("held", .updateItem, verdict: .blocked(reason: .failingAlone))]
        let standings = try await Self.standings(of: writes)
        #expect(MarfaMemoStore.count(writes, standings: standings, refusedItems: [Self.item]).unsent == 1)
    }
}
