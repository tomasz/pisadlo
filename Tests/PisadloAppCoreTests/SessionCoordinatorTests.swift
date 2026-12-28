import Foundation
import PisadloAppCore
import PisadloWire
import Testing

@MainActor
private final class FakePresenter: DocumentPresenter {
    var presented: [DocumentPresentation] = []
    var modeChanges: [(DocumentID, DocumentMode)] = []
    /// Files "already open" in the front end, by path → the id they are open under.
    var alreadyOpen: [String: DocumentID] = [:]
    /// Called with each new presentation, to simulate a front end that reacts at once.
    var onPresent: (DocumentPresentation) -> Void = { _ in }

    func present(_ presentation: DocumentPresentation) -> DocumentID {
        presented.append(presentation)
        if let path = presentation.fileURL?.path {
            if let existing = alreadyOpen[path] { return existing }
            alreadyOpen[path] = presentation.id
        }
        onPresent(presentation)
        return presentation.id
    }

    func setMode(_ mode: DocumentMode, for id: DocumentID) {
        modeChanges.append((id, mode))
    }
}

@MainActor
private final class FakeReply: RequestReplying {
    var messages: [ServerMessage] = []
    var finishCount = 0
    func send(_ message: ServerMessage) {
        #expect(finishCount == 0, "sent after finish")
        messages.append(message)
    }
    func finish() { finishCount += 1 }
}

@MainActor
private final class FakeActivator: AppActivating {
    var frontmost: Int32? = 4242
    var activated: [Int32] = []
    func frontmostApplication() -> Int32? { frontmost }
    func activate(processID: Int32) { activated.append(processID) }
}

@MainActor
@Suite struct SessionCoordinatorTests {
    private let presenter = FakePresenter()
    private let activator = FakeActivator()
    private let coordinator: SessionCoordinator

    init() {
        coordinator = SessionCoordinator(presenter: presenter, activator: activator)
    }

    private func open(_ paths: [String], wait: Bool = false, readOnly: Bool = false) -> FakeReply {
        let reply = FakeReply()
        coordinator.open(OpenRequest(files: paths.map { FileTarget(path: $0) }, wait: wait, readOnly: readOnly), reply: reply)
        return reply
    }

    private func id(_ path: String) -> DocumentID {
        presenter.alreadyOpen[path] ?? DocumentID(-1)
    }

    @Test func noFilesPresentsAnUntitledDocument() {
        let reply = open([])
        #expect(presenter.presented.count == 1)
        #expect(presenter.presented[0].fileURL == nil)
        #expect(presenter.presented[0].mode == .normal)
        #expect(reply.messages == [.accepted])
        #expect(reply.finishCount == 1)
    }

    @Test func plainOpenPresentsEveryFileAndFinishesAtOnce() {
        let reply = FakeReply()
        coordinator.open(OpenRequest(files: [
            FileTarget(path: "/a/Pisadło notes.txt", line: 12, column: 3),
            FileTarget(path: "/a/b/../c.txt"),
        ], readOnly: true), reply: reply)

        #expect(presenter.presented.map(\.fileURL?.path) == ["/a/Pisadło notes.txt", "/a/c.txt"])
        #expect(presenter.presented.map(\.mode) == [.normal, .normal])
        #expect(presenter.presented.map(\.viewOnly) == [true, true])
        #expect(presenter.presented[0].line == 12)
        #expect(presenter.presented[0].column == 3)
        #expect(presenter.presented[1].line == nil)
        #expect(Set(presenter.presented.map(\.id)).count == 2)
        #expect(reply.messages == [.accepted])
        #expect(reply.finishCount == 1)
        #expect(activator.activated.isEmpty)

        // Closing ordinary documents concerns nobody.
        coordinator.documentDidClose(id("/a/c.txt"), outcome: .aborted)
        #expect(reply.messages == [.accepted])
        #expect(activator.activated.isEmpty)
    }

