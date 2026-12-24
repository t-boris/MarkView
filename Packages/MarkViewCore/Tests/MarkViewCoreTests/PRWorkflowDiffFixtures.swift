import Foundation

/// The unified diffs the direct-hit tests analyze, one per test and edit.
enum PRDiffFixtures {
    static let unifiedDiffParserHandlesReplacementsInsertionsDeletionsAndMultipleHunks = """
    diff --git a/Sources/Pricing.swift b/Sources/Pricing.swift
    index 1111111..2222222 100644
    --- a/Sources/Pricing.swift
    +++ b/Sources/Pricing.swift
    @@ -2,5 +2,6 @@ func header() {
     line_2
    -line_3_old
    +line_3_new
    +line_3_extra
     line_4
     line_5
    @@ -12,6 +13,8 @@ func middle() {
     line_12
     line_13
     line_14
    +inserted_1
    +inserted_2
     line_15
     line_16
     line_17
    @@ -25,5 +28,3 @@ func tail() {
     line_25
    -deleted_26
    -deleted_27
     line_28
     line_29
    """

    static let unifiedDiffParserHandlesAddedDeletedRenamedQuotedAndNoNewlineFiles = """
    diff --git a/Sources/Added.swift b/Sources/Added.swift
    new file mode 100644
    index 0000000..1234567
    --- /dev/null
    +++ b/Sources/Added.swift
    @@ -0,0 +1,3 @@
    +line_1
    +line_2
    +line_3
    diff --git a/Sources/Deleted.swift b/Sources/Deleted.swift
    deleted file mode 100644
    index 1234567..0000000
    --- a/Sources/Deleted.swift
    +++ /dev/null
    @@ -1,2 +0,0 @@
    -old_1
    -old_2
    diff --git a/Sources/OldName.swift b/Sources/NewName.swift
    similarity index 90%
    rename from Sources/OldName.swift
    rename to Sources/NewName.swift
    --- a/Sources/OldName.swift
    +++ b/Sources/NewName.swift
    @@ -1,2 +1,2 @@
     keep
    -old_end
    \\ No newline at end of file
    +new_end
    \\ No newline at end of file
    diff --git "a/Sources/caf\\303\\251 file.swift" "b/Sources/caf\\303\\251 file.swift"
    --- "a/Sources/caf\\303\\251 file.swift"
    +++ "b/Sources/caf\\303\\251 file.swift"
    @@ -1 +1 @@
    -a
    +b
    """

    static let unifiedDiffParserHandlesZeroContextHunksAndDashPrefixLines = """
    diff --git a/README.md b/README.md
    --- a/README.md
    +++ b/README.md
    @@ -14,0 +15,2 @@
    +inserted_a
    +inserted_b
    @@ -20,2 +22,0 @@
    --- removed_header_like
    -removed_second
    """

    static let baseVerifiedDirectHitOnEditedDeletedAndPurelyInsertedLines = """
    diff --git a/Sources/OrderService.swift b/Sources/OrderService.swift
    --- a/Sources/OrderService.swift
    +++ b/Sources/OrderService.swift
    @@ -5,3 +5,3 @@
     order_5()
    -order_6()
    +order_6_modified()
     order_7()
    @@ -13,3 +13,2 @@
     order_13()
    -order_14()
     order_15()
    @@ -21,4 +20,5 @@
     order_21()
     order_22()
    +inserted_inside_step3()
     order_23()
     order_24()
    """

    static let unrelatedEditsInSameFileAboveBelowAndOtherFunctionProduceNoDirectHit = """
    diff --git a/Sources/Billing.swift b/Sources/Billing.swift
    --- a/Sources/Billing.swift
    +++ b/Sources/Billing.swift
    @@ -13,4 +13,6 @@ func helperBefore() {
     billing_13()
     billing_14()
    +added_before_step_1()
    +added_before_step_2()
     billing_15()
     billing_16()
    @@ -19,4 +21,5 @@ func targetStep() {
     billing_19()
     billing_20()
    +added_after_step_1()
     billing_21()
     billing_22()
    @@ -29,3 +32,3 @@ func unrelatedFunction() {
     billing_29()
    -billing_30()
    +other_function_modified()
     billing_31()
    @@ -39,2 +42,3 @@ func endOfFile() {
     billing_39()
     billing_40()
    +added_at_eof()
    """

