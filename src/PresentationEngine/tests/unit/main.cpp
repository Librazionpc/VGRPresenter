#include "TestHarness.hpp"
#include "TestDecls.hpp"

#include "core/task_scheduler/TaskScheduler.hpp"
#include "core/threading/ThreadPool.hpp"
#include "modules/recording/RecordingEngine.hpp"

#include <QGuiApplication>
#include <QtGlobal>

#include <cstdio>
#include <filesystem>
#include <memory>
#include <cstring>

struct Suite {
    const char* phase;
    const char* name;
    void (*fn)();
};

static const Suite kSuites[] = {
    {"core", "result", TestResult},
    {"core", "pressure-latch", TestPressureLatch},
    {"core", "version", TestVersion},
    {"core", "json", TestJson},
    {"core", "logger", TestLogger},
    {"core", "config", TestConfig},
    {"core", "services", TestServices},
    {"core", "eventbus", TestEventBus},
    {"core", "threadpool", TestThreadPool},
    {"core", "job-cancel", TestJobCancellation},
    {"core", "scheduler", TestScheduler},
    {"core", "memory", TestMemory},
    {"core", "resource", TestResource},
    {"core", "platform", TestPlatform},
    {"core", "pal", TestPal},
    {"core", "palstress", TestPalPerfStress},
    {"core", "atomic-write", TestAtomicWrite},
    {"platform", "fs-contract", TestQtFilesystemContract},
    {"platform", "fs-watch", TestQtFilesystemWatch},
    {"platform", "locale-library", TestQtServicesLocaleAndLibrary},
    {"platform", "listing-spelling", TestPlatformListingSpelling},
    {"platform", "paths-parity", TestPlatformPathsParity},
    {"platform", "screens-naming", TestQtScreensNaming},
    {"platform", "frame-shared", TestPreviewFrameSharedContract},
#ifndef _WIN32
    {"platform", "frame-source-stills", TestQtFrameSourceStills},
#endif
    {"platform", "qt-recording", TestQtRecordingContainer},
    {"core", "link-source", TestLinkSource},
    {"core", "youtube", TestYouTube},
    {"core", "secret-store", TestSecretStore},
    {"core", "web-client", TestWebClient},
    {"core", "assets", TestAssets},
    {"core", "drivers", TestDrivers},
    {"core", "database", TestDatabase},
    {"core", "display", TestDisplay},
    {"core", "renderer", TestRenderer},
    {"core", "ipc", TestIpc},
    {"core", "lifecycle", TestLifecycle},
    {"core", "modules", TestModules},
    {"core", "autoplay", TestAutoplay},
    {"core", "songs", TestSongs},
    {"core", "media", TestMedia},
    {"cams", "cams", TestCamsUuid},
    {"cams", "cams", TestCamsVfs},
    {"cams", "cams", TestCamsZip},
    {"cams", "cams", TestCamsDatabase},
    {"cams", "cams", TestCamsRegistryCache},
    {"cams", "cams", TestCamsLoader},
    {"cams", "cams", TestCamsImportExport},
    {"cams", "cams", TestCamsIndexerSearch},
    {"cams", "cams", TestCamsValidator},
    {"cams", "cams", TestCamsSerializerCompressor},
    {"cams", "cams", TestCamsThumbnail},
    {"cams", "cams", TestCamsContentManager},
    {"modules", "plugins", TestPluginManager},
#if !defined(_WIN32)
    {"modules", "ipcstream", TestIpcLogStream},
#endif
    {"notify", "notify", TestNotifyQueue},
    {"notify", "notify", TestNotifyRules},
    {"notify", "notify", TestNotifyPipeline},
    {"notify", "notify", TestNotifyWebhook},
    {"project", "proj-mgr", TestProjectManager},
    {"project", "proj-undo", TestProjectUndoRedo},
    {"project", "proj-ws", TestProjectWorkspace},
    {"project", "proj-sess", TestProjectSessionSnapshot},
    {"project", "proj-pkg", TestProjectPackage},
    {"project", "proj-data", TestDataManager},
    {"styles", "style-store", TestStyleStore},
    {"styles", "style-paths", TestStylePortableImagePaths},
    {"styles", "output-store", TestOutputStore},
    {"styles", "shipped-config", TestShippedConfig},
    {"styles", "style-builder", TestStyleBuilder},
    {"styles", "scene-styles", TestSceneBuilderStyles},
    {"styles", "active-style", TestSetActiveOutputStyle},
    {"styles", "go-live-paths", TestGoLivePaths},
    {"styles", "live-step-while-swapping", TestLiveStepWhileSwapping},
    {"styles", "style-bg-image", TestStyleBackgroundImage},
    {"styles", "style-bg-pixels", TestStyleBackgroundImagePixels},
    {"styles", "blank-carrier-pixels", TestBlankCarrierCompositorPixels},
    {"styles", "media-fit-on-file", TestMediaFitOnTheFileWins},
    {"styles", "clear-carrier-paints-nothing", TestClearCarrierPaintsNothing},
    {"styles", "placed-image-block", TestPlacedImageBlock},
    {"styles", "block-scenes", TestBlockScenes},
    {"styles", "block-text-box", TestBlockTextBox},
    {"styles", "block-corner-radius", TestBlockCornerRadius},
    {"styles", "clock-and-timer-blocks", TestClockAndTimerBlocks},
    {"styles", "auto-size-vocabulary", TestAutoSizeVocabulary},
    {"styles", "placeholder-binding", TestPlaceholderBinding},
    {"styles", "placeholder-body-not-first-slot", TestPlaceholderBodyNotFirstSlot},
    {"styles", "variables-draw-on-air", TestVariablesDrawOnAir},
    {"styles", "variables-repaint-on-edit", TestVariablesRepaintOnEdit},
    {"styles", "variables-list-texts", TestVariablesListTexts},
    // History -> list variables (`bps_unit_tests history-`, or `ctest -R unit_history`).
    {"history", "history-read-runs", TestHistoryReadRuns},
    {"history", "history-list-merge", TestHistoryListMerge},
    {"history", "history-list-prune", TestHistoryListPrune},
    {"styles", "font-metrics-fit", TestFontMetricsFitParity},
    {"styles", "line-height-obeys-template", TestLineHeightObeysTheTemplate},
    {"styles", "template-style-scenes", TestTemplateStyleScenes},
    {"styles", "blank-template-blocks", TestBlankTemplateFallsBackToSlideBlocks},
    {"styles", "show-slide-keeps-own-design", TestShowSlideKeepsItsOwnDesign},
    {"styles", "transparent-background", TestTransparentBackground},
    {"styles", "frame-rule", TestFrameRule},
    {"styles", "bus-window-plane", TestBusWindowPlane},
    {"styles", "template-bus-windows", TestTemplateBusWindows},
    {"adaptive", "adaptive-hw", TestAdaptiveHardware},
    {"adaptive", "adaptive-prof", TestAdaptiveProfiler},
    {"adaptive", "adaptive-feat", TestAdaptiveFeatures},
    {"adaptive", "adaptive-qual", TestAdaptiveQuality},
    {"adaptive", "adaptive-bud", TestAdaptiveBudgets},
    {"adaptive", "adaptive-opt", TestAdaptiveOptimizer},
    {"adaptive", "adaptive-pres", TestAdaptivePressure},
    {"adaptive", "adaptive-learn", TestAdaptiveLearning},
    {"adaptive", "adaptive-rt", TestAdaptiveRuntime},
    {"rendering", "glyph-atlas-identity", TestGlyphAtlasTextureIdentity},
    {"rendering", "reading-pointer-folded-line", TestReadingPointerOnFoldedLine},
    {"rendering", "line-spacing-bands", TestLineSpacingAndLineBands},
    {"rendering", "reading-flow-draw-cost", TestReadingFlowDrawCost},
    {"rendering", "reading-flow-window-refresh", TestReadingFlowWindowRefresh},
    {"rendering", "flow-scroll-math", TestFlowScrollMath},
    {"rendering", "forced-line-breaks", TestForcedLineBreaks},
    {"rendering", "show-category-override", TestShowCategoryOverrideWins},
    {"rendering", "reading-page-keeps-pick", TestReadingPageKeepsPick},
    {"rendering", "rtypes", TestRenderTypes},
    {"rendering", "rbackends", TestRenderBackends},
    {"rendering", "rscene", TestRenderSceneGraph},
    {"rendering", "robjs", TestRenderObjects},
    {"rendering", "rtext", TestRenderText},
    {"rendering", "ranim", TestRenderAnimation},
    {"rendering", "reffects", TestRenderEffects},
    {"rendering", "rpipeline", TestRenderPipeline},
    {"rendering", "rgpu", TestRenderGpu},
    {"rendering", "routputs", TestRenderOutputs},
    {"rendering", "imgscale", TestImageScale},
    {"rendering", "swfast", TestSoftwareFastPaths},
    {"rendering", "svframes", TestSharedVideoFramesStayCorrect},
    {"rendering", "vframe", TestVideoLayerFrameRefresh},
    {"rendering", "seam", TestShapeEdgeSeams},
    {"rendering", "rengine", TestRenderEngine},
    {"rendering", "gpu-backend", TestGpuBackend},
    {"rendering", "rhi-backend", TestRhiBackend},
    {"rendering", "gpu-stage-frame", TestGpuStageFrame},
    {"rendering", "backend-preference", TestRenderBackendPreference},
    {"rendering", "rstress", TestRenderStress},
    {"rendering", "png", TestPngCodec},
    {"display", "display", TestDisplayProviders},
    {"display", "display", TestDisplayDevices},
    {"display", "display", TestDisplayOutputs},
    {"display", "display", TestDisplayScaling},
    {"display", "display", TestDisplaySelfTest},
    {"display", "display", TestDisplayRecovery},
    {"display", "display", TestDisplayNdi},
    {"presentation", "present", TestPresentationStateMachine},
    {"presentation", "present", TestPresentationNavigator},
    {"presentation", "present", TestPresentationTimeline},
    {"presentation", "present", TestPresentationEngine},
    {"presentation", "present", TestPresentationSerializer},
    {"presentation", "present", TestPresentationDocument},
    {"presentation", "present", TestLineWalkMonotonic},
    {"presentation", "present", TestLineWalkBoundaries},
    {"presentation", "present", TestLineWalkRunShift},
    {"presentation", "present", TestLineWalkEdges},
    {"presentation", "present", TestShowStructure},
    {"presentation", "present", TestTemplateFile},
    {"presentation", "vgr-mkdir", TestVgrWriteCreatesItsFolder},
    {"presentation", "present", TestShowLibrary},
    {"presentation", "present", TestShowEditor},
    {"presentation", "present", TestNextTimer},
    {"presentation", "present", TestSlideMenu},
    {"presentation", "present", TestDocumentEdit},
    {"presentation", "present", TestShowLibraryCrud},
    {"presentation", "present", TestShowLibraryDuplicates},
    {"search", "search", TestSearchIndexing},
    {"search", "index-storage-postings", TestIndexStoragePostings},
    {"search", "index-storage-saved-type", TestIndexStorageSavedType},
    {"search", "search", TestSearchRanking},
    {"search", "search", TestSearchFuzzyResolution},
    {"search", "typing-tail", TestTypingTailResolution},
    {"search", "typing-tail", TestTypingTailSearch},
    {"media", "media", TestMediaEngine},
    {"media", "media-library", TestPngEncode},
    {"media", "media-library", TestMediaLibraryFolders},
    {"media", "media-library", TestMediaLibraryNestedFolders},
    {"media", "media-library", TestMediaLibraryItemEdit},
    {"media", "media-item-fit", TestMediaLibraryItemFit},
    {"media", "media-library", TestMediaLibraryUndoDelete},
    {"media", "media-library", TestEmptyPathSafety},
    {"media", "media-library", TestThumbnailCache},
    {"media", "media-library", TestThumbnailCacheConcurrency},
    {"library", "overlay-library", TestOverlayLibrary},
        {"library", "catalog-revision", TestDesignCatalogRevision},
    {"library", "template-families", TestTemplateFamilies},
    {"library", "template-library", TestTemplateLibrary},
    {"library", "the-table-library", TestTheTableLibrary},
    {"library", "the-table-user-data", TestTheTableUserData},
    {"library", "the-table-search-index", TestTheTableSearchIndexing},
    {"library", "the-table-search-sentences", TestTheTableSearchSentences},
    {"library", "bible-search-sentences", TestBibleSearchSentences},
    {"library", "the-table-vocabulary-ranking", TestTheTableVocabularyAndRanking},
    {"library", "the-table-typing-tail", TestTheTableTypingTail},
    {"library", "the-table-citation-code", TestTheTableCitationSuffixCode},
    {"library", "the-table-mapped-text", TestTheTableMappedText},
    {"library", "the-table-cache", TestTheTableCache},
    {"library", "the-table-real-pdfs", TestTheTableRealPdfs},
    {"library", "text-list-format", TestTextListFormat},
    {"library", "block-validator", TestBlockValidator},
    {"library", "drop-rules", TestDropRules},
    {"library", "project-library", TestProjectLibrary},
    {"settings", "app-settings", TestAppSettings},
    {"settings", "app-settings-shipped", TestAppSettingsShippedBaseline},
    {"settings", "reference-pane-per-tab", TestReferencePaneSettingsArePerTab},
    {"settings", "smart-config", TestSmartConfig},
    {"settings", "data-protection", TestDataProtection},
    {"import", "import-formats", TestImportFormats},
    {"import", "song-text", TestSongText},
    {"import", "import-files", TestImportFiles},
    {"import", "zip-round-trip", TestZipRoundTrip},
    {"import", "show-from-imported", TestShowFromImported},
    {"vgr", "vgr", TestVgrFormat},
    {"scene", "scene", TestSceneComposition},
    {"bible", "bible", TestBibleResolver},
    {"bible", "bible", TestBibleProviders},
    {"bible", "bible", TestBibleEngine},
    {"bible", "bible-outline", TestBibleOutline},
    {"bible", "bible-persist", TestBiblePersistence},
    {"bible", "bible-store-cache", TestBibleStoreCache},
    {"bible", "bible-userdata-persist", TestBibleUserDataPersist},
    {"bible", "bible-mark-sidecar", TestBibleMarkWritesOnlyTheSidecar},
    {"bible", "bible-mark-timing", TestBibleMarkTiming},
    {"bible", "bible-userdata-migration", TestBibleUserDataMigration},
    {"bible", "book-fill", TestBookFill},
    {"song", "song", TestSongChords},
    {"song", "song", TestSongProviders},
    {"song", "song", TestSongEngine},
    {"flow", "flow", TestFlowModel},
    {"flow", "flow", TestFlowEngine},
    {"production", "graph", TestProductionGraph},
    {"production", "graph-two-writers", TestProductionGraphTwoWriters},
    {"production", "engine", TestProductionEngine},
    {"production", "audio-mixer", TestProductionAudioMixer},
    {"production", "audio-effects", TestProductionAudioEffects},
    {"production", "output-signals", TestProductionOutputSignalEdges},
    {"production", "display-output-audio", TestProductionDisplayOutputAudioPlays},
    {"production", "audio-dsp", TestProductionAudioDsp},
    {"production", "persistence", TestProductionPersistence},
    {"production", "routing-policy", TestProductionRoutingPolicy},
    {"production", "graph-durable", TestProductionGraphSavedToDisk},
    {"recording", "recording", TestRecordingEngine},
    {"telemetry", "telemetry", TestTelemetry},
    // The automatic stall blackout: the per-output present heartbeat and the
    // opaque black frame handed to an output whose feed stopped moving.
    {"rendering", "feed-health", TestFeedHealth},
    {"broadcast", "broadcast", TestBroadcastEngine},
    {"broadcast", "broadcast", TestBroadcastSenders},
    {"broadcast", "broadcast", TestBroadcastFeatures},
    {"broadcast", "broadcast-ndi", TestBroadcastNdiRuntime},
    {"core", "kernel", TestKernel},
    // Dispatch scope: the lock-scope guard reads source, these three prove at
    // runtime that a bus dispatch runs with the engine lock released.
    {"production", "dispatch-scope", TestProductionDispatchOutsideLock},
    {"recording", "dispatch-scope", TestRecordingDispatchOutsideLock},
    {"recording", "real-encode", TestRecordingRealEncode},
    {"core", "resource-dispatch-scope", TestResourceDispatchOutsideLock},
    {"core", "monitor-probe-race", TestMonitorProbeRace},
    {"core", "kernel-degrade", TestKernelDegrade},
};
static bool Matches(const char* phase, const char* name,
                    const std::vector<std::string>& filters) {
    if (filters.empty()) return true;
    for (const auto& f : filters) {
        if (std::string(phase).find(f) != std::string::npos) return true;
        if (std::string(name).find(f) != std::string::npos) return true;
    }
    return false;
}

