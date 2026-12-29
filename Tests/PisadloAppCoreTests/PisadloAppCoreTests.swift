import PisadloAppCore
import PisadloWire
import Testing

/// The exit code git acts on; both front ends report a close through this.
@Test(arguments: [
    (false, false, CloseOutcome.finished),  // Cmd+Return, Cmd+W with nothing unsaved
    (false, true, .aborted),  // Cmd+W with unsaved changes
    (true, false, .aborted),  // Esc
    (true, true, .aborted),
])
func closesAreAbortedAfterEscapeOrWithUnsavedChanges(aborted: Bool, hasUnsavedChanges: Bool, outcome: CloseOutcome) {
    #expect(CloseOutcome(aborted: aborted, hasUnsavedChanges: hasUnsavedChanges) == outcome)
}
