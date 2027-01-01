; Generated from firmware/particleman/abi/particleman_abi.json by gen_abi.py: don't edit; edit the source and run `make particleman-abi`.
;
; Checks that lib/particleman/abi/abi.inc has every value the source gives:
; a wrong value assembles a TRAP 15, which psim reports as a failure.
; (pasm has no comparisons, so `(a) ^ (b)` is non-zero, and true, when they differ.)

.include "lib/particleman/abi/abi.inc"

.org 0x00000100
.if (PmAbiVersion) ^ (2)
    TRAP    15
.endif
.if (PmImageFormatVersion) ^ (1)
    TRAP    15
.endif
.if (PmStubZeroPageBase) ^ (0)
    TRAP    15
.endif
.if (PmStubZeroPageBytes) ^ (40)
    TRAP    15
.endif
.if (PmProgramZeroPageBase) ^ (40)
    TRAP    15
.endif
.if (PmTrapWordsBase) ^ (244)
    TRAP    15
.endif
.if (PmVectorTableBase) ^ (256)
    TRAP    15
.endif
.if (PmVectorStride) ^ (16)
    TRAP    15
.endif
.if (PmWorkerStubBase) ^ (512)
    TRAP    15
.endif
.if (PmWorkerProgramBase) ^ (4096)
    TRAP    15
.endif
.if (PmStubOsBase) ^ (512)
    TRAP    15
.endif
.if (PmStubOsEnvBase) ^ (7680)
    TRAP    15
.endif
.if (PmStubOsEnvBytes) ^ (512)
    TRAP    15
.endif
.if (PmBootPoint) ^ (8192)
    TRAP    15
.endif
.if (PmStubZpStartupMarkerOffset) ^ (0)
    TRAP    15
.endif
.if (PmStubZpRequestSeqOffset) ^ (4)
    TRAP    15
.endif
.if (PmStubZpStateOffset) ^ (8)
    TRAP    15
.endif
.if (PmStubZpExitStatusOffset) ^ (12)
    TRAP    15
.endif
.if (PmStubZpHandlerTableOffset) ^ (16)
    TRAP    15
.endif
.if (PmStubZpHeapStartOffset) ^ (20)
    TRAP    15
.endif
.if (PmStubZpFromCore0Offset) ^ (24)
    TRAP    15
.endif
.if (PmStubZpNotifyOffset) ^ (28)
    TRAP    15
.endif
.if (PmStubZpStopWantedOffset) ^ (32)
    TRAP    15
.endif
.if (PmStubZpStopRequestedOffset) ^ (36)
    TRAP    15
.endif
.if (PmStubZpBytes) ^ (40)
    TRAP    15
.endif
.if (PmStubStateIdle) ^ (0)
    TRAP    15
.endif
.if (PmStubStateLoading) ^ (1)
    TRAP    15
.endif
.if (PmStubStateRunning) ^ (2)
    TRAP    15
.endif
.if (PmStubStateWaitingForOs) ^ (3)
    TRAP    15
.endif
.if (PmStubStateStopping) ^ (4)
    TRAP    15
.endif
.if (PmImageMagic) ^ (1414676816)
    TRAP    15
.endif
.if (PmStartupMarker) ^ (1314016592)
    TRAP    15
.endif
.if (PmExitTrapBase) ^ (65280)
    TRAP    15
.endif
.if (PmExitStopped) ^ (65283)
    TRAP    15
.endif
.if (PmVectorReset) ^ (0)
    TRAP    15
.endif
.if (PmVectorOsCall) ^ (1)
    TRAP    15
.endif
.if (PmVectorNotify) ^ (2)
    TRAP    15
.endif
.if (PmVectorStop) ^ (3)
    TRAP    15
.endif
.if (PmVectorTimer) ^ (4)
    TRAP    15
.endif
.if (PmVectorPatch) ^ (4)
    TRAP    15
.endif
.if (PmVectorFirstFree) ^ (5)
    TRAP    15
.endif
.if (PmVectorLastFree) ^ (13)
    TRAP    15
.endif
.if (PmVectorMisaligned) ^ (14)
    TRAP    15
.endif
.if (PmVectorUndefined) ^ (15)
    TRAP    15
.endif
.if (PmChanConsole) ^ (0)
    TRAP    15
.endif
.if (PmChanCore0Io) ^ (1)
    TRAP    15
.endif
.if (PmChanCore0Workers) ^ (2)
    TRAP    15
.endif
.if (PmChanCore0Flash) ^ (3)
    TRAP    15
.endif
.if (PmChanWorkerOs) ^ (1)
    TRAP    15
.endif
.if (PmChanIoCore0) ^ (1)
    TRAP    15
.endif
.if (PmChanIoDevice) ^ (0)
    TRAP    15
.endif
.if (PmNotifyKindShift) ^ (0)
    TRAP    15
.endif
.if (PmNotifyKindMask) ^ (255)
    TRAP    15
.endif
.if (PmNotifySeqShift) ^ (8)
    TRAP    15
.endif
.if (PmNotifySeqMask) ^ (255)
    TRAP    15
.endif
.if (PmNotifyCallShift) ^ (16)
    TRAP    15
.endif
.if (PmNotifyCallMask) ^ (65535)
    TRAP    15
