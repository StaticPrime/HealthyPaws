import AppKit

// HealthyPaws Helper: the paw in the menu bar, and everything that goes on in the background. It scans, keeps the Dog
// House, updates the definitions and serves HealthyPaws' window. macOS opens it at login, from the launch agent
// HealthyPaws registers, and whenever the window connects.

// Opening a file that is only in iCloud would download it: HealthyPaws never does.
setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)

// HealthyPaws is in the Trash: the Helper goes with it, before the paw ever shows. Leaving as though all were well keeps
// launchd from opening it again.
if AppRemovalWatch.isInTrash(Bundle.main.bundleURL) { exit(0) }

let application = NSApplication.shared
let delegate = HelperDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