    @Test func waitForOneFileFinished() {
        let reply = open(["/repo/.git/COMMIT_EDITMSG"], wait: true)
        #expect(presenter.presented.map(\.mode) == [.wait])
        #expect(reply.messages == [.accepted])
        #expect(reply.finishCount == 0)

        coordinator.documentDidClose(id("/repo/.git/COMMIT_EDITMSG"), outcome: .finished)
        #expect(reply.messages == [.accepted, .closed(index: 0, outcome: .finished)])
        #expect(reply.finishCount == 1)
        #expect(activator.activated == [4242])
    }

    @Test func waitForOneFileAborted() {
        let reply = open(["/m"], wait: true)
        coordinator.documentDidClose(id("/m"), outcome: .aborted)
        #expect(reply.messages == [.accepted, .closed(index: 0, outcome: .aborted)])
        #expect(reply.finishCount == 1)
        #expect(activator.activated == [4242])  // the terminal comes back either way
    }

    @Test func waitForSeveralFilesCompletesWhenTheLastOneCloses() {
        let reply = open(["/a", "/b", "/c"], wait: true)

        coordinator.documentDidClose(id("/b"), outcome: .aborted)
        #expect(reply.messages == [.accepted, .closed(index: 1, outcome: .aborted)])
        #expect(reply.finishCount == 0)
        #expect(activator.activated.isEmpty)

        coordinator.documentDidClose(id("/c"), outcome: .finished)
        coordinator.documentDidClose(id("/a"), outcome: .finished)
        #expect(reply.messages == [
            .accepted,
            .closed(index: 1, outcome: .aborted),
            .closed(index: 2, outcome: .finished),
            .closed(index: 0, outcome: .finished),
        ])
        #expect(reply.finishCount == 1)
        #expect(activator.activated == [4242])
    }

    @Test func aCloseIsReportedOnlyOnce() {
        let reply = open(["/a", "/b"], wait: true)
        let a = id("/a")
        coordinator.documentDidClose(a, outcome: .finished)
        coordinator.documentDidClose(a, outcome: .aborted)
        coordinator.documentDidClose(DocumentID(999), outcome: .aborted)
        #expect(reply.messages == [.accepted, .closed(index: 0, outcome: .finished)])
        #expect(reply.finishCount == 0)
    }

    @Test func independentRequestsDoNotInterfere() {
        activator.frontmost = 1
        let first = open(["/a"], wait: true)
        activator.frontmost = 2
        let second = open(["/b"], wait: true)

        coordinator.documentDidClose(id("/b"), outcome: .finished)
        #expect(first.messages == [.accepted])
        #expect(second.messages == [.accepted, .closed(index: 0, outcome: .finished)])
        #expect(activator.activated == [2])

        coordinator.documentDidClose(id("/a"), outcome: .aborted)
        #expect(first.messages == [.accepted, .closed(index: 0, outcome: .aborted)])
        #expect(activator.activated == [2, 1])
    }

    @Test func twoClientsWaitingForTheSameFileAreBothTold() {
        let first = open(["/a"], wait: true)
        let second = open(["/x", "/a"], wait: true)
        #expect(presenter.presented.count == 3)

        coordinator.documentDidClose(id("/a"), outcome: .finished)
        #expect(first.messages == [.accepted, .closed(index: 0, outcome: .finished)])
        #expect(first.finishCount == 1)
        #expect(second.messages == [.accepted, .closed(index: 1, outcome: .finished)])
        #expect(second.finishCount == 0)

        coordinator.documentDidClose(id("/x"), outcome: .finished)
        #expect(second.finishCount == 1)
    }

    @Test func theSameFileTwiceInOneRequestIsReportedForBothIndexes() {
        let reply = open(["/a", "/a"], wait: true)
        coordinator.documentDidClose(id("/a"), outcome: .finished)
        #expect(reply.messages == [.accepted, .closed(index: 0, outcome: .finished), .closed(index: 1, outcome: .finished)])
        #expect(reply.finishCount == 1)
    }

    @Test func waitingForAFileTheFrontEndAlreadyHasOpen() {
        let existing = coordinator.makeDocumentID()
        presenter.alreadyOpen["/a"] = existing  // opened from Finder earlier
        let reply = open(["/a"], wait: true)
        #expect(presenter.presented[0].id != existing)

        coordinator.documentDidClose(existing, outcome: .finished)
        #expect(reply.messages == [.accepted, .closed(index: 0, outcome: .finished)])
        #expect(reply.finishCount == 1)
    }

    @Test func aFileThatFailsToOpenIsReportedAborted() {
        // The front end reports the failure from inside present().
        presenter.onPresent = { [coordinator] presentation in
            if presentation.fileURL?.lastPathComponent == "bad" {
                coordinator.documentDidClose(presentation.id, outcome: .aborted)
            }
        }
        let reply = open(["/bad", "/good"], wait: true)
        #expect(reply.messages == [.accepted, .closed(index: 0, outcome: .aborted)])
        #expect(reply.finishCount == 0)
        coordinator.documentDidClose(id("/good"), outcome: .finished)
        #expect(reply.finishCount == 1)

        let single = open(["/elsewhere/bad"], wait: true)
        #expect(single.messages == [.accepted, .closed(index: 0, outcome: .aborted)])
        #expect(single.finishCount == 1)
    }

    @Test func quittingAbortsEveryWaiter() {
        let first = open(["/a", "/b", "/c"], wait: true)
        let second = open(["/d"], wait: true)
        let plain = open(["/e"])
        coordinator.documentDidClose(id("/b"), outcome: .finished)

        coordinator.applicationWillTerminate()
        #expect(first.messages == [
            .accepted,
            .closed(index: 1, outcome: .finished),
            .closed(index: 0, outcome: .aborted),
            .closed(index: 2, outcome: .aborted),
        ])
        #expect(first.finishCount == 1)
        #expect(second.messages == [.accepted, .closed(index: 0, outcome: .aborted)])
        #expect(second.finishCount == 1)
        #expect(plain.finishCount == 1)
        #expect(activator.activated.isEmpty)  // the app is going away; do not shuffle windows

        // Windows closing during termination change nothing.
        coordinator.documentDidClose(id("/a"), outcome: .finished)
        coordinator.applicationWillTerminate()
        #expect(first.messages.count == 4)
        #expect(first.finishCount == 1)
    }

    @Test func aDisconnectedClientLeavesOrdinaryDocumentsBehind() {
        let reply = open(["/a", "/b"], wait: true)
        coordinator.documentDidClose(id("/a"), outcome: .finished)

        coordinator.clientDidDisconnect(reply)
        #expect(presenter.modeChanges.map(\.0) == [id("/b")])
        #expect(presenter.modeChanges.map(\.1) == [.normal])

        coordinator.documentDidClose(id("/b"), outcome: .finished)
        #expect(reply.messages == [.accepted, .closed(index: 0, outcome: .finished)])
        #expect(reply.finishCount == 0)
        #expect(activator.activated.isEmpty)
        coordinator.clientDidDisconnect(reply)  // twice is harmless
        #expect(presenter.modeChanges.count == 1)
    }

    @Test func aDocumentStaysInWaitModeWhileAnotherClientWaitsForIt() {
        let first = open(["/a"], wait: true)
        let second = open(["/a"], wait: true)
        coordinator.clientDidDisconnect(first)
        #expect(presenter.modeChanges.isEmpty)

        coordinator.documentDidClose(id("/a"), outcome: .finished)
        #expect(first.messages == [.accepted])
        #expect(second.messages == [.accepted, .closed(index: 0, outcome: .finished)])
    }

    @Test func noPreviousApplicationMeansNothingToActivate() {
        activator.frontmost = nil
        _ = open(["/a"], wait: true)
        coordinator.documentDidClose(id("/a"), outcome: .finished)
        #expect(activator.activated.isEmpty)
    }

    @Test func thePreviousApplicationIsRecordedBeforePresenting() {
        presenter.onPresent = { [activator] _ in activator.frontmost = nil }  // we are frontmost now
        _ = open(["/a"], wait: true)
        coordinator.documentDidClose(id("/a"), outcome: .finished)
        #expect(activator.activated == [4242])
    }

    @Test func documentIDsAreUnique() {
        let ids = (0..<5).map { _ in coordinator.makeDocumentID() }
        _ = open(["/a", "/b"])
        #expect(Set(ids + presenter.presented.map(\.id)).count == 7)
    }
}
