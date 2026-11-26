import Foundation
import XCTest
@testable import AlphaSyncCore

final class OperationFailureTests: XCTestCase {
    func testValidationBeforeAnyWriteReportsUnchangedContents() {
        let failure = OperationFailure(NeoError.unsupportedCharacter("🙂"), action: .add)
        XCTAssertEqual(failure.completedFiles, 0)
        XCTAssertFalse(failure.currentFileMayHaveChanged)
        XCTAssertTrue(failure.localizedDescription.contains("No device files were changed."))
    }

    func testLaterValidationFailureRetainsEarlierCompletedFiles() {
        let child = OperationFailure(NeoError.limitsUnavailable, action: .add)
        let batch = OperationFailure(child, action: .add, completedFiles: 2)
        XCTAssertEqual(batch.completedFiles, 2)
        XCTAssertFalse(batch.currentFileMayHaveChanged)
        XCTAssertFalse(batch.localizedDescription.contains("No device files were changed."))
    }

    func testVerifiedCreationIsCountedEvenIfItsRefreshFails() {
        let child = OperationFailure(NeoError.disconnected, action: .add, completedFiles: 1)
        let batch = OperationFailure(child, action: .add, completedFiles: 2)
        XCTAssertEqual(batch.completedFiles, 3)
    }

    func testAttributeRejectionKeepsTheDeviceDetailWithoutInventingRecovery() throws {
        var request = NeoMessage(command: 0x1e)
        try request.set(0xa000, at: 5, width: 2)
        var reply = NeoMessage(command: 0x90)
        try reply.set(0xfffffff9, at: 1, width: 4)
        let rejection = NeoReplyError(request: request, reply: reply)
        let failure = OperationFailure(NeoWriteError(underlying: rejection), action: .add)
        let message = failure.localizedDescription
        for detail in ["0x1E", "0xA000", "0x90", "0xFFFFFFF9", "may already have changed"] {
            XCTAssertTrue(message.contains(detail))
        }
        XCTAssertFalse(message.contains("recovery copy"))
        XCTAssertFalse(message.contains("Reconnect it and try again"))
    }

    func testUnverifiedWriteKeepsRecoveryAndItsOriginalError() {
        let folder = URL(fileURLWithPath: "/Recovery Copies/Original")
        let write = NeoWriteError(underlying: NeoError.verificationFailed)
        let child = OperationFailure(write, action: .change, recoveryFolder: folder)
        let batch = OperationFailure(child, action: .change, completedFiles: 1)
        XCTAssertEqual(batch.completedFiles, 1)
        XCTAssertTrue(batch.currentFileMayHaveChanged)
        XCTAssertEqual(batch.recoveryFolder, folder)
        XCTAssertEqual(batch.underlying as? NeoError, .verificationFailed)
        XCTAssertFalse(batch.localizedDescription.contains("No device files were changed."))
    }
}
