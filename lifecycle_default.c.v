module main

import vulpi.runtime

// install_lifecycle_handler is a no-op outside Android: desktop windows
// end the process themselves when the last one closes.
fn install_lifecycle_handler(mut _wb runtime.WebviewBackend) {}
