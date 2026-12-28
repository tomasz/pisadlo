import PisadloWire
import Testing

@Test func exitCodesFollowTheDocumentedContract() {
    #expect(ExitCode.success.rawValue == 0)
    #expect(ExitCode.aborted.rawValue != 0)
    #expect(OpenRequest() == OpenRequest(files: [], wait: false, readOnly: false))
}
