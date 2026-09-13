import Foundation
import Testing
@testable import DaveSaveCore

@Suite struct IngredientOpsTests {
    private func freshDB() throws -> (ReferenceDB, URL) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ref-\(UUID().uuidString).sqlite")
        try makeTinyReferenceDB(at: url)
        return (try ReferenceDB(url: url), url)
    }

    private func loadDoc(_ json: String) throws -> SaveDocument {
        try SaveDocument.load(SaveCodec.encode(json))
    }

    @Test func maxOwnedSetsTieredCountOnExistingEntries() throws {
        let (db, url) = try freshDB()
        defer { try? FileManager.default.removeItem(at: url) }
        let json = #"{"PlayerInfo":{"m_Gold":100},"GameInfo":{"installedDLCs":[14252001]},"Ingredients":{"1021006":{"ingredientsID":1021006,"count":5}}}"#
        var doc = try loadDoc(json)
        doc.maxOwnedIngredients(using: db)
        let out = SaveCodec.decode(doc.encoded())
        let expected = #"{"PlayerInfo":{"m_Gold":100},"GameInfo":{"installedDLCs":[14252001]},"Ingredients":{"1021006":{"ingredientsID":1021006,"count":6666}}}"#
        #expect(out == expected)
    }

    @Test func maxOwnedDoesNotInjectMissingEntries() throws {
        let (db, url) = try freshDB()
        defer { try? FileManager.default.removeItem(at: url) }
        // Only 1021006 is owned; Max-Own must never add 1021011 etc.
        let json = #"{"Ingredients":{"1021006":{"ingredientsID":1021006,"count":5}}}"#
        var doc = try loadDoc(json)
        doc.maxOwnedIngredients(using: db)
        let out = SaveCodec.decode(doc.encoded())
        #expect(out == #"{"Ingredients":{"1021006":{"ingredientsID":1021006,"count":6666}}}"#)
    }

    @Test func maxAllInjectsMissingEntryWithNineKeyShape() throws {
        let (db, url) = try freshDB()
        defer { try? FileManager.default.removeItem(at: url) }
        // installedDLCs = [14252001]. DLCType 1 (aberration) is always skipped (perishable);
        // DLCType 5 (needs 14252401) filtered out. Owned 1021006 -> count updated;
        // 1021011 (tier 66) injected; 1025901 (tier 0) skipped.
        let json = #"{"PlayerInfo":{"m_Gold":100},"GameInfo":{"installedDLCs":[14252001]},"Ingredients":{"1021006":{"ingredientsID":1021006,"count":5}}}"#
        var doc = try loadDoc(json)
        doc.maxAllIngredients(using: db)
        let out = SaveCodec.decode(doc.encoded())
        let expected = #"{"PlayerInfo":{"m_Gold":100},"GameInfo":{"installedDLCs":[14252001]},"Ingredients":{"1021006":{"ingredientsID":1021006,"count":6666},"1021011":{"ingredientsID":1021011,"parentID":1011701,"count":66,"level":1,"branchCount":0,"isNew":true,"placeTagMask":1,"lastGainTime":"04/01/2025 12:34:56","lastGainGameTime":"10/03/2022 08:30:52"}}}"#
        #expect(out == expected)
    }

    @Test func maxAllExcludesUninstalledDLCAndSkipsLowTier() throws {
        let (db, url) = try freshDB()
        defer { try? FileManager.default.removeItem(at: url) }
        let json = #"{"GameInfo":{"installedDLCs":[14252001]},"Ingredients":{}}"#
        var doc = try loadDoc(json)
        doc.maxAllIngredients(using: db)
        let out = SaveCodec.decode(doc.encoded())
        #expect(out.contains("1021011"))     // DLCType 0, tier 66 -> injected
        #expect(!out.contains("1027019"))    // DLCType 5 not installed -> excluded
        #expect(!out.contains("1025901"))    // MaxCount 1 -> tier 0 -> skipped
    }

    @Test func maxAllIncludesInstalledDLC() throws {
        let (db, url) = try freshDB()
        defer { try? FileManager.default.removeItem(at: url) }
        let json = #"{"GameInfo":{"installedDLCs":[14252001,14252401]},"Ingredients":{}}"#
        var doc = try loadDoc(json)
        doc.maxAllIngredients(using: db)
        let out = SaveCodec.decode(doc.encoded())
        #expect(out.contains("1027019"))     // DLCType 5 installed (14252401) -> injected
    }

    @Test func realSaveMaxAllIngredientsStaysValidAndPreservesCJK() throws {
        let url = URL(fileURLWithPath:
            "/Volumes/OWC Envoy Ultra/dave-the-diver-save-editor/LocalFixtures/real_sample_GD.sav")
        guard let raw = try? Data(contentsOf: url) else { return }   // skip-if-absent
        var doc = try SaveDocument.load(raw)
        let ref = try ReferenceDB.bundled()
        doc.maxAllIngredients(using: ref)                 // length-changing inject
        let out = doc.encoded()
        let reloaded = try SaveDocument.load(out)          // must still be valid JSON after length change
        #expect(reloaded.gold == doc.gold)                 // unrelated fields intact
        // CJK / FarmAnimal content must survive the length-changing edit (the upstream bug we fix):
        let decoded = SaveCodec.decode(out)
        #expect(decoded.contains("FarmAnimal"))
        #expect(!decoded.contains("\u{FFFD}"))             // ZERO replacement chars
    }

    @Test func maxBranchRaisesBranchCountAndSkipsAberration() throws {
        let (db, url) = try freshDB()
        defer { try? FileManager.default.removeItem(at: url) }
        // 1021006 = normal (DLCType 0, tier 6666); 1020201 = perishable aberration (DLCType 1).
        let json = #"{"Ingredients":{"1021006":{"ingredientsID":1021006,"count":6666,"branchCount":5},"1020201":{"ingredientsID":1020201,"count":0,"branchCount":7}}}"#
        var doc = try loadDoc(json)
        doc.maxBranchIngredients(using: db)
        let out = SaveCodec.decode(doc.encoded())
        #expect(out.contains(#""ingredientsID":1021006,"count":6666,"branchCount":6666"#)) // branch raised
        #expect(out.contains(#""ingredientsID":1020201,"count":0,"branchCount":7"#))        // aberration untouched
    }

    @Test func ingredientItemsEnumeratesSortedAndExtractsCounts() throws {
        let json = """
        {"Ingredients":{
            "1026001":{"ingredientsID":1026001,"parentID":1016001,"count":25,"branchCount":5},
            "1021007":{"ingredientsID":1021007,"parentID":1011007,"count":13,"branchCount":0}
        }}
        """
        let doc = try loadDoc(json)
        let items = doc.ingredientItems()
        #expect(items.count == 2)
        #expect(items[0].id == 1021007)
        #expect(items[0].parentID == 1011007)
        #expect(items[0].count == 13)
        #expect(items[0].branchCount == 0)
        #expect(items[1].id == 1026001)
        #expect(items[1].parentID == 1016001)
        #expect(items[1].count == 25)
        #expect(items[1].branchCount == 5)
    }

    @Test func setIngredientUpdatesExistingAndInjectsMissing() throws {
        let json = #"{"Ingredients":{"1026001":{"ingredientsID":1026001,"count":5,"branchCount":2}}}"#
        var doc = try loadDoc(json)
        
        // Update existing count and branchCount
        let okUpdate = doc.setIngredient(id: 1026001, count: 50, branchCount: 10)
        #expect(okUpdate)
        let itemsAfterUpdate = doc.ingredientItems()
        #expect(itemsAfterUpdate.first(where: { $0.id == 1026001 })?.count == 50)
        #expect(itemsAfterUpdate.first(where: { $0.id == 1026001 })?.branchCount == 10)

        // Inject missing ingredient
        let okInject = doc.setIngredient(id: 1026011, count: 99, branchCount: 0, parentID: 1016011)
        #expect(okInject)
        let itemsAfterInject = doc.ingredientItems()
        #expect(itemsAfterInject.count == 2)
        let injected = itemsAfterInject.first(where: { $0.id == 1026011 })
        #expect(injected?.count == 99)
        #expect(injected?.parentID == 1016011)
        #expect(injected?.branchCount == 0)

        let out = SaveCodec.decode(doc.encoded())
        #expect(out.contains(#""ingredientsID":1026011"#))
        #expect(out.contains(#""isNew":true"#))
    }

    @Test func searchIngredientsMatchesAcrossLanguages() throws {
        let ref = try ReferenceDB.bundled()
        let soyMatches = ref.searchIngredients("Soy Sauce")
        #expect(!soyMatches.isEmpty)
        #expect(soyMatches.first?.id == 1026001)

        let truffleMatches = ref.searchIngredients("Truffle")
        #expect(!truffleMatches.isEmpty)
        #expect(truffleMatches.first?.id == 1026011)

        let koMatches = ref.searchIngredients("간장") // Soy sauce in Korean
        #expect(!koMatches.isEmpty)
        #expect(koMatches.first?.id == 1026001)

        let zhMatches = ref.searchIngredients("松露") // Truffle in Chinese
        #expect(!zhMatches.isEmpty)
        #expect(zhMatches.first?.id == 1026011)

        let tierTarget = ref.tierTarget(forIngredientID: 1026001)
        #expect(tierTarget > 0)
    }
}
