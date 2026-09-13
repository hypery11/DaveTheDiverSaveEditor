import Foundation
import Testing
@testable import DaveSaveCore

@Suite struct NewEquipmentAndItemLookupTests {

    @Test func equipmentAndCharmsResolveToInGameNames() throws {
        let db = try ReferenceDB.bundled()

        // Weapons
        #expect(db.itemName(id: 3010001) == "Basic Underwater Rifle")
        #expect(db.itemName(id: 3010011) == "Triple Axel")
        #expect(db.itemName(id: 3011261) == "Tranquilizer Triple Axel")
        #expect(db.itemName(id: 3012001) == "Enhanced Hush Dart Ⅰ")

        // Harpoons
        #expect(db.itemName(id: 3013111) == "Steel Harpoon Gun")
        #expect(db.itemName(id: 3013132) == "Dragonbite Harpoon Gun")

        // Identified Charms (EquipmentItem)
        #expect(db.itemName(id: 3017001) == "Dolphin Necklace")
        #expect(db.itemName(id: 3017011) == "Sea People Bracelet")
        #expect(db.itemName(id: 3017021) == "Octopus Bracelet")
        #expect(db.itemName(id: 3017031) == "Eco Health Bracelet")
        #expect(db.itemName(id: 3017041) == "Eco Poison Resist Bracelet")
        #expect(db.itemName(id: 3017042) == "Octopus Weapon Charm")
        #expect(db.itemName(id: 3017045) == "Eco Gemstone Bracelet")

        // Unappraised charm pickup in Items (item 1014903)
        #expect(db.itemName(id: 1014903) == "Rusty Dolphin Necklace")
    }

    @Test func localizedNameResolution() throws {
        let db = try ReferenceDB.bundled()

        // Korean
        #expect(db.itemName(id: 3010001, locale: "ko") == "구식 수중 라이플")
        #expect(db.itemName(id: 3017001, locale: "ko") == "돌고래의 목걸이")
        #expect(db.itemName(id: 3017031, locale: "ko") == "에코 건강 팔찌")

        // Traditional Chinese
        #expect(db.itemName(id: 3010001, locale: "zh-Hant") == "舊式水中步槍")
        #expect(db.itemName(id: 3017001, locale: "zh-Hant") == "海豚項鍊")
        #expect(db.itemName(id: 3017031, locale: "zh-Hant") == "生態健康手環")

        // Simplified Chinese
        #expect(db.itemName(id: 3010001, locale: "zh-Hans") == "老式水下步枪")
        #expect(db.itemName(id: 3017001, locale: "zh-Hans") == "海豚项链")
    }

    @Test func jdlcItemsAndCutsceneResolution() throws {
        let db = try ReferenceDB.bundled()

        // Memory of Yoshie items (1019500 base, 1019505 and 1019506 Jungle DLC)
        #expect(db.itemName(id: 1019500) == "Memory of Yoshie")
        #expect(db.itemName(id: 1019505) == "Memory of Yoshie")
        #expect(db.itemName(id: 1019506) == "Memory of Yoshie")

        // Boat skin
        #expect(db.itemName(id: 1019603) == "Poseidon")
    }

    @Test func searchMatchesAcrossLanguagesAndTID() throws {
        let db = try ReferenceDB.bundled()

        // Search by English name
        let englishMatches = db.searchItems("Dolphin")
        #expect(englishMatches.contains(where: { $0.id == 3017001 && $0.name == "Dolphin Necklace" }))

        // Search by Korean name
        let koreanMatches = db.searchItems("돌고래", locale: "ko")
        #expect(koreanMatches.contains(where: { $0.id == 3017001 && $0.name == "돌고래의 목걸이" }))

        // Search by Traditional Chinese name
        let hantMatches = db.searchItems("海豚", locale: "zh-Hant")
        #expect(hantMatches.contains(where: { $0.id == 3017001 && $0.name == "海豚項鍊" }))

        // Search by TID
        let tidMatches = db.searchItems("3017001")
        #expect(tidMatches.first?.id == 3017001)
    }

    @Test func craftMaterialsIncludeExpandedContent() throws {
        let db = try ReferenceDB.bundled()
        let mats = db.craftMaterials()
        // Expanded database has 244 craft materials (base 73 + Dredge 15 + Jungle 156)
        #expect(mats.count == 244)
        #expect(mats.contains(CraftMaterialRow(id: 1014980, dlcType: 1))) // Dredge
        #expect(mats.contains(where: { $0.dlcType == 4 }))                 // Jungle DLC present
    }
}