.endif
.if (PmNotifyKindRequest) ^ (1)
    TRAP    15
.endif
.if (PmNotifyKindGrant) ^ (2)
    TRAP    15
.endif
.if (PmNotifyKindReply) ^ (3)
    TRAP    15
.endif
.if (PmNotifyKindLoad) ^ (4)
    TRAP    15
.endif
.if (PmNotifyKindExited) ^ (5)
    TRAP    15
.endif
.if (PmNotifyKindDatagram) ^ (6)
    TRAP    15
.endif
.if (PmNotifyKindTick) ^ (7)
    TRAP    15
.endif
.if (PmNotifyKindPatched) ^ (8)
    TRAP    15
.endif
.if (PmMsgCallShift) ^ (0)
    TRAP    15
.endif
.if (PmMsgCallMask) ^ (65535)
    TRAP    15
.endif
.if (PmMsgCoreShift) ^ (16)
    TRAP    15
.endif
.if (PmMsgCoreMask) ^ (255)
    TRAP    15
.endif
.if (PmMsgSeqShift) ^ (24)
    TRAP    15
.endif
.if (PmMsgSeqMask) ^ (255)
    TRAP    15
.endif
.if (PmLenWordsShift) ^ (0)
    TRAP    15
.endif
.if (PmLenWordsMask) ^ (65535)
    TRAP    15
.endif
.if (PmLenMoreShift) ^ (31)
    TRAP    15
.endif
.if (PmLenMoreMask) ^ (1)
    TRAP    15
.endif
.if (PmMsgHeaderWords) ^ (2)
    TRAP    15
.endif
.if (PmReplyFixedWords) ^ (2)
    TRAP    15
.endif
.if (PmChunkWords) ^ (256)
    TRAP    15
.endif
.if (PmNetHeaderWords) ^ (3)
    TRAP    15
.endif
.if (PmCallOut) ^ (256)
    TRAP    15
.endif
.if (PmCallIn) ^ (512)
    TRAP    15
.endif
.if (PmCallExit) ^ (1)
    TRAP    15
.endif
.if (PmCallGetArgs) ^ (514)
    TRAP    15
.endif
.if (PmCallGetEnv) ^ (771)
    TRAP    15
.endif
.if (PmCallSpawn) ^ (260)
    TRAP    15
.endif
.if (PmCallConsoleWrite) ^ (264)
    TRAP    15
.endif
.if (PmCallConsoleRead) ^ (521)
    TRAP    15
.endif
.if (PmCallOpen) ^ (272)
    TRAP    15
.endif
.if (PmCallClose) ^ (17)
    TRAP    15
.endif
.if (PmCallRead) ^ (530)
    TRAP    15
.endif
.if (PmCallWrite) ^ (275)
    TRAP    15
.endif
.if (PmCallPosition) ^ (20)
    TRAP    15
.endif
.if (PmCallRelocate) ^ (21)
    TRAP    15
.endif
.if (PmCallReadEntry) ^ (534)
    TRAP    15
.endif
.if (PmCallDelete) ^ (279)
    TRAP    15
.endif
.if (PmCallRename) ^ (280)
    TRAP    15
.endif
.if (PmCallMeta) ^ (793)
    TRAP    15
.endif
.if (PmCallSetMeta) ^ (282)
    TRAP    15
.endif
.if (PmCallChangeDir) ^ (283)
    TRAP    15
.endif
.if (PmCallGetDir) ^ (540)
    TRAP    15
.endif
.if (PmCallGetTime) ^ (544)
    TRAP    15
.endif
.if (PmCallKill) ^ (33)
    TRAP    15
.endif
.if (PmCallConsoleMode) ^ (34)
    TRAP    15
.endif
.if (PmCallRun) ^ (291)
    TRAP    15
.endif
.if (PmCallWait) ^ (36)
    TRAP    15
.endif
.if (PmCallProcesses) ^ (549)
    TRAP    15
.endif
.if (PmCallForeground) ^ (38)
    TRAP    15
.endif
.if (PmCallStopClear) ^ (39)
    TRAP    15
.endif
.if (PmCallYield) ^ (40)
    TRAP    15
.endif
.if (PmCallSetEnv) ^ (297)
    TRAP    15
.endif
.if (PmCallConsole) ^ (811)
    TRAP    15
.endif
.if (PmCallEnvList) ^ (554)
    TRAP    15
.endif
.if (PmCallWindow) ^ (300)
    TRAP    15
.endif
.if (PmCallUi) ^ (301)
    TRAP    15
.endif
.if (PmCallUiEvent) ^ (558)
    TRAP    15
.endif
.if (PmCallLoad) ^ (240)
    TRAP    15
.endif
.if (PmCallSystem) ^ (559)
    TRAP    15
.endif
.if (PmCallChannel) ^ (48)
    TRAP    15
.endif
.if (PmCallWindowClose) ^ (49)
    TRAP    15
.endif
.if (PmCallReboot) ^ (50)
    TRAP    15
.endif
.if (PmCallSleep) ^ (51)
    TRAP    15
.endif
.if (PmCallLogRead) ^ (564)
    TRAP    15
.endif
.if (PmCallPipe) ^ (53)
    TRAP    15
