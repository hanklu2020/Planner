# Planner 3.1.0 Build 316 驗收報告

2026-12-24 · 發行候選 · 自動釋放空間關閉

[下載 IPA 和兩冊 PDF](https://github.com/hanklu2020/Planner/actions/runs/51394321337/artifacts/17690460091) · [原始碼](https://github.com/hanklu2020/Planner/commit/2be0b00079f773a049f364de7a293361595bf5da) · [建置與測試](https://github.com/hanklu2020/Planner/actions/runs/51392263288) · [獨立驗證](https://github.com/hanklu2020/Planner/actions/runs/51394321337)

## 判定

通過 macOS 26、Xcode 26.6 建置和 iPhone 17 Pro / iOS 26.4.1 模擬器驗收。52 項非介面測試、5 項介面測試均通過，失敗與跳過均為 0。所有測試資料由測試程序建立。可供同身分 AltStore 重簽及實機驗收。真實 Google 帳號還原、實體裝置更新與紙本列印尚待驗證。原分支與 main 未合併。

| 檢查 | 結果及界線 |
| --- | --- |
| 基準 | 從 3.0.0 Build 304 d832f0e470783f582371ba2b89e9682f0e4c4132 建立 codex/planner-3-1。中間版本僅作開發，部分工作排隊後取消，採用完整通過的第 47 次建置 |
| 安裝包 | ZIP CRC、執行位元、Mach-O ARM64、Info.plist、com.personalplanner.mvp、3.1.0、316、iOS 17.0 及檔案分享設定通過。未簽署，需 AltStore 重簽 |
| 六週週期 | 第 59 至 61 期、跨年邊界、頻次超標與成果多次紀錄、零成果保留行為、歷史日期修正、禁止未來紀錄、週習慣及 SQLite 往返通過。UI 測試經主題切換至看板、建立目標、展開及收合六週、切回主題 |
| 星號 | 星號按任務安排日與 focusDate 判定。當日上限三筆、異日、改期、持久化與相鄰任務不變通過。清單滑動標星的實機外觀待驗 |
| 計畫 | 取消刪除、連續刪除、保留相鄰任務與重開，及目標建立、任務安排與完成、批次排程通過 |
| 日記出版 | 原始文字順序保留，縮小附件及日期間距。右圖左文，圖片下方恢復全寬。最終七篇合成日記在同一 A4 頁，中文版人脈總冊一頁。兩冊通過 veraPDF 2u 與 Poppler 中文擷取。開發樣本曾轉圖查閱，最終版核對文字流和頁數，未以實體印表機驗收 |
| 年度壓力 | [Build 304](https://github.com/hanklu2020/Planner/actions/runs/51263973021) 的 366 篇合成案例 399 頁、450180 bytes。Build 316 同測試為 102 頁、200901 bytes，減少 297 頁（74.4%）。執行器和 OS 不同。只對兩個交付樣本宣稱通過 PDF/A-2u |
| Drive | 7 個記憶體 HTTP 替身測試通過。含首次同步不讀 root、重試、撤權、換帳號、資料夾移動、錯誤碼、回應遺失、損壞的讀回、來源重用、跨年編輯及還原。保留 drive.file。新增唯讀驗證入口，不需要切換工作區即可讀回比對 |
| 31 天與磁碟 | 第 30、31 天保留，第 32、33 天僅在通過檢查的合成資料成為候選。測試缺圖、待傳、斷網、按 ID 讀回、跨年回寫、刪除不復活、不完整備份拒絕匯出。共用附件不丟失。SQLite 測試檔 1220608 → 217088 bytes，減少 1003520 bytes。使用二進位測試內容，未量測 iPhone 系統可用空間 |
| 隱私與還原 | 人脈頭像、計畫及目標留在本機完整備份，雲端原稿僅含日記及人脈的指定內容。舊 Markdown、JSON 與 ZIP 測試不涵蓋所有實機歷史變體 |

## 設計取捨及未完成事項

- 未歸期目標保留在主題的「待歸期」。編輯時指定期或週。新期與新週預設不繼承，可自行複製上期設定。頻次以不同執行日計算，實際週均按含當天的已過日數換算，成果型顯示總量除以六。成果上限為目標值。左減撤回最後增加的單位，右加計入今天，過去日期直接點格子。週界依實際貢獻分段。
- 設計沿用既有六領域。未新增自訂領域管理。較小螢幕、最大輔助字級、注音、不同圖片比例和真實手勢仍需目視驗收。舊目標採可選欄位相容讀取，不保證舊 App 可安全寫回新欄位。
- 日記正文、圖片及月份原稿經版本與摘要檢查。保留舊版和未發布檔案，可能看到同名檔。未對已發布雲端檔案進行破壞性整理，未提供所有檔案的固定 Drive ID、大型檔案分段續傳或自動裝置交接。依既有單一寫入裝置使用。完整匯出、全庫搜尋與重新發布時可能下載多個月份。
- 介面提供手動更新、既有自動更新、前景重試與唯讀還原比對。未加入完整的逐檔背景續傳佇列。正式清理開關仍由程式停用。合成測試可驗證釋放及取回機制，目前無法在使用者工作區開啟自動清理。保留唯一原稿與既有備份。
- Google 實機測試待帳號持有人執行。以測試資料驗證真實還原、圖片更換、離線再連線、跨年編輯、刪除及清理後重讀前，不開啟自動清理。換機用 Drive 還原的是日記與人脈文字副本，完整遷移另需完整備份。

## 安裝驗收

1. 先在舊版匯出完整 ZIP 並保存在私人位置。若超出大小限制，另存完整工作區。保留原 App。
2. 登入 GitHub 後下載並解壓，使用原 AltStore Apple ID 與相同簽署身分選取 IPA。若提示需要刪除舊 App、另建不同身分或資料異常則停止。
3. 核對舊資料、星號、六週看板與兩冊預覽。設定與備份中執行「唯讀驗證 Drive 還原」。若本機有新內容，先確認正確帳號、備份和同步結果。用獨立測試工作區另做還原演練，勿以唯一工作區測試清理。

## SHA-256

| 檔案 | SHA-256 |
| --- | --- |
| GitHub 整包 ZIP | 89f08fccceaae2df2d0103d996564c41ff7ec75b0025059c737516b51533f21e |
| Planner-3.1.0-Build316.ipa | 791493e47884b7e569b7e179e010ba54fcde089d8bed2da5a7ebcc66a3ab4304 |
| Journal-2026.pdf | 1a40f71c17b3e785ed53d8e9dfd9beab213873d17099dd71f4bc7fd119789dec |
| Contacts.pdf | 8ad620f106c26143744f3c5c4923ad0636ec666c702a9d5975d85bf5fba0f524 |

## XCTest 明細

| 測試組 | 測試 | 秒 | 結果 |
| --- | --- | ---: | --- |
| CloudTests | testCorruptReadbackStopsPublicationWithFileName | 0.216 | PASS |
| CloudTests | testFirstSyncWithRoot404AndRetry | 0.105 | PASS |
| CloudTests | testHTTPFailureIdentifiesStep | 0.002 | PASS |
| CloudTests | testOfflineRevokeAccountAndMovedFolder | 0.026 | PASS |
| CloudTests | testPublicationBarrierCrossYearLostReplyAndRestore | 0.187 | PASS |
| CloudTests | testServerVersionAdvanceAndUnpublishedSourceReuse | 0.065 | PASS |
| CloudTests | testVerifiedReleaseAndRehydrate | 0.130 | PASS |
| ContactSetMapTests | testLayoutAvoidsPhantomIntersections | 0.008 | PASS |
| ContactSetMapTests | testLiveScopeIncludesAnEmptyCircleWhenSomeoneJoinsIt | 0.001 | PASS |
| ContactSetMapTests | testPairwiseOverlapsWithNoTripleLeaveCenterClear | 0.040 | PASS |
| ContactSetMapTests | testScopedCountsAndRoutesRemainExact | 0.001 | PASS |
| ContactSetMapTests | testUnsupportedComplexShapeKeepsAllRegionsForMatrix | 0.001 | PASS |
| CycleTests | testCalendarAndQuota | 0.020 | PASS |
| CycleTests | testLinkedDaysAndHistory | 0.002 | PASS |
| CycleTests | testPrintWrap | 0.638 | PASS |
| CycleTests | testRecoveryReleasesDiskAndRetainsSharedPicture | 0.049 | PASS |
| CycleTests | testStarOnOtherDay | 0.001 | PASS |
| LifeTests | testAnnualMixedBookAndLargeParagraph | 0.841 | PASS |
| LifeTests | testDayBoundaryAndPartialPhotoFailClosed | 0.005 | PASS |
| LifeTests | testDinnerToBooksAndFreshRestore | 0.164 | PASS |
| LifeTests | testFrozenTargetAfterReorderAndRestart | 0.027 | PASS |
| LifeTests | testPrintableExamples | 0.161 | PASS |
| LifeTests | testTwoWritersAndLegacyVersions | 0.008 | PASS |
| MarkdownTests | testBirthdayMetadataKeepsTagsAndLegacyMarkdownReadable | 0.005 | PASS |
| MarkdownTests | testDeletedJournalCompletionStaysHiddenAfterReload | 0.039 | PASS |
| MarkdownTests | testDeletingContactRemovesItsMarkdownAndKeepsOtherPerson | 0.020 | PASS |
| MarkdownTests | testExternalChangesAreNotOverwritten | 0.021 | PASS |
| MarkdownTests | testLargeJournalAndDuplicateNamesRemainSeparate | 0.142 | PASS |
| MarkdownTests | testLegacyMissingFieldsAndStringStorage | 0.010 | PASS |
| MarkdownTests | testMarkdownReadableRoundTripAndNoDuplicateBodiesInCore | 0.022 | PASS |
| MarkdownTests | testMarkdownSurvivesDeletingPlansAndRenamingTask | 0.034 | PASS |
| MarkdownTests | testMissingAndCorruptCoreRebuildFromMarkdown | 0.040 | PASS |
| MarkdownTests | testPartlyDamagedMarkdownPreservesGoodFilesAndArchivesBadBytes | 0.027 | PASS |
| MarkdownTests | testPendingWriteRecoveryAndEmptyFolderDetection | 0.040 | PASS |
| MarkdownTests | testPlanningOnlySaveDoesNotRewriteMarkdown | 0.027 | PASS |
| MarkdownTests | testStartupCreateRememberReloadAndHistoryIndependence | 0.446 | PASS |
| MarkdownTests | testVersionTwoMissingOptionalCollectionsStillLoads | 0.002 | PASS |
| PlannerTests | testAgendaDragKeepsBatchOrderAndUndoesCrossDayPlacement | 0.024 | PASS |
| PlannerTests | testBackupRejectsFutureVersionDuplicateAndDanglingLinks | 0.081 | PASS |
| PlannerTests | testBulkSchedulingUndoPreservesDeadlineCompletionAndOtherEdits | 0.031 | PASS |
| PlannerTests | testCancelledTasksDoNotInflateGoalProgress | 0.021 | PASS |
| PlannerTests | testCorruptFileLocksWritesUntilValidRestore | 0.011 | PASS |
| PlannerTests | testCorruptLegacyDataDoesNotSilentlyDisappear | 0.008 | PASS |
| PlannerTests | testCrossYearWeekAndLeapDay | 0.003 | PASS |
| PlannerTests | testDaylightSavingUsesCalendarDays | 0.002 | PASS |
| PlannerTests | testDiskRoundTripAndPreviousSnapshot | 0.006 | PASS |
| PlannerTests | testFocusPersistsAndMovesOnlySelectedTask | 0.035 | PASS |
| PlannerTests | testLegacyMigrationPreservesIDsAndOriginalKeys | 0.013 | PASS |
| PlannerTests | testLooseWeekDoesNotBecomeADay | 0.001 | PASS |
| PlannerTests | testMonthAndYearRemainLoose | 0.082 | PASS |
| PlannerTests | testPastPlanAndDeadlineAreDistinct | 0.001 | PASS |
| PlannerTests | testSharedTasksCompletionReopenAndManualGoalAchievement | 0.027 | PASS |
| PlannerUITests | testAttentionSwipeDeletionKeepsNeighborAndHonorsCancel | 118.809 | PASS |
| PlannerUITests | testCreateGoalTaskScheduleAndComplete | 48.020 | PASS |
| PlannerUITests | testPDFPreviewStaysOpenAndReopens | 67.306 | PASS |
| PlannerUITests | testSixWeekBoard | 45.544 | PASS |
| PlannerUITests | testUnplannedBulkAndContinuousScheduling | 56.177 | PASS |
