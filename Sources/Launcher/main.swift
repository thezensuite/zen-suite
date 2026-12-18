#if !DYNAMIC_HOST
import ZenSuiteModule
#endif

MainActor.assumeIsolated { SuiteApp.run() }