.endif
.if (PmCallDriver) ^ (310)
    TRAP    15
.endif
.if (PmCallDebugged) ^ (823)
    TRAP    15
.endif
.if (PmCallDebug) ^ (824)
    TRAP    15
.endif
.if (PmCallFbOpen) ^ (825)
    TRAP    15
.endif
.if (PmCallFb) ^ (314)
    TRAP    15
.endif
.if (PmCallFbEvent) ^ (571)
    TRAP    15
.endif
.if (PmCallFbExtEvent) ^ (572)
    TRAP    15
.endif
.if (PmFbWait) ^ (4)
    TRAP    15
.endif
.if (PmFbFlagMore) ^ (65536)
    TRAP    15
.endif
.if (PmFbOpenMsg) ^ (96)
    TRAP    15
.endif
.if (PmFbCloseMsg) ^ (98)
    TRAP    15
.endif
.if (PmFbRectMsg) ^ (99)
    TRAP    15
.endif
.if (PmFbFillMsg) ^ (100)
    TRAP    15
.endif
.if (PmFbPaletteMsg) ^ (101)
    TRAP    15
.endif
.if (PmFbFlipMsg) ^ (102)
    TRAP    15
.endif
.if (PmFbInputMsg) ^ (103)
    TRAP    15
.endif
.if (PmFbTextMsg) ^ (104)
    TRAP    15
.endif
.if (PmFbA11yBeginMsg) ^ (105)
    TRAP    15
.endif
.if (PmFbA11yNodesMsg) ^ (106)
    TRAP    15
.endif
.if (PmFbA11yCommitMsg) ^ (107)
    TRAP    15
.endif
.if (PmFbA11yClearMsg) ^ (108)
    TRAP    15
.endif
.if (PmFbA11yAnnounceMsg) ^ (109)
    TRAP    15
.endif
.if (PmFbA11yActionMsg) ^ (110)
    TRAP    15
.endif
.if (PmFbOpenRespA11yBytes) ^ (22)
    TRAP    15
.endif
.if (PmFbFlagA11y) ^ (4)
    TRAP    15
.endif
.if (PmFbMaxWidth) ^ (1280)
    TRAP    15
.endif
.if (PmFbMaxHeight) ^ (1024)
    TRAP    15
.endif
.if (PmFbMaxChunkBytes) ^ (1000)
    TRAP    15
.endif
.if (PmFbOpenBytes) ^ (12)
    TRAP    15
.endif
.if (PmFbInputBytes) ^ (16)
    TRAP    15
.endif
.if (PmFbFormatRgb565) ^ (1)
    TRAP    15
.endif
.if (PmFbFormatRgba8888) ^ (2)
    TRAP    15
.endif
.if (PmFbFormatIndexed8) ^ (3)
    TRAP    15
.endif
.if (PmSpawnEndBits) ^ (4)
    TRAP    15
.endif
.if (PmSpawnCountShift) ^ (8)
    TRAP    15
.endif
.if (PmSpawnInShift) ^ (12)
    TRAP    15
.endif
.if (PmSpawnFirstChannel) ^ (2)
    TRAP    15
.endif
.if (PmSpawnMaxEnds) ^ (2)
    TRAP    15
.endif
.if (PmChannelKeepOut) ^ (1)
    TRAP    15
.endif
.if (PmChannelKeepIn) ^ (2)
    TRAP    15
.endif
.if (PmLogWait) ^ (1)
    TRAP    15
.endif
.if (PmReadKeys) ^ (1)
    TRAP    15
.endif
.if (PmReadTimed) ^ (128)
    TRAP    15
.endif
.if (PmReadMsShift) ^ (8)
    TRAP    15
.endif
.if (PmReadMsMost) ^ (16777215)
    TRAP    15
.endif
.if (PmRebootForce) ^ (1)
    TRAP    15
.endif
.if (PmKillForce) ^ (1)
    TRAP    15
.endif
.if (PmFgOutput) ^ (1)
    TRAP    15
.endif
.if (PmFgMute) ^ (2)
    TRAP    15
.endif
.if (PmConsoleNormal) ^ (0)
    TRAP    15
.endif
.if (PmConsoleRaw) ^ (1)
    TRAP    15
.endif
.if (PmConsoleAsk) ^ (2)
    TRAP    15
.endif
.if (PmConsoleTakeStop) ^ (3)
    TRAP    15
.endif
.if (PmConsoleGivenIn) ^ (256)
    TRAP    15
.endif
.if (PmConsoleGivenOut) ^ (512)
    TRAP    15
.endif
.if (PmConsoleGivenMessages) ^ (1024)
    TRAP    15
.endif
.if (PmRunBackground) ^ (1)
    TRAP    15
.endif
.if (PmRunWindow) ^ (2)
    TRAP    15
.endif
.if (PmRunDebugged) ^ (4)
    TRAP    15
.endif
.if (PmRunJobNew) ^ (8)
    TRAP    15
.endif
.if (PmRunJobJoin) ^ (16)
    TRAP    15
.endif
.if (PmRunWords) ^ (32)
    TRAP    15
.endif
.if (PmRunQuiet) ^ (64)
    TRAP    15
.endif
.if (PmRunInShift) ^ (8)
    TRAP    15
