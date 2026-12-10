import Foundation
import Testing
@testable import DaveSaveCore

@Suite struct SaveGuardTests {
    @Test func statusReportsSafetyAndReason() {
        #expect(SaveGuard.Status.safe.isSafe)
        #expect(SaveGuard.Status.safe.blockReason == nil)

        let running = SaveGuard.Status(gameRunning: true, fileOpen: false)
        #expect(!running.isSafe)
        #expect(running.blockReason?.contains("running") == true)

        let open = SaveGuard.Status(gameRunning: false, fileOpen: true)
        #expect(!open.isSafe)
        #expect(open.blockReason?.contains("open") == true)

        // Game-running is reported first when both are true.
        let both = SaveGuard.Status(gameRunning: true, fileOpen: true)
        #expect(both.blockReason?.contains("running") == true)
    }

    @Test func isFileOpenDetectsAHeldHandle() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("guard-\(UUID().uuidString).sav")
        try Data("x".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        #expect(SaveGuard.isFileOpen(url) == true)   // a held fd is detected by lsof -t
    }

    @Test func isFileOpenFalseForMissingFile() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("absent-\(UUID().uuidString).sav")
        #expect(SaveGuard.isFileOpen(url) == false)
    }

    @Test func matchesTheRealGameExecutablePath() {
        // The shape of the `ps -o comm=` line the running game produces on macOS.
        let game = "/Users/someone/Library/Application Support/Steam/steamapps/common/Dave the Diver/DaveTheDiver.app/Contents/MacOS/DAVE THE DIVER"
        #expect(SaveGuard.matchesGameProcess(in: game))
        // Mixed process list: the game line among unrelated processes.
        #expect(SaveGuard.matchesGameProcess(in: "/sbin/launchd\n\(game)\n/usr/bin/ssh"))
    }

    @Test func doesNotMatchEditorToolsOrOtherGames() {
        #expect(!SaveGuard.matchesGameProcess(in: ""))
        // The editor's own CLI — path contains neither token.
        #expect(!SaveGuard.matchesGameProcess(in: "/Volumes/OWC/dave-the-diver-save-editor/.build/arm64-apple-macosx/debug/dtdcli"))
        // A different Steam game — steamapps but not "dave".
        #expect(!SaveGuard.matchesGameProcess(in: "/Users/x/Library/.../steamapps/common/Hades/Hades.app/Contents/MacOS/Hades"))
        #expect(!SaveGuard.matchesGameProcess(in: "/Applications/DaveTheDiverSaveEditor.app/Contents/MacOS/DaveTheDiverSaveEditor"))
        #expect(!SaveGuard.matchesGameProcess(in: "/Users/dave/steamapps/common/Hades/Hades.app/Contents/MacOS/Hades"))
    }

    @Test(arguments: [
        "/Applications/DaveTheDiver.app/Contents/MacOS/DAVE THE DIVER",
        "/Applications/DaveTheDiver.app/Contents/MacOS/load",
        "/Volumes/Games/Dave the Diver.app/Contents/MacOS/DAVE THE DIVER",
    ])
    func matchesGameBundleOutsideSteam(_ path: String) {
        #expect(SaveGuard.matchesGameProcess(in: "/sbin/launchd\n\(path)\n/usr/bin/ssh"))
    }

    // Anything running from the game's own Steam install folder is the game, whatever its
    // bundle is called — so a renamed bundle still blocks the write. The folder name is
    // matched whole, so a user called "dave" running another Steam game still doesn't match.
    @Test func matchesAnythingInTheGamesSteamInstallFolder() {
        #expect(SaveGuard.matchesGameProcess(in:
            "/Volumes/Games/SteamLibrary/steamapps/common/Dave the Diver/DaveTheDiver_Mac.app/Contents/MacOS/DaveTheDiver"))
        #expect(!SaveGuard.matchesGameProcess(in:
            "/Users/dave/Library/Application Support/Steam/steamapps/common/Hades/Hades.app/Contents/MacOS/Hades"))
    }
}