// Boot the shared schedulers the suites depend on, mirroring Kernel::Boot for
// the systems that module/engine tests exercise directly.
static void BootPhaseFixture() {
    (void)TaskScheduler::Instance().Initialize();
    (void)ThreadPool::Instance().Initialize(2);
}

// Tear down and join every worker so a standalone phase never aborts at exit
// with a joinable std::thread (e.g. ThreadPool workers spawned by Resize).
static void TearDownPhaseFixture() {
    (void)ThreadPool::Instance().Shutdown();
    (void)TaskScheduler::Instance().Shutdown();
}

#ifdef _WIN32
// Windows dual-GPU laptops: ask the NVIDIA/AMD drivers for the discrete GPU. `__declspec` exists only on
// Windows compilers, so this is guarded (unguarded it broke the Linux and macOS test builds).
extern "C" {
__declspec(dllexport) unsigned long NvOptimusEnablement = 0x00000001;
__declspec(dllexport) int AmdPowerXpressRequestHighPerformance = 1;
}
#endif

int main(int argc, char** argv) {
    std::setvbuf(stdout, nullptr, _IONBF, 0);
    std::setvbuf(stderr, nullptr, _IONBF, 0);
    std::vector<std::string> filters;
    for (int i = 1; i < argc; ++i) filters.emplace_back(argv[i]);
    if (!filters.empty()) {
        std::fprintf(stderr, "running suites matching");
        for (const auto& f : filters) std::fprintf(stderr, " '%s'", f.c_str());
        std::fprintf(stderr, "\n");
    }
    // The QRhi GPU backend needs a Qt GUI application to host an OpenGL/Vulkan device (Direct3D 11 and
    // Metal do not). Opt-in, so every other suite keeps running in a bare process: BPS_TEST_GUI=1,
    // with QT_QPA_PLATFORM=offscreen on a machine that has no display.
    std::unique_ptr<QGuiApplication> guiApp;
    int guiArgc = 1;
    static char guiArg0[] = "bps_unit_tests";
    static char* guiArgv[] = {guiArg0, nullptr};
    // Recording is Qt Multimedia on every OS and the Qt media backend only answers inside a Qt application, so
    // the recording suites get one by default (BPS_TEST_GUI=0 opts out).
    if (qEnvironmentVariableIntValue("BPS_TEST_GUI") != 0 || !qEnvironmentVariableIsSet("BPS_TEST_GUI"))
        guiApp = std::make_unique<QGuiApplication>(guiArgc, guiArgv);
    size_t ran = 0;
    const char* lastPhase = "";
    const char* last = "";
    // Takes the tests start go to a scratch folder: left to the default ("recordings", wherever the
    // runner was started from) they leave empty .mp4 files that look like recordings that will not open.
    const std::filesystem::path testTakes = std::filesystem::temp_directory_path() / "vgr-unit-recordings";
    { std::error_code ec; std::filesystem::create_directories(testTakes, ec); }
    (void)bps::recording::RecordingEngine::Instance().SetDefaultDirectory(testTakes.string());
    BootPhaseFixture();
    for (const auto& s : kSuites) {
        if (!Matches(s.phase, s.name, filters)) continue;
        if (std::strcmp(s.phase, lastPhase) != 0) {
            std::fprintf(stderr, "[phase] %s\n", s.phase);
            lastPhase = s.phase;
            last = "";
        }
        if (std::strcmp(last, s.name) != 0) {
            std::fprintf(stderr, "[mark] %s\n", s.name);
            last = s.name;
        }
        bps::recording::RecordingEngine::Instance().SetSimulatedFreeBytes(kTestFreeBytes);
        (void)bps::recording::RecordingEngine::Instance().SetDefaultDirectory(testTakes.string());
        s.fn();
        ++ran;
    }
    TearDownPhaseFixture();
    std::printf("\n%d checks, %d failures\n", g_checks, g_failures);
    if (ran == 0) {
        std::fprintf(stderr, "no suites matched; available phases:");
        lastPhase = "";
        for (const auto& s : kSuites)
            if (std::strcmp(s.phase, lastPhase) != 0) {
                std::fprintf(stderr, " %s", s.phase);
                lastPhase = s.phase;
            }
        std::fprintf(stderr, "\n");
        return 2;
    }
    return g_failures == 0 ? 0 : 1;
}