.endif
.if (PmRunOutShift) ^ (16)
    TRAP    15
.endif
.if (PmRunMessageShift) ^ (24)
    TRAP    15
.endif
.if (PmRunAll) ^ (128)
    TRAP    15
.endif
.if (PmUiWait) ^ (4)
    TRAP    15
.endif
.if (PmDebugOpWait) ^ (1)
    TRAP    15
.endif
.if (PmDebugOpRead) ^ (2)
    TRAP    15
.endif
.if (PmDebugOpWrite) ^ (3)
    TRAP    15
.endif
.if (PmDebugOpGo) ^ (4)
    TRAP    15
.endif
.if (PmDebugOpBreak) ^ (5)
    TRAP    15
.endif
.if (PmDebugStateEndedOffset) ^ (0)
    TRAP    15
.endif
.if (PmDebugStateWhyOffset) ^ (4)
    TRAP    15
.endif
.if (PmDebugStatePcOffset) ^ (8)
    TRAP    15
.endif
.if (PmDebugStateBytes) ^ (12)
    TRAP    15
.endif
.if (PmStubTrapExitAt) ^ (520)
    TRAP    15
.endif
.if (PmDebugPartBase) ^ (2304)
    TRAP    15
.endif
.if (PmDebugRegs) ^ (2816)
    TRAP    15
.endif
.if (PmDebugEntryAt) ^ (2880)
    TRAP    15
.endif
.if (PmDebugBuffer) ^ (2944)
    TRAP    15
.endif
.if (PmDebugDataBytes) ^ (512)
    TRAP    15
.endif
.if (PmDebugStackTop) ^ (3840)
    TRAP    15
.endif
.if (PmDebugStepAt) ^ (2308)
    TRAP    15
.endif
.if (PmDebugStop) ^ (41742)
    TRAP    15
.endif
.if (PmDebugBreaks) ^ (3)
    TRAP    15
.endif
.if (PmDebugWhyStart) ^ (0)
    TRAP    15
.endif
.if (PmDebugWhyStep) ^ (1)
    TRAP    15
.endif
.if (PmDebugCommandFault) ^ (0)
    TRAP    15
.endif
.if (PmDebugCommandGo) ^ (1)
    TRAP    15
.endif
.if (PmDebugCommandRead) ^ (2)
    TRAP    15
.endif
.if (PmDebugCommandWrite) ^ (3)
    TRAP    15
.endif
.if (PmProcFree) ^ (0)
    TRAP    15
.endif
.if (PmProcLoading) ^ (1)
    TRAP    15
.endif
.if (PmProcRunning) ^ (2)
    TRAP    15
.endif
.if (PmProcWaitingForOs) ^ (3)
    TRAP    15
.endif
.if (PmProcStopping) ^ (4)
    TRAP    15
.endif
.if (PmProcNameBytes) ^ (16)
    TRAP    15
.endif
.if (PmProcTaskBase) ^ (16)
    TRAP    15
.endif
.if (PmProcFlagForeground) ^ (1)
    TRAP    15
.endif
.if (PmProcFlagStopAsked) ^ (2)
    TRAP    15
.endif
.if (PmProcFlagOutput) ^ (4)
    TRAP    15
.endif
.if (PmProcFlagWindow) ^ (8)
    TRAP    15
.endif
.if (PmProcEntryCoreOffset) ^ (0)
    TRAP    15
.endif
.if (PmProcEntryStateOffset) ^ (4)
    TRAP    15
.endif
.if (PmProcEntryFlagsOffset) ^ (8)
    TRAP    15
.endif
.if (PmProcEntryBytes) ^ (12)
    TRAP    15
.endif
.if (PmExitReportStatusOffset) ^ (0)
    TRAP    15
.endif
.if (PmExitReportPcOffset) ^ (4)
    TRAP    15
.endif
.if (PmExitReportBytes) ^ (8)
    TRAP    15
.endif
.if (PmDriverLoad) ^ (1)
    TRAP    15
.endif
.if (PmDriverUnload) ^ (2)
    TRAP    15
.endif
.if (PmWriteMessage) ^ (1)
    TRAP    15
.endif
.if (PmRenameReplace) ^ (1)
    TRAP    15
.endif
.if (PmOpenCreate) ^ (1)
    TRAP    15
.endif
.if (PmOpenContainer) ^ (2)
    TRAP    15
.endif
.if (PmOpenTruncate) ^ (4)
    TRAP    15
.endif
.if (PmOpenAppend) ^ (8)
    TRAP    15
.endif
.if (PmEntryTypeOffset) ^ (0)
    TRAP    15
.endif
.if (PmEntrySizeOffset) ^ (4)
    TRAP    15
.endif
.if (PmEntryFlagsOffset) ^ (8)
    TRAP    15
.endif
.if (PmEntryBytes) ^ (12)
    TRAP    15
.endif
.if (PmMetaInfoSizeOffset) ^ (0)
    TRAP    15
.endif
.if (PmMetaInfoFlagsOffset) ^ (4)
    TRAP    15
.endif
.if (PmMetaInfoTypeOffset) ^ (8)
    TRAP    15
.endif
.if (PmMetaInfoModifiedOffset) ^ (12)
    TRAP    15
.endif
.if (PmMetaInfoBytes) ^ (16)
    TRAP    15