    static let deletedFileCitedByWorkflowStepProducesConfirmedDirectHit = """
    diff --git a/Sources/LegacyAuth.swift b/Sources/LegacyAuth.swift
    deleted file mode 100644
    index abcdef1..0000000
    --- a/Sources/LegacyAuth.swift
    +++ /dev/null
    @@ -1,10 +0,0 @@
    -legacy_1()
    -legacy_2()
    -legacy_3()
    -legacy_4()
    -legacy_5()
    -legacy_6()
    -legacy_7()
    -legacy_8()
    -legacy_9()
    -legacy_10()
    """

    static let headVerifiedCitationsHitAdditionsAndInteriorDeletionsOnly = """
    diff --git a/Sources/SyncEngine.swift b/Sources/SyncEngine.swift
    --- a/Sources/SyncEngine.swift
    +++ b/Sources/SyncEngine.swift
    @@ -1,5 +1,2 @@
     sync_1()
    -sync_2()
    -sync_3()
    -sync_4()
     sync_5()
    @@ -8,4 +5,6 @@
     sync_8()
     sync_9()
    +sync_new_a()
    +sync_new_b()
     sync_10()
     sync_11()
    @@ -14,6 +13,4 @@
     sync_14()
     sync_15()
    -sync_16()
    -sync_17()
     sync_18()
     sync_19()
    """
}

/// The diffs for coverage, attribution and unreliably mapped citations.
extension PRDiffFixtures {
    static let reliablyMappedStaleCitationHitsShiftedRangeAndIgnoresUnshiftedLineNumbersShiftedEdit = """
    diff --git a/Sources/Payments.swift b/Sources/Payments.swift
    --- a/Sources/Payments.swift
    +++ b/Sources/Payments.swift
    @@ -21,3 +21,3 @@
     pay_6()
    -pay_7()
    +pay_7_updated_in_pr()
     pay_8()
    """

    static let reliablyMappedStaleCitationHitsShiftedRangeAndIgnoresUnshiftedLineNumbersUnshiftedEdit = """
    diff --git a/Sources/Payments.swift b/Sources/Payments.swift
    --- a/Sources/Payments.swift
    +++ b/Sources/Payments.swift
    @@ -6,3 +6,3 @@
     prepended_helper_6()
    -prepended_helper_7()
    +prepended_helper_7_modified()
     prepended_helper_8()
    """

    static let unverifiedStaleCitationWithoutOriginOmitsRawLineOverlap = """
    diff --git a/Sources/Shipping.swift b/Sources/Shipping.swift
    --- a/Sources/Shipping.swift
    +++ b/Sources/Shipping.swift
    @@ -5,3 +5,3 @@
     rewritten_ship_5()
    -rewritten_ship_6()
    +rewritten_ship_6_edited()
     rewritten_ship_7()
    """

    static let partialCoverageShowsConfirmedHitsAlongsideIncompleteWorkflows = """
    diff --git a/Sources/WorkflowA.swift b/Sources/WorkflowA.swift
    --- a/Sources/WorkflowA.swift
    +++ b/Sources/WorkflowA.swift
    @@ -4,3 +4,3 @@
     alpha_4()
    -alpha_5()
    +alpha_5_changed()
     alpha_6()
    """

    static let completeCoverageWithNoHitsSetsNoAffectedWorkflowsMessage = """
    diff --git a/Sources/Other.swift b/Sources/Other.swift
    --- a/Sources/Other.swift
    +++ b/Sources/Other.swift
    @@ -1,3 +1,3 @@
     other_1()
    -other_2()
    +other_2_updated()
     other_3()
    """

