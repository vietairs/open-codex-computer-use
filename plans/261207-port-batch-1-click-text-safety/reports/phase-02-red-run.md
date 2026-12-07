# Text write path: red run

All runs were made from the worktree root, with the Bash sandbox off for SwiftPM only. The code under test was the phase 1 state, with no phase 2 source change yet.

The run has two passes. One compile-red file stops the whole test target, so pass A ran only the tests that compile on the unfixed code. Pass B then added the tests that name new symbols.

## Pass A: tests that compile on the unfixed code

Command: `swift test --filter "TypeTextDeliveryTests|SecureSnapshotRedactionTests|ActionSafetyWiringTests|BatchActionRunnerTests"`. Exit 1: 81 tests ran, with 18 failures.

| Test | Label | Observed before the fix |
|---|---|---|
| `TypeTextDeliveryTests.testSecureFieldBySubrolePostsKeysAndNeverWritesTheValue` | true red | route `setFocusedValue`, not `postKeysToProcess`; `setValueCalls` 1, `postKeysCalls` 0 |
| `TypeTextDeliveryTests.testSecureFieldByRolePostsKeysAndNeverWritesTheValue` | true red | the same four failures |
| `TypeTextDeliveryTests.testAttemptedWriteThatThrowsIsNeverResentAsKeys` | regression pin | passed |
| `TypeTextDeliveryTests.testSettableTextFieldFallsBackToKeysOnlyWhenNoWriteWasAttempted` (renamed) | regression pin | passed |
| `SecureSnapshotRedactionTests.testSecureValuesNeverRenderWithBatchedReads` | true red | rendered `Value: hunter2-planted`, `Value: hunter2-role` and the row text `hunter2-row` |
| `SecureSnapshotRedactionTests.testSecureValuesNeverRenderWithSingleReads` | true red | the same lines |
| `SecureSnapshotRedactionTests.testSecureFieldCostsTheSameRoundTripsAsAPlainFieldWhenBatched` | regression pin (the phase file expected true red) | passed: both nodes already cost one batch, one action-name read and one settable check |
| `ActionSafetyWiringTests.testTypeTextHasNoAppendWriteAndNoSnapshotFocusChooser` | true red | both names are present |
| `ActionSafetyWiringTests.testTypeTextReadsFocusLiveAndWritesThroughTheCheckedSequence` | true red | `typeTextUsingAccessibility(` is missing and `snapshot.focusedElement` is present |
| `ActionSafetyWiringTests.testNoSwitchTreatsFailureAndCannotCompleteAsNothingHappened` | true red | it found `case .failure, .attributeUnsupported, .actionUnsupported, .cannotComplete, .noValue, .invalidUIElement, .illegalArgument:` |
| `ActionSafetyWiringTests.testSnapshotValueAccessorDropsSecretAttributesOnSecureElements` | true red | the accessor has no `isSecretTextAttribute(` and no `isSecureTextElement(` |
| `ActionSafetyWiringTests.testSecretTextAttributeReadersStayOnTheAllowlist` | true red | the site set had `typeTextBySettingFocusedValueIfAvailable`; it lacked `typeTextUsingAccessibility`, `selectedTextAttributes` and `isSecretTextAttribute` |
| `BatchActionRunnerTests` (Live focus section removed) | n/a | 51 tests passed |

## Pass B: tests that name new symbols (compile red)

Command: `swift build --build-tests`. Exit 1.

The Swift frontend stopped after the first failing file, as in phase 1. It reported `SecureTextFieldTests.swift`, with 13 errors of the form "cannot find 'isSecureTextElement' in scope" and "cannot find 'isSecretTextAttribute' in scope".

The following tests are compile red by construction. Each names a symbol that is missing at the base, or that was private there.

- `TypedTextReplacementTests`. It needs `typedTextReplacement`. The file has 4 tests, including the seeded differential check and the 100,000-unit timed check.
- `TypedTextWriteSequenceTests`. It needs `TypedTextWriteBindings` and `writeTypedTextThroughAccessibility`. The file has 14 tests, which cover cases a to n.
- `TypeTextDeliveryTests.testSettableSelectedTextAloneRoutesToTheAccessibilityWrite`. It needs the `isSelectedTextSettable:` argument.
- The three `copySelectedText` tests in `SecureSnapshotRedactionTests`. `copySelectedText` was private.

Per-test labels for pass B (all compile red):

| File | Tests |
|---|---|
| `SecureTextFieldTests` | `testSecureSubroleAloneIsSecure`, `testSecureRoleAloneIsSecure`, `testSecureRoleAndSubroleTogetherAreSecure`, `testSearchFieldIsNotSecure`, `testUnreadableRoleAndSubroleFailOpenAsNotSecure`, `testOnlyValueAndSelectedTextAreSecretAttributes` |
| `TypedTextReplacementTests` | `testReplacementKeepsUTF16SelectionAndCaret`, `testReplacementRejectsInvalidSelection`, `testSmallInputsAgreeWithTheReference`, `testLargeInputAgreesWithTheReferenceQuickly` |
| `TypedTextWriteSequenceTests` | `testSecureFieldReadsAndWritesNothing`, `testSettableSelectedTextIsWrittenOnce`, `testRefusedSelectedTextWriteThrowsAndIsNeverResentAsKeys`, `testSelectedTextWriteRefusesWhenFocusMoved`, `testValuePathReplacesTheSelectionAndPlacesTheCaretAfterTheText`, `testMissingCapabilityOrUnreadableStateWritesNothing`, `testOutOfBoundsSelectionWritesNothing`, `testTextOrSelectionChangedBeforeWritingThrows`, `testFailedValueWriteThrowsAndLeavesTheCaret`, `testValueChangedAfterWritingThrowsAndLeavesTheCaret`, `testCaretThatCannotBeRestoredThrows`, `testPlaceholderValueIsReplacedNotSpliced`, `testFocusLostAfterWritingThrowsAndLeavesTheCaret`, `testDebugLogCarriesOnlyBooleans` |
| `TypeTextDeliveryTests` | `testSettableSelectedTextAloneRoutesToTheAccessibilityWrite` |
| `SecureSnapshotRedactionTests` | `testSelectedTextOfASecureFieldIsDroppedInOneBatchedRead`, `testSelectedTextOfASecureFieldIsNeverReadWhenTheBatchFails`, `testSelectedTextOfAPlainFieldCostsTwoExtraSingleReadsWhenTheBatchFails` |

The allowlist scan (`testSecretTextAttributeReadersStayOnTheAllowlist`) was true red, not a regression pin as the phase file expected, because the set of sites changes in this phase.

## After the fix

| Command | Exit | Result |
|---|---|---|
| `swift test --filter "TypeTextDeliveryTests\|SecureTextFieldTests\|SecureSnapshotRedactionTests\|TypedTextReplacementTests\|TypedTextWriteSequenceTests\|ActionSafetyWiringTests"` | 0 | 58 tests, 0 failures |

## Differential check

The seeded check found no disagreement. Its input set holds 500 strings, and every range from -1 to n+1 was tried on each one.

The "lone high surrogate" piece is not a lone surrogate. `String(decoding: [0xD83D], as: UTF16.self)` decodes to U+FFFD, because a Swift String cannot hold an unpaired surrogate. So `NSString` and `String(decoding:)` never saw a lone surrogate, and there was nothing to choose between.

The 100,000-unit input agreed with the reference and finished well under 1 second.
