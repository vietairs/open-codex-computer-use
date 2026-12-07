# Phase 1 red run: click chain safety

All runs from `/Users/hvnguyen/Projects/open-codex-computer-use/.claude/worktrees/port-batch-1-click-text-safety` on unchanged production code (8b38b9f sources), with the Bash sandbox off for SwiftPM only.

## Run 1: wiring scan alone

Command: `swift test --filter ActionSafetyWiringTests` (only `ActionSafetyWiringTests.swift` added to the test target). Exit code 1.

| Test | Label | Result on 8b38b9f |
|---|---|---|
| testClickActionDispatchGradesEveryAnswerThroughTheSequence | true red | fails: line 64 XCTAssertTrue (no `performClickActionSequence(`), line 65 XCTAssertFalse (`case .failure` present) |
| testContainingListSelectionGradesTheWriteThroughTheStopRule | true red | fails: line 70 XCTAssertTrue, line 71 XCTAssertFalse |
| testElementClickReadsEnabledStateBeforeComputingTheClickPoint | true red | fails: line 76 XCTUnwrap, "the element click branch must look the element up through lookupActionableElement" |
| testSecondaryActionReadsEnabledStateBeforePerformingTheAction | true red | fails: line 86 XCTUnwrap (no `lookupActionableElement(`) |
| testDragsPrepareTheReleaseBeforePressingAndReleaseOnFailure | true red | fails: line 101 XCTUnwrap, `static func dragTargeted(` has no `preparedMouseRelease(` |
| testSkyKeyMenuWalkHasNoDisabledCheck | regression pin | passes on 8b38b9f and must stay passing |

Verbatim tail:

```text
ActionSafetyWiringTests.swift:64: error: -[...testClickActionDispatchGradesEveryAnswerThroughTheSequence] : XCTAssertTrue failed
ActionSafetyWiringTests.swift:65: error: -[...testClickActionDispatchGradesEveryAnswerThroughTheSequence] : XCTAssertFalse failed
ActionSafetyWiringTests.swift:70: error: -[...testContainingListSelectionGradesTheWriteThroughTheStopRule] : XCTAssertTrue failed
ActionSafetyWiringTests.swift:71: error: -[...testContainingListSelectionGradesTheWriteThroughTheStopRule] : XCTAssertFalse failed
ActionSafetyWiringTests.swift:101: error: -[...testDragsPrepareTheReleaseBeforePressingAndReleaseOnFailure] : XCTUnwrap failed: expected non-nil value of type "Int" -     static func dragTargeted(
ActionSafetyWiringTests.swift:76: error: -[...testElementClickReadsEnabledStateBeforeComputingTheClickPoint] : XCTUnwrap failed: expected non-nil value of type "Int" - the element click branch must look the element up through lookupActionableElement
ActionSafetyWiringTests.swift:86: error: -[...testSecondaryActionReadsEnabledStateBeforePerformingTheAction] : XCTUnwrap failed: expected non-nil value of type "Int"
Test Case '-[...testSkyKeyMenuWalkHasNoDisabledCheck]' passed (0.001 seconds).
Executed 6 tests, with 7 failures (0 unexpected) in 3.907 (3.908) seconds
```

## Run 2: all four files, before any production change

Command: `swift test --filter "ClickOutcomeGradingTests|DisabledControlRefusalTests|MouseReleaseOnFailureTests|ActionSafetyWiringTests"`. Exit code 1 (build failed).

The Swift frontend stopped at the first failing file, so only one file's errors are printed:

```text
DisabledControlRefusalTests.swift:10:13: error: cannot find 'disabledControlRefusal' in scope
DisabledControlRefusalTests.swift:13:22: error: cannot find 'disabledControlRefusal' in scope
DisabledControlRefusalTests.swift:18:22: error: cannot find 'disabledControlRefusal' in scope
DisabledControlRefusalTests.swift:23:22: error: cannot find 'disabledControlRefusal' in scope
DisabledControlRefusalTests.swift:24:22: error: cannot find 'disabledControlRefusal' in scope
DisabledControlRefusalTests.swift:29:13: error: cannot find 'disabledControlRefusal' in scope
error: Build failed
```

| File | Label | Why |
|---|---|---|
| DisabledControlRefusalTests.swift | compile red | `disabledControlRefusal` does not exist at 8b38b9f (shown above) |
| ClickOutcomeGradingTests.swift | compile red | names only `clickActionRan`, `clickAttributeWasSet`, `performClickActionSequence`, none of which exist at 8b38b9f; not printed because the frontend stopped first |
| MouseReleaseOnFailureTests.swift | compile red | names only `InputSimulation.withMouseReleaseOnFailure` and `InputSimulation.postDragSteps`, which do not exist at 8b38b9f; not printed for the same reason |

Compile red proves only that the helpers are new. The wiring scan (run 1) is what proves the production paths were changed.

## Run 3: after the code change (green)

Same command as run 2. Exit code 0. `Executed 22 tests, with 0 failures`: ActionSafetyWiringTests 6, ClickOutcomeGradingTests 7, DisabledControlRefusalTests 4, MouseReleaseOnFailureTests 5.
