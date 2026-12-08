# Vendored crates

Unmodified crates.io sources plus a minimal fix, wired in through
`[patch.crates-io]` in the root `Cargo.toml`. The first commit that adds a
crate here is the pristine published source, so `git log -p` on the directory
shows the fix alone.

## tao 0.35.3

One line in `src/platform_impl/ios/view.rs`,
`configuration_for_connecting_scene_session`: return the `UISceneConfiguration`
with `Retained::autorelease_return(config)` instead of
`Retained::as_ptr(&config)`. The old code dropped the `Retained` before UIKit
read the pointer. In a debug build the object survived in the autorelease
pool; in a release build (fat LTO, `objc_retainAutoreleasedReturnValue`
skipping the pool) it was freed, and the app crashed at launch with
`EXC_BAD_ACCESS` in `objc_retain` under
`-[UIApplication _connectUISceneFromFBSScene:transitionContext:]`.

tao takes this path only when Info.plist sets
`UIApplicationSupportsMultipleScenes`, which
`apps/desktop/src-tauri/xcode-scripts/adopt-scene-lifecycle.sh` adds when
building with the iOS 27 SDK or newer. Builds made with SDK 26 (TestFlight
today) never call it.

Upstream fixed the same line in tao 0.36.0, with `Retained::autorelease_ptr`
(equivalent; `autorelease_return` is the variant made for a method's return
value and is the one verified on the iOS 27.2 simulator).
Tauri 2.11 pins `tao ^0.35`; delete this directory and the patch entry when
Kore moves to Tauri 2.12 or newer (tao 0.37+).