.endif
.if (PmTimeSecondsOffset) ^ (0)
    TRAP    15
.endif
.if (PmTimeMillisOffset) ^ (4)
    TRAP    15
.endif
.if (PmTimeZoneMinutesOffset) ^ (8)
    TRAP    15
.endif
.if (PmTimeBytes) ^ (12)
    TRAP    15
.endif
.if (PmSystemCoresOffset) ^ (0)
    TRAP    15
.endif
.if (PmSystemFirstWorkerOffset) ^ (4)
    TRAP    15
.endif
.if (PmSystemLastWorkerOffset) ^ (8)
    TRAP    15
.endif
.if (PmSystemTasksOffset) ^ (12)
    TRAP    15
.endif
.if (PmSystemBytes) ^ (16)
    TRAP    15
.endif
.if (PmMetaCanRead) ^ (1)
    TRAP    15
.endif
.if (PmMetaCanWrite) ^ (2)
    TRAP    15
.endif
.if (PmLoadAddressOffset) ^ (0)
    TRAP    15
.endif
.if (PmLoadSizeOffset) ^ (4)
    TRAP    15
.endif
.if (PmLoadEntryOffset) ^ (8)
    TRAP    15
.endif
.if (PmLoadBssBytesOffset) ^ (12)
    TRAP    15
.endif
.if (PmLoadStackTopOffset) ^ (16)
    TRAP    15
.endif
.if (PmLoadFlagsOffset) ^ (20)
    TRAP    15
.endif
.if (PmLoadHeaderBytes) ^ (24)
    TRAP    15
.endif
.if (PmLoadMore) ^ (1)
    TRAP    15
.endif
.if (PmErrBadCall) ^ (32)
    TRAP    15
.endif
.if (PmErrBadHandle) ^ (33)
    TRAP    15
.endif
.if (PmErrBadArgument) ^ (34)
    TRAP    15
.endif
.if (PmErrNoFreeCore) ^ (35)
    TRAP    15
.endif
.if (PmErrNoMemory) ^ (36)
    TRAP    15
.endif
.if (PmErrBadImage) ^ (37)
    TRAP    15
.endif
.if (PmErrInterrupted) ^ (38)
    TRAP    15
.endif
.if (PmErrNotRunning) ^ (39)
    TRAP    15
.endif
.if (PmErrNoChannel) ^ (40)
    TRAP    15
.endif
.if (PmErrTimedOut) ^ (41)
    TRAP    15
.endif
.if (PmErrPipeClosed) ^ (42)
    TRAP    15
.endif
.if (PmErrNoConnection) ^ (43)
    TRAP    15
.endif
.if (PmImageMagicOffset) ^ (0)
    TRAP    15
.endif
.if (PmImageEntryBranchOffset) ^ (4)
    TRAP    15
.endif
.if (PmImageFormatVersionOffset) ^ (8)
    TRAP    15
.endif
.if (PmImageKindOffset) ^ (10)
    TRAP    15
.endif
.if (PmImageCapsRequiredOffset) ^ (12)
    TRAP    15
.endif
.if (PmImageAbiVersionOffset) ^ (16)
    TRAP    15
.endif
.if (PmImageFlagsOffset) ^ (18)
    TRAP    15
.endif
.if (PmImageSizeOffset) ^ (20)
    TRAP    15
.endif
.if (PmImageBssBytesOffset) ^ (24)
    TRAP    15
.endif
.if (PmImageStackBytesOffset) ^ (28)
    TRAP    15
.endif
.if (PmImageLoadAddressOffset) ^ (32)
    TRAP    15
.endif
.if (PmImageEntryOffset) ^ (36)
    TRAP    15
.endif
.if (PmImageNameOffset) ^ (40)
    TRAP    15
.endif
.if (PmImageExportsOffset) ^ (44)
    TRAP    15
.endif
.if (PmImageImportsOffset) ^ (48)
    TRAP    15
.endif
.if (PmImageRelocsOffset) ^ (52)
    TRAP    15
.endif
.if (PmImageLibVersionMajorOffset) ^ (56)
    TRAP    15
.endif
.if (PmImageLibVersionMinorOffset) ^ (58)
    TRAP    15
.endif
.if (PmImageHeaderChecksumOffset) ^ (60)
    TRAP    15
.endif
.if (PmImageFileChecksumOffset) ^ (64)
    TRAP    15
.endif
.if (PmImageHeaderBytes) ^ (68)
    TRAP    15
.endif
.if (PmKindOs) ^ (1)
    TRAP    15
.endif
.if (PmKindProgram) ^ (2)
    TRAP    15
.endif
.if (PmKindMiniProgram) ^ (3)
    TRAP    15
.endif
.if (PmKindMonitor) ^ (4)
    TRAP    15
.endif
.if (PmKindDriver) ^ (5)
    TRAP    15
.endif
.if (PmKindLibrary) ^ (6)
    TRAP    15
.endif
.if (PmImageHasSections) ^ (1)
    TRAP    15
.endif
.if (PmSectionsCountOffset) ^ (0)
    TRAP    15
.endif
.if (PmSectionsChecksumOffset) ^ (4)
    TRAP    15