    static let patchOnlyFallbackMarksIncompleteOmitsOverlapAndSuppressesEmptyState = """
    diff --git a/Sources/Router.swift b/Sources/Router.swift
    --- a/Sources/Router.swift
    +++ b/Sources/Router.swift
    @@ -4,3 +4,3 @@
     route_4()
    -route_5()
    +route_5_changed()
     route_6()
    """

    static let deduplicationPrefersOriginalOverTranslationAndLatestCreatedAt = """
    diff --git a/Sources/Service.swift b/Sources/Service.swift
    --- a/Sources/Service.swift
    +++ b/Sources/Service.swift
    @@ -2,3 +2,3 @@
     svc_2()
    -svc_3()
    +svc_3_new()
     svc_4()
    """

    static let edgeCitationsProduceDirectHitsAndCoverageGapsAndDeduplicateWithNodes = """
    diff --git a/Sources/Handoff.swift b/Sources/Handoff.swift
    --- a/Sources/Handoff.swift
    +++ b/Sources/Handoff.swift
    @@ -4,3 +4,3 @@
     handoff_4()
    -handoff_5()
    +handoff_5_changed()
     handoff_6()
    """

    static let renamedAndAddedFilesProduceAccurateDirectHits = """
    diff --git a/Sources/OldWorker.swift b/Sources/NewWorker.swift
    similarity index 92%
    rename from Sources/OldWorker.swift
    rename to Sources/NewWorker.swift
    --- a/Sources/OldWorker.swift
    +++ b/Sources/NewWorker.swift
    @@ -5,3 +5,3 @@
     worker_5()
    -worker_6()
    +worker_6_renamed_and_edited()
     worker_7()
    diff --git a/Sources/NewStep.swift b/Sources/NewStep.swift
    new file mode 100644
    index 0000000..1111111
    --- /dev/null
    +++ b/Sources/NewStep.swift
    @@ -0,0 +1,8 @@
    +added_1()
    +added_2()
    +added_3()
    +added_4()
    +added_5()
    +added_6()
    +added_7()
    +added_8()
    """

    static let unchangedContextBetweenTwoChangeBlocksInSameHunkDoesNotHit = """
    diff --git a/Sources/Pipeline.swift b/Sources/Pipeline.swift
    --- a/Sources/Pipeline.swift
    +++ b/Sources/Pipeline.swift
    @@ -4,9 +4,9 @@
     pipe_4()
    -pipe_5()
    +pipe_5_modified()
     pipe_6()
     pipe_7()
     pipe_8()
     pipe_9()
     pipe_10()
    -pipe_11()
    +pipe_11_modified()
     pipe_12()
    """

    static let mappedHeadOnAddedFileAndNonGitMultiFileDiff = """
    --- /dev/null
    +++ b/Sources/NewFeature.swift
    @@ -0,0 +1,15 @@
    +imports_1()
    +imports_2()
    +imports_3()
    +imports_4()
    +imports_5()
    +feat_1()
    +feat_2()
    +feat_3()
    +feat_4()
    +feat_5()
    +feat_6()
    +feat_7()
    +feat_8()
    +feat_9()
    +feat_10()
    --- a/Sources/Other.swift
    +++ b/Sources/Other.swift
    @@ -1,2 +1,2 @@
     keep
    -old
    +new
    """

    static let missingSourceHashOmitsOverlapAndRecordsCoverageGap = """
    diff --git a/Sources/NoHashNode.swift b/Sources/NoHashNode.swift
    --- a/Sources/NoHashNode.swift
    +++ b/Sources/NoHashNode.swift
    @@ -2,3 +2,3 @@
     nh_2()
    -nh_3()
    +nh_3_edited()
     nh_4()
    """
}
