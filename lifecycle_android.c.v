module main

import vulpi.platform
import vulpi.runtime
import vulpi.webview

fn C._exit(status int)

// install_lifecycle_handler ends the process once Android destroys the
// activity, after Vulpi's own handling (which closes the window).
//
// Android keeps the process alive after the activity is closed. On the
// next launch, Vulpi finds no open window and runs the V `main` again in
// that same process. V's runtime is not re-entrant: the second `_vinit`
// resets the closure state without rebuilding it, and the first closure
// call then jumps to address 0 (SIGSEGV in `VulpiActivity.onCreate`).
// Exiting here makes every launch start from a fresh process. Notes are
// already on disk: every change is persisted atomically and fsynced.
//
// `_exit`, not `exit`: `exit` runs global destructors while Android's
// RenderThread is still tearing down the WebView, which crashes
// (SIGSEGV in WebViewFunctorManager::destroyFunctor).
//
// Rotation and keyboard changes do not destroy the activity: the Vulpi
// manifest declares them in `android:configChanges`.
fn install_lifecycle_handler(mut wb runtime.WebviewBackend) {
	webview.set_mobile_lifecycle_handler(fn [mut wb] (ev platform.MobileLifecycleEvent) {
		wb.on_mobile_lifecycle_event(ev)
		if platform.mobile_lifecycle_should_shutdown(ev) {
			C._exit(0)
		}
	})
}