.endif
.if (PmSectionsFixedBytes) ^ (8)
    TRAP    15
.endif
.if (PmSectionKindOffset) ^ (0)
    TRAP    15
.endif
.if (PmSectionFlagsOffset) ^ (2)
    TRAP    15
.endif
.if (PmSectionAtOffset) ^ (4)
    TRAP    15
.endif
.if (PmSectionBytesOffset) ^ (8)
    TRAP    15
.endif
.if (PmSectionChecksumOffset) ^ (12)
    TRAP    15
.endif
.if (PmSectionEntryBytes) ^ (16)
    TRAP    15
.endif
.if (PmSectionKindImage) ^ (1)
    TRAP    15
.endif
.if (PmSectionKindNames) ^ (2)
    TRAP    15
.endif
.if (PmSectionKindDebug) ^ (3)
    TRAP    15
.endif
.if (PmDebugMagicOffset) ^ (0)
    TRAP    15
.endif
.if (PmDebugVersionOffset) ^ (4)
    TRAP    15
.endif
.if (PmDebugHeaderBytesOffset) ^ (6)
    TRAP    15
.endif
.if (PmDebugBaseOffset) ^ (8)
    TRAP    15
.endif
.if (PmDebugCodeBytesOffset) ^ (12)
    TRAP    15
.endif
.if (PmDebugCodeSumOffset) ^ (16)
    TRAP    15
.endif
.if (PmDebugFilesOffset) ^ (20)
    TRAP    15
.endif
.if (PmDebugFilesAtOffset) ^ (24)
    TRAP    15
.endif
.if (PmDebugFunctionsOffset) ^ (28)
    TRAP    15
.endif
.if (PmDebugFunctionsAtOffset) ^ (32)
    TRAP    15
.endif
.if (PmDebugLinesOffset) ^ (36)
    TRAP    15
.endif
.if (PmDebugLinesAtOffset) ^ (40)
    TRAP    15
.endif
.if (PmDebugTypesOffset) ^ (44)
    TRAP    15
.endif
.if (PmDebugTypesAtOffset) ^ (48)
    TRAP    15
.endif
.if (PmDebugFieldsOffset) ^ (52)
    TRAP    15
.endif
.if (PmDebugFieldsAtOffset) ^ (56)
    TRAP    15
.endif
.if (PmDebugVariablesOffset) ^ (60)
    TRAP    15
.endif
.if (PmDebugVariablesAtOffset) ^ (64)
    TRAP    15
.endif
.if (PmDebugKindsOffset) ^ (68)
    TRAP    15
.endif
.if (PmDebugKindsAtOffset) ^ (72)
    TRAP    15
.endif
.if (PmDebugBytes) ^ (76)
    TRAP    15
.endif
.if (PmDebugFunctionAtOffset) ^ (0)
    TRAP    15
.endif
.if (PmDebugFunctionBodyOffset) ^ (4)
    TRAP    15
.endif
.if (PmDebugFunctionLeaveOffset) ^ (8)
    TRAP    15
.endif
.if (PmDebugFunctionEndOffset) ^ (12)
    TRAP    15
.endif
.if (PmDebugFunctionNameOffset) ^ (16)
    TRAP    15
.endif
.if (PmDebugFunctionFileOffset) ^ (20)
    TRAP    15
.endif
.if (PmDebugFunctionFlagsOffset) ^ (22)
    TRAP    15
.endif
.if (PmDebugFunctionLineOffset) ^ (24)
    TRAP    15
.endif
.if (PmDebugFunctionBytes) ^ (28)
    TRAP    15
.endif
.if (PmDebugLineAtOffset) ^ (0)
    TRAP    15
.endif
.if (PmDebugLineFileOffset) ^ (4)
    TRAP    15
.endif
.if (PmDebugLineLineOffset) ^ (6)
    TRAP    15
.endif
.if (PmDebugLineBytes) ^ (8)
    TRAP    15
.endif
.if (PmDebugTypeKindOffset) ^ (0)
    TRAP    15
.endif
.if (PmDebugTypeOfOffset) ^ (2)
    TRAP    15
.endif
.if (PmDebugTypeBytesOffset) ^ (4)
    TRAP    15
.endif
.if (PmDebugTypeCountOffset) ^ (8)
    TRAP    15
.endif
.if (PmDebugTypeFirstOffset) ^ (12)
    TRAP    15
.endif
.if (PmDebugTypeNameOffset) ^ (16)
    TRAP    15
.endif
.if (PmDebugTypeBytes) ^ (20)
    TRAP    15
.endif
.if (PmDebugFieldValueOffset) ^ (0)
    TRAP    15
.endif
.if (PmDebugFieldTypeOffset) ^ (4)
    TRAP    15
.endif
.if (PmDebugFieldPadOffset) ^ (6)
    TRAP    15
.endif
.if (PmDebugFieldNameOffset) ^ (8)
    TRAP    15
.endif
.if (PmDebugFieldBytes) ^ (12)
    TRAP    15
.endif
.if (PmDebugVariableFromOffset) ^ (0)
    TRAP    15
.endif
.if (PmDebugVariableUntilOffset) ^ (4)
    TRAP    15
.endif
.if (PmDebugVariableAtOffset) ^ (8)
    TRAP    15
