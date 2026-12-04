import XCTest
@testable import Pulso

final class ProcessExitAssessmentTests: XCTestCase {
    private func fixture(path: String = "/Applications/Pages.app/Contents/MacOS/Pages",
                         bundle: String? = "com.apple.iWork.Pages", pid: Int32 = 700, uid: UInt32 = 501,
                         app: Bool = true, regular: Bool = true, started: Date? = Date()) -> ProcInfo {
        ProcInfo(pid: pid, ppid: 1, name: "Exemplo", path: path, user: "usuario", uid: uid,
                 cpu: 0, memory: 0, threads: 1, bundleID: bundle, isApp: app, started: started,
                 regularApp: regular, appExecutablePath: app ? path : nil)
    }

    private func decide(_ process: ProcInfo) -> ProcessExitAssessment {
        ProcessExitAssessment.assess(process, currentUID: 501, ownPID: 900)
    }

    func testRecognizedMainGUIAppCanReceiveNormalQuit() {
        XCTAssertEqual(decide(fixture()), .app)
    }

    func testProtectedAndUnverifiedProcessesNeverGetQuitAction() {
        let missingID = fixture(bundle: nil)
        let unknown = fixture(path: "/opt/homebrew/bin/node", bundle: nil, app: false)
        var mismatched = fixture()
        mismatched.appExecutablePath = "/Applications/Other.app/Contents/MacOS/Other"
        for process in [
            fixture(pid: 1), fixture(pid: 900), fixture(uid: 502), fixture(uid: 0),
            fixture(started: nil), fixture(path: ""), missingID, unknown, mismatched,
            fixture(path: "/System/Applications/Finder.app/Contents/MacOS/Finder"),
            fixture(bundle: "com.apple.finder"), fixture(bundle: "local.pulso.app"),
            fixture(regular: false)
        ] {
            XCTAssertFalse(decide(process).canRequestQuit, "Unexpected approval for \(process)")
        }
    }

    func testOwnerHelpersAndDevelopmentAppsRequireManualReview() {
        let helper = fixture(path: "/Applications/Chrome.app/Contents/Frameworks/helper",
                             bundle: nil, app: false)
        let code = fixture(path: "/Applications/Visual Studio Code.app/Contents/MacOS/Electron",
                           bundle: "com.microsoft.VSCode")
        let nestedHelper = fixture(path: "/Applications/Chrome.app/Contents/Frameworks/Assist.app/Contents/MacOS/Assist")
        for process in [helper, code, nestedHelper] {
            guard case .caution = decide(process) else { return XCTFail("Esperava revisão manual.") }
            XCTAssertFalse(decide(process).canRequestQuit)
        }
    }
}