.endif
.if (PmDebugVariableTypeOffset) ^ (12)
    TRAP    15
.endif
.if (PmDebugVariablePlaceOffset) ^ (14)
    TRAP    15
.endif
.if (PmDebugVariableNameOffset) ^ (16)
    TRAP    15
.endif
.if (PmDebugVariableBytes) ^ (20)
    TRAP    15
.endif
.if (PmDebugKindOfAtOffset) ^ (0)
    TRAP    15
.endif
.if (PmDebugKindOfTypeOffset) ^ (4)
    TRAP    15
.endif
.if (PmDebugKindOfPadOffset) ^ (6)
    TRAP    15
.endif
.if (PmDebugKindOfBytes) ^ (8)
    TRAP    15
.endif
.if (PmDebugMagic) ^ (1648651600)
    TRAP    15
.endif
.if (PmDebugVersion) ^ (1)
    TRAP    15
.endif
.if (PmDebugLineAgain) ^ (32768)
    TRAP    15
.endif
.if (PmDebugLineInline) ^ (16384)
    TRAP    15
.endif
.if (PmDebugNoType) ^ (65535)
    TRAP    15
.endif
.if (PmDebugEverywhere) ^ (4294967295)
    TRAP    15
.endif
.if (PmDebugPlaceFrame) ^ (0)
    TRAP    15
.endif
.if (PmDebugPlaceProgram) ^ (1)
    TRAP    15
.endif
.if (PmDebugPlaceFixed) ^ (2)
    TRAP    15
.endif
.if (PmDebugPlaceInline) ^ (3)
    TRAP    15
.endif
.if (PmDebugHidden) ^ (32768)
    TRAP    15
.endif
.if (PmDebugKindUnsigned) ^ (1)
    TRAP    15
.endif
.if (PmDebugKindSigned) ^ (2)
    TRAP    15
.endif
.if (PmDebugKindBool) ^ (3)
    TRAP    15
.endif
.if (PmDebugKindFloat) ^ (4)
    TRAP    15
.endif
.if (PmDebugKindEnum) ^ (5)
    TRAP    15
.endif
.if (PmDebugKindString) ^ (6)
    TRAP    15
.endif
.if (PmDebugKindText) ^ (7)
    TRAP    15
.endif
.if (PmDebugKindRecord) ^ (8)
    TRAP    15
.endif
.if (PmDebugKindError) ^ (9)
    TRAP    15
.endif
.if (PmDebugKindReference) ^ (10)
    TRAP    15
.endif
.if (PmDebugKindArray) ^ (11)
    TRAP    15
.endif
.if (PmDebugKindHeap) ^ (12)
    TRAP    15
.endif
.if (PmDebugKindOpen) ^ (13)
    TRAP    15
.endif
.if (PmDebugKindInterface) ^ (14)
    TRAP    15
.endif
.if (PmDebugKindFunction) ^ (15)
    TRAP    15
.endif
.if (PmNamesCountOffset) ^ (0)
    TRAP    15
.endif
.if (PmNamesFixedBytes) ^ (4)
    TRAP    15
.endif
.if (PmNameAtOffset) ^ (0)
    TRAP    15
.endif
.if (PmNameTextOffset) ^ (4)
    TRAP    15
.endif
.if (PmNameEntryBytes) ^ (8)
    TRAP    15
.endif
.if (PmExportsCountOffset) ^ (0)
    TRAP    15
.endif
.if (PmExportsDispatcherOffset) ^ (4)
    TRAP    15
.endif
.if (PmExportsFixedBytes) ^ (8)
    TRAP    15
.endif
.if (PmImportSlotOffset) ^ (0)
    TRAP    15
.endif
.if (PmImportNameOffset) ^ (4)
    TRAP    15
.endif
.if (PmImportVersionMajorOffset) ^ (8)
    TRAP    15
.endif
.if (PmImportVersionMinorOffset) ^ (10)
    TRAP    15
.endif
.if (PmImportEntryBytes) ^ (12)
    TRAP    15
.endif
.if (PmRelocsCountOffset) ^ (0)
    TRAP    15
.endif
.if (PmRelocsFixedBytes) ^ (4)
    TRAP    15
.endif
.if (PmHostAllocZero) ^ (0)
    TRAP    15
.endif
.if (PmHostFree) ^ (1)
    TRAP    15
.endif
.if (PmHostRealloc) ^ (2)
    TRAP    15
.endif
.if (PmHostExportCount) ^ (3)
    TRAP    15
.endif
.if (PmHostVersionMajor) ^ (1)
    TRAP    15
.endif
.if (PmHostVersionMinor) ^ (0)
    TRAP    15
.endif
.if (PmLibEnd) ^ (4294967295)
    TRAP    15
.endif
.if (PmDrvDescribe) ^ (0)
    TRAP    15
.endif
.if (PmDrvOpen) ^ (1)
    TRAP    15
.endif
.if (PmDrvClose) ^ (2)
    TRAP    15
.endif
.if (PmDrvRead) ^ (3)
    TRAP    15
.endif
.if (PmDrvWrite) ^ (4)
    TRAP    15
.endif
.if (PmDrvPosition) ^ (5)
    TRAP    15
.endif
.if (PmDrvRelocate) ^ (6)
    TRAP    15
.endif
.if (PmDrvReadEntry) ^ (7)
    TRAP    15
.endif
.if (PmDrvDelete) ^ (8)
    TRAP    15
.endif
.if (PmDrvRename) ^ (9)
    TRAP    15
.endif
.if (PmDrvMetaByName) ^ (10)
    TRAP    15
.endif
.if (PmDrvMetaByHandle) ^ (11)
    TRAP    15
.endif
.if (PmDrvSetMeta) ^ (12)
    TRAP    15
.endif
.if (PmDrvSpecial) ^ (13)
    TRAP    15
.endif
.if (PmDrvUnload) ^ (14)
    TRAP    15
.endif
.if (PmDrvCount) ^ (15)
    TRAP    15
.endif
.if (PmDrvVersion) ^ (2)
    TRAP    15
.endif
.if (DeviceErrNone) ^ (0)
    TRAP    15
.endif
.if (DeviceErrExists) ^ (1)
    TRAP    15
.endif
.if (DeviceErrNotFound) ^ (2)
    TRAP    15
.endif
.if (DeviceErrContainer) ^ (3)
    TRAP    15
.endif
.if (DeviceErrReadOnly) ^ (4)
    TRAP    15
.endif
.if (DeviceErrForbidden) ^ (5)
    TRAP    15
.endif
.if (DeviceErrUnsupported) ^ (6)
    TRAP    15
.endif
.if (DeviceErrFailed) ^ (7)
    TRAP    15
.endif
.if (DeviceErrHWError) ^ (8)
    TRAP    15
.endif
.if (DeviceErrIntError) ^ (9)
    TRAP    15
.endif
.if (DeviceErrOther) ^ (10)
    TRAP    15
.endif
.if (DeviceErrInUse) ^ (11)
    TRAP    15
.endif
.if (DeviceErrNotEmpty) ^ (12)
    TRAP    15
.endif
.if (DeviceErrFull) ^ (13)
    TRAP    15
.endif
.if (DeviceEntryRegular) ^ (0)
    TRAP    15
.endif
.if (DeviceEntryContainer) ^ (1)
    TRAP    15
.endif
.if (DeviceEntryOther1) ^ (2)
    TRAP    15
.endif
.if (DeviceEntryOther2) ^ (3)
    TRAP    15
.endif
.if (DeviceEntryOther3) ^ (4)
    TRAP    15
.endif
.if (DeviceEntryOther4) ^ (5)
    TRAP    15
.endif
.if (DeviceEntryOther5) ^ (6)
    TRAP    15
.endif
.if (DeviceEntryOther6) ^ (7)
    TRAP    15
.endif
.if (DeviceEntryOther7) ^ (8)
    TRAP    15
.endif
.if (DeviceEntryOther8) ^ (9)
    TRAP    15
.endif
.if (DeviceEntryOther9) ^ (10)
    TRAP    15
.endif
.if (DeviceEntryOther10) ^ (11)
    TRAP    15
.endif
.if (PmNetBytesShift) ^ (0)
    TRAP    15
.endif
.if (PmNetBytesMask) ^ (4095)
    TRAP    15
.endif
.if (PmNetKindShift) ^ (12)
    TRAP    15
.endif
.if (PmNetKindMask) ^ (15)
    TRAP    15
.endif
.if (PmNetDestCoreShift) ^ (16)
    TRAP    15
.endif
.if (PmNetDestCoreMask) ^ (255)
    TRAP    15
.endif
.if (PmNetDestChannelShift) ^ (24)
    TRAP    15
.endif
.if (PmNetDestChannelMask) ^ (15)
    TRAP    15
.endif
.if (PmNetPortRemoteShift) ^ (0)
    TRAP    15
.endif
.if (PmNetPortRemoteMask) ^ (65535)
    TRAP    15
.endif
.if (PmNetPortLocalShift) ^ (16)
    TRAP    15
.endif
.if (PmNetPortLocalMask) ^ (65535)
    TRAP    15
.endif
.if (PmNetKindDatagram) ^ (1)
    TRAP    15
.endif
.if (PmNetKindConfig) ^ (2)
    TRAP    15
.endif
.if (PmNetKindStatus) ^ (3)
    TRAP    15
.endif
.if (PmNetConfigMyIpOffset) ^ (0)
    TRAP    15
.endif
.if (PmNetConfigNetmaskOffset) ^ (4)
    TRAP    15
.endif
.if (PmNetConfigGatewayOffset) ^ (8)
    TRAP    15
.endif
.if (PmNetConfigMacLowOffset) ^ (12)
    TRAP    15
.endif
.if (PmNetConfigMacHighOffset) ^ (16)
    TRAP    15
.endif
.if (PmNetConfigTickMsOffset) ^ (20)
    TRAP    15
.endif
.if (PmNetConfigBytes) ^ (24)
    TRAP    15
.endif
.if (PmNetStatusLinkUpOffset) ^ (0)
    TRAP    15
.endif
.if (PmNetStatusMyIpOffset) ^ (4)
    TRAP    15
.endif
.if (PmNetStatusDroppedOffset) ^ (8)
    TRAP    15
.endif
.if (PmNetStatusBytes) ^ (12)
    TRAP    15
.endif
    TRAP    0
