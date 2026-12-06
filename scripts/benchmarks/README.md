# Clipboard performance probes

These probes use generated text and image data. They never open the user's database,
read the system clipboard, install the app, or change settings. The panel and preview
probes time model work and decoding. The window probe also opens a native test panel
and flushes AppKit layout/display; none measures physical display latency or the global shortcut path.

Build the plugin in each configuration you want to measure:

```sh
make generate
xcodebuild -project MacTools.xcodeproj -scheme ClipboardHistoryPlugin \
  -configuration Release -derivedDataPath build/DerivedData ENABLE_TESTABILITY=YES build -quiet
bash scripts/benchmarks/clipboard.sh Release panel
bash scripts/benchmarks/clipboard.sh Release panel --targeted
bash scripts/benchmarks/clipboard.sh Release previews
bash scripts/benchmarks/clipboard.sh Release window 10000
bash scripts/benchmarks/clipboard.sh Release window 10000 --cold
```

Use the same commands with `Debug` to measure development builds. Set `DEVELOPER_DIR`
when the intended Xcode is not the system default. The preview probe needs macOS
LaunchServices image-type lookup; a restricted shell can deny that lookup even when
ImageIO itself can decode the generated PNG.

The panel probe covers 500, 5,000, and 50,000 short text clips. Fixture construction
is outside the timers. It records cold preparation, completed first-page search,
unchanged reopening, a metadata update, model publication count, selection bookkeeping,
substring search including its intentional 120 ms debounce, and retention evaluation.
`metadataFull` includes any result-search completion. `--targeted` additionally reports
synchronous and completed known-ID updates while a query is active. It checks that
the updated item rises to the top. The default probe uses full-snapshot reconciliation
so before/after measurements exercise the same API.

The preview probe creates a 2,400 × 1,800 PNG and compares ten uncached loads with
ten cache visits, including the first decode. It also reports ten already-warm visits,
decode count, and budgeted thumbnail bytes. This comparison isolates caching within
one build; it is not a frozen-old-binary image benchmark.

The window probe accepts 1–10,000 records, matching the supported history limit. It
prepares metadata before the first open, as plugin activation does after storage loads.
`--cold` instead measures opening before that preparation. Each run reports the first
native window creation followed by five reopens, with explicit layout/display flushes
and first-page readiness. This probe briefly takes focus and requires a graphical macOS
session. It uses in-memory stores and never changes the user's panel position.

For comparisons, build and preserve the original probe binaries **before** changing
the source. The plugin core is linked statically, but PluginKit remains dynamic, so
keep its matching framework as well if PluginKit changes. Run original and updated
binaries sequentially, alternate them, and repeat at least three times with other
builds/tests stopped. Report medians and the dataset/configuration, not one best run.
Do not interpret microsecond cache lookups as microsecond window rendering.

See [the August 28 comparison](../../docs/performance/clipboard-2026-08-28.md) for
measured results, remaining bottlenecks, and regression coverage.

## Clipboard word-fragment search

The probe matches two compact queries against synthetic records containing repeated
words. The first has a valid late match. The second puts a word between the last
two fragments, making the two-character final fragment insufficient. An ordinary
substring provides a control. The optimized driver links the Debug plugin core
and excludes indexing, query preparation, and the panel debounce.

| Workload | Iterations | Before → after | Matches before → after |
| --- | ---: | ---: | ---: |
| Late fragment | 1,000 | 3,083.865 → 53.598 ms | 0 → 1,000 |
| Unreachable fragment | 1,000 | 3,176.397 → 58.470 ms | 0 → 0 |
| Ordinary substring | 30,000 | 11.086 → 11.262 ms | 30,000 → 30,000 |

Timings are medians of three runs on arm64 macOS with Xcode 27.1. Build the Debug
XCTest products for each revision, then compile and run the same driver.

```sh
products="$PWD/build/DerivedDataTests/Build/Products/Debug"
xcrun swiftc -O -parse-as-library -I "$products" -F "$products" \
  scripts/benchmarks/clipboard-fragment-search.swift "$products/libClipboardHistoryPluginCore.a" \
  -framework MacToolsPluginKit -lsqlite3 -Xlinker -rpath -Xlinker "$products" \
  -o build/clipboard-fragment-search-benchmark
build/clipboard-fragment-search-benchmark
```

## Clipboard encrypted storage

The driver uses a temporary SQLite database, synthetic clipboard records, and
an in-memory fixture key. It times encrypted inserts, a single transaction that
updates metadata for every record, and individual metadata saves. The driver
reopens the database through the store and checks that every update persisted.

| Workload | Operations | Before → after |
| --- | ---: | ---: |
| Initial insert | 5,000 | 117.204 → 112.191 ms |
| Metadata batch | 5,000 | 99.272 → 93.400 ms |
| Individual metadata saves | 100 | 51.139 → 33.494 ms |

Timings are medians of five runs on arm64 macOS with Xcode 27.1. Build the Debug
XCTest products for each revision, then compile and run the same driver.

```sh
products="$PWD/build/DerivedDataTests/Build/Products/Debug"
xcrun swiftc -O -swift-version 6 -parse-as-library -I "$products" -F "$products" \
  scripts/benchmarks/clipboard-storage.swift "$products/libClipboardHistoryPluginCore.a" \
  -framework MacToolsPluginKit -lsqlite3 -Xlinker -rpath -Xlinker "$products" \
  -o build/clipboard-storage-benchmark
build/clipboard-storage-benchmark
```

## Action shortcut assignment lookup

The probe resolves every action reference and one missing reference through the
production store after persisting synthetic assignments. It takes no UI or
shortcut registration timings. The `--user-defaults` option uses a disposable
real preferences suite. The default uses an in-memory defaults stub.

| Stored assignments | Lookups | UserDefaults before → after | Memory before → after |
| --- | ---: | ---: | ---: |
| 32 | 132 | 16.357 → 0.093 ms | 18.893 → 0.050 ms |
| 256 | 1,028 | 1,044.758 → 0.739 ms | 1,023.586 → 0.383 ms |
| 512 | 2,052 | 3,871.766 → 1.448 ms | 3,860.922 → 0.768 ms |

The table reports medians of three process medians on arm64 macOS with Xcode
27.1. Build the Debug XCTest host for each revision before compiling the driver.
It reads the durable preference value on every lookup so external changes take
effect immediately.

```sh
products="$PWD/build/DerivedDataTests/Build/Products/Debug"
app="$products/MacTools Dev.app/Contents"
xcrun swiftc -O -parse-as-library -I "$products" -F "$products" -F "$app/Frameworks" \
  -I "$PWD/Sources/Core/MultitouchSupport" scripts/benchmarks/action-shortcut-lookup.swift \
  "$app/MacOS/MacTools Dev.debug.dylib" -framework MacToolsPluginKit \
  -Xlinker -rpath -Xlinker "$app/MacOS" -Xlinker -rpath -Xlinker "$app/Frameworks" \
  -o build/action-shortcut-lookup-benchmark
build/action-shortcut-lookup-benchmark --user-defaults
```

## MacTools runtime profiling

The Debug host probe runs the production projection code with 0, 10, 30, and 66
synthetic plugins. It uses a disposable preferences suite, calls no native
plugin code, and keeps windows closed. It reports full refresh, a general
plugin change, and a panel-only change with the same debounce setting.

```sh
make test TEST_FILTER=PluginHostComponentSupportTests
bash scripts/benchmarks/plugin-host.sh
```

These are model update timings within one build. The probe sets the debounce to
zero and observes the committed snapshots. It does not time AppKit drawing,
dynamic loading, or the production debounce.

One arm64 Debug run with 30 measured updates per path yielded these times in
milliseconds.

| Synthetic plugins | General update median / P95 | Panel-only median / P95 |
| ---: | ---: | ---: |
| 10 | 0.865 / 0.945 | 0.130 / 0.143 |
| 30 | 2.041 / 2.217 | 0.313 / 0.347 |
| 66 | 4.251 / 4.331 | 0.815 / 0.855 |

The same probe measures visibility delivery when opening and closing panels
with 66, 256, or 512 rows. It calls the production coordinator with synthetic
callbacks and leaves AppKit rendering outside the timed work. On arm64 macOS
with Xcode 27.1, the comparison with the previous Debug host yielded these
medians in milliseconds. Each result is the median of three process medians.

| Synthetic workload | Before | After |
| --- | ---: | ---: |
| Open, 66 rows | 6.044 | 0.219 |
| Close, 66 rows | 5.864 | 0.182 |
| Open, 256 rows | 120.311 | 0.963 |
| Close, 256 rows | 120.434 | 0.813 |
| Open, 512 rows | 509.218 | 1.966 |
| Close, 512 rows | 497.175 | 1.632 |
| Panel-only refresh, 66 plugins | 0.855 | 0.380 |

Use a signed Release host and matching plugin packages on the same Mac with a
dedicated test account. Keep the macOS build, power source, displays, permissions,
plugin versions, enabled features, and fixture data fixed between builds.
Record the default starter pack and a larger pack separately. Use 0, 10, 30, and
all compatible plugins for scaling runs.

1. Record process launch with Instruments' **App Launch** template. Use Points
   of Interest to identify `Runtime to menu bar`, `Installed plugin inventory`,
   and `Plugin bootstrap`. The first interval ends after the status item is
   configured in AppKit. Record process launch and readiness separately.
2. Use **Time Profiler** with Points of Interest for the first dashboard open,
   repeated panel opens, settings navigation, and a telemetry refresh. Compare
   `Panel presentation` and `Panel shown` with `Host projections` and
   `Panel projections`. Each `Plugin load` identifies the package. Its nested
   `Plugin trust` and `Plugin activation` intervals identify where time goes.
   Open Power Status and System Data to collect their `Power status sample` and
   `System data scan` intervals.
3. Leave all MacTools windows closed for five minutes after startup settles.
   Record average process CPU, wakeups per second, and physical memory footprint
   with the same configuration. For memory growth, open and close the dashboard,
   Clipboard, and Storage Explorer repeatedly and compare the settled footprint.

Run both builds under the same recording configuration. Report medians and P95
with sample counts. Collect 20 or more runs for percentile comparisons and
keep first launch after upgrade separate from ordinary cold launches. Track
menu-bar readiness and usable plugin actions separately to expose any work moved
from launch to first use.

## Storage Explorer space map

The probe builds in-memory snapshots with 50,000 files at the scan root and in a
folder 24 levels down. It measures hierarchy construction and full list-and-map
preparation separately, with an empty review basket and with one selected file.
It reports the median of nine measured iterations per case after a warm-up.
The timed operations exclude filesystem scanning, controller debounce, and
AppKit rendering.

On arm64 macOS with Xcode 27.1 and `swiftc -O`, the comparison against
`c5002939` yielded the following medians in milliseconds. Each result is the
median of three process medians.

| Folder depth | Selected files | Hierarchy before → after | List and map before → after |
| ---: | ---: | ---: | ---: |
| 0 | 0 | 134.8 → 8.6 | 186.2 → 56.4 |
| 0 | 1 | 152.0 → 17.6 | 207.3 → 67.5 |
| 24 | 0 | 665.8 → 17.5 | 745.1 → 80.7 |
| 24 | 1 | 784.6 → 33.3 | 860.0 → 94.2 |

After building the XCTest host, compile the probe against the desired checkout's
sources. To compare revisions, build two binaries using the same framework and
alternate their runs with other builds and tests stopped.

```sh
products="$PWD/build/DerivedDataTests/Build/Products/Debug"
sources="Plugins/StorageExplorer/Sources"
xcrun swiftc -O -swift-version 6 -F "$products" \
  -Xlinker -rpath -Xlinker "$products" \
  "$sources/StorageExplorerModels.swift" "$sources/StorageExplorerSnapshot.swift" \
  "$sources/StorageExplorerHierarchyLayout.swift" "$sources/StorageExplorerPresentation.swift" \
  scripts/benchmarks/storage-explorer-hierarchy.swift -o build/storage-explorer-hierarchy
build/storage-explorer-hierarchy
```

## Storage Explorer review basket

The in-memory fixture times adding 100, 1,000, or 5,000 files in one drop and
checking the review state of one child per selected directory. The probe checks
the resulting basket and review states. It leaves scanning, dragging, map
rendering, and Trash operations outside the timed work. Each process reports the
median of five measurements after a warm-up.

On arm64 macOS with Xcode 27.1 and `swiftc -O`, the comparison against
`c5002939` yielded the following medians in milliseconds. Each result is the
median of three process medians.

| Paths | Drop before → after | Review state before → after |
| ---: | ---: | ---: |
| 100 | 3.331 → 1.261 | 0.467 → 0.151 |
| 1,000 | 89.930 → 12.889 | 32.221 → 1.476 |
| 5,000 | 1,782.768 → 65.799 | 786.543 → 7.667 |

Use the XCTest host products and the following optimized build. To reproduce
the comparison, compile the same probe with `-D BASELINE` and point `sources`
at the original checkout. That flag runs the old drop handler against the
original controller.

```sh
products="$PWD/build/DerivedDataTests/Build/Products/Debug"
sources="Plugins/StorageExplorer/Sources"
xcrun swiftc -O -swift-version 6 -target "$(uname -m)-apple-macosx14.0" \
  -I "$products" -F "$products" -L "$products" -lMacToolsFileSystem \
  -Xlinker -rpath -Xlinker "$products" \
  "$sources/StorageExplorerController.swift" "$sources/StorageExplorerModels.swift" \
  "$sources/StorageExplorerSnapshot.swift" "$sources/StorageExplorerSnapshotCache.swift" \
  "$sources/StorageExplorerHierarchyLayout.swift" "$sources/StorageExplorerPresentation.swift" \
  "$sources/StorageExplorerScanner.swift" "$sources/StorageExplorerSafetyPolicy.swift" \
  scripts/benchmarks/storage-explorer-review.swift -o build/storage-explorer-review
build/storage-explorer-review
```

## Screenshot overlay

The probe measures construction and preparation of the native overlay and a
200-event crop move. It uses an in-memory image and an unshown test window. It
does not capture the desktop, display a panel, or export a screenshot. The
compiler optimizes the driver and links the Debug Screenshot plugin. Run each
revision three times with the same AppKit and Xcode versions.

| Workload | Before | After |
| --- | ---: | ---: |
| Overlay setup | 66.854 ms | 27.521 ms |
| 200 crop drag events | 595.477 ms | 1.504 ms |

After building the XCTest host for the desired revision, run the probe from
the repository root.

```sh
products="$PWD/build/DerivedDataTests/Build/Products/Debug"
xcrun swiftc -O -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macosx14.0" \
  -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$products" \
  scripts/benchmarks/screenshot-overlay.swift "$products/libScreenshotPluginCore.a" \
  -framework MacToolsPluginKit -framework ScreenCaptureKit -framework Vision \
  -framework CoreImage -framework UniformTypeIdentifiers -framework QuartzCore \
  -framework VideoToolbox -o build/screenshot-overlay-benchmark
build/screenshot-overlay-benchmark
```

## Capture magnifier pixel sampling

The probe samples a generated 2,560 × 1,440 sRGB bitmap through the screenshot
magnifier. It measures color sampling without rendering the magnifier or taking
a real screenshot. Each workload makes 50,000 requests. The moving points avoid
pixel boundaries so their checksums can be compared across revisions.

| Workload | Before → after | Pixel checksum |
| --- | ---: | ---: |
| Repeated pixel | 145.906 → 3.216 ms | 8,200,000 |
| Moving pointer | 147.252 → 150.858 ms | 6,032,400 |

Results are medians of three runs on arm64 macOS with Xcode 27.1. The separate
boundary sample returns red 0 from the expected row. The previous version
returned red 1 from the next row.

Build the Debug XCTest products, then compile and run the probe. For the old
magnifier initializer, pass `-D LEGACY_CAPTURE_MAGNIFIER` to the same command
against that revision's products.

```sh
products="$PWD/build/DerivedDataTests/Build/Products/Debug"
xcrun swiftc -O -swift-version 6 -parse-as-library -I "$products" -F "$products" \
  scripts/benchmarks/capture-magnifier.swift "$products/libScreenshotPluginCore.a" \
  -framework MacToolsPluginKit -framework ScreenCaptureKit -framework Vision -framework CoreImage \
  -framework UniformTypeIdentifiers -framework QuartzCore -framework VideoToolbox \
  -Xlinker -rpath -Xlinker "$products" -o build/capture-magnifier-benchmark
build/capture-magnifier-benchmark
```

## Window snap geometry

The probe measures drag geometry for 500,000 window-frame samples on a synthetic
display with a negative origin. One workload repeats the same frame. The other
moves the window inside the snap thresholds. Both report a final-frame checksum
without opening native windows or measuring the AppKit drag loop.

| Workload | Before → after | Final-frame checksum |
| --- | ---: | ---: |
| Repeated sample | 153.841 → 22.635 ms | -327,500,000 |
| Moving frame | 152.945 → 137.093 ms | -327,500,000 |

Timings are medians of five runs on arm64 macOS with Xcode 27.1. Build the Debug
XCTest products first. To compile against products from before the shared drag
state, add `-D LEGACY_WINDOW_SNAP` to the same driver command.

```sh
products="$PWD/build/DerivedDataTests/Build/Products/Debug"
xcrun swiftc -O -parse-as-library -F "$products" scripts/benchmarks/window-snap-drag.swift \
  -framework MacToolsPluginKit -Xlinker -rpath -Xlinker "$products" -o build/window-snap-benchmark
build/window-snap-benchmark
```

## Display DDC service matching

The probe matches one display against synthetic candidates. It reads macOS
metadata for the current main display and checks the selected service in each
iteration. It does not discover or invoke hardware DDC services. On arm64 macOS
with Xcode 27.1, the comparison against `c5002939` yielded these medians. Each
result is the median of three process medians from the Debug plugin core with
an optimized driver.

| Candidate services | Before | After |
| --- | ---: | ---: |
| 1 | 0.2330 ms | 0.0985 ms |
| 4 | 0.9288 ms | 0.0893 ms |
| 16 | 6.5619 ms | 0.1198 ms |
| 64 | 24.0948 ms | 0.2423 ms |

Build the XCTest host for each revision. Use the same driver with each
revision's `DisplayVolumePlugin` module and `libDisplayVolumePluginCore.a`.

```sh
products="$PWD/build/DerivedDataTests/Build/Products/Debug"
xcrun swiftc -O -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macosx14.0" \
  -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$products" \
  scripts/benchmarks/display-ddc-matching.swift "$products/libDisplayVolumePluginCore.a" \
  -framework MacToolsPluginKit -framework IOKit -o build/display-ddc-matching-benchmark
build/display-ddc-matching-benchmark
```

## Hardware sampling

These probes read AppleSMC temperature registers and the IOReport CPU energy
counter. They never set fan speeds or start a privileged helper. Run only with
the necessary hardware and a readable counter. On arm64 macOS with Xcode 27.1,
the median of three process medians was as follows versus `c5002939`.

| Workload | Before | After |
| --- | ---: | ---: |
| CPU energy sample, one reported CPU channel | 1.1844 ms | 0.6691 ms |
| Warm sample, 64 readable temperature keys | 11.9926 ms | 12.0009 ms |

The temperature probe times valid keys, where both readers query current key
metadata and payload. CPU sampling selects only the CPU energy channels when
creating its IOReport subscription.

Build the temperature probe with the matching source for each version. In the
baseline checkout use `-D BASELINE` and `Plugins/PowerStatus/Sources/PowerStatusSMCReader.swift`
in place of the shared reader. Run the CPU energy probe with each revision's
XCTest host products, using the same driver.

```sh
xcrun swiftc -O -swift-version 6 -parse-as-library \
  scripts/benchmarks/apple-smc-reads.swift Sources/PluginSupport/AppleSMC/AppleSMCReader.swift \
  -framework IOKit -o build/apple-smc-reads-benchmark
build/apple-smc-reads-benchmark
products="$PWD/build/DerivedDataTests/Build/Products/Debug"
xcrun swiftc -O -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macosx14.0" \
  -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$products" \
  scripts/benchmarks/ioreport-cpu-sampling.swift "$products/libSystemStatusPluginCore.a" \
  -framework MacToolsPluginKit -framework IOKit -framework SystemConfiguration \
  -o build/ioreport-cpu-sampling-benchmark
build/ioreport-cpu-sampling-benchmark
```

## Launcher ranking

The probe drives `LauncherModel` with a disposable preference suite and
synthetic settings rows. It measures synchronous model work without opening a
panel, contacting content-matching plugins, or reading the clipboard. The paste
workload uses 38,912 UTF-8 bytes plus a one-digit suffix that changes between
queries. The driver is optimized and links the Debug app host.

These are medians of three process medians against `c5002939`, measured on arm64
macOS with Xcode 27.1. The 150-row fixture runs first in each process, so its
first-open timing includes initial process setup work.

| Workload | 150 rows before → after | 750 rows before → after |
| --- | ---: | ---: |
| First model open | 36.845 → 4.117 ms | 27.574 → 1.870 ms |
| Short queries | 0.855 → 0.435 ms | 4.264 → 2.083 ms |
| Long paste | 462.732 → 3.569 ms | 2,301.342 → 5.669 ms |
| Return to the empty home | 1.782 → 0.070 ms | 11.186 → 0.286 ms |

Build the Debug XCTest host for each revision before compiling the same driver.

```sh
products="$PWD/build/DerivedDataTests/Build/Products/Debug"
app="$products/MacTools Dev.app/Contents"
xcrun swiftc -O -parse-as-library -I "$products" -F "$products" -F "$app/Frameworks" \
  -I "$PWD/Sources/Core/MultitouchSupport" scripts/benchmarks/launcher-ranking.swift \
  "$app/MacOS/MacTools Dev.debug.dylib" -framework MacToolsPluginKit \
  -Xlinker -rpath -Xlinker "$app/MacOS" -Xlinker -rpath -Xlinker "$app/Frameworks" \
  -o build/launcher-ranking-benchmark
build/launcher-ranking-benchmark
```

## Disk Clean path review

The probe measures the production protected-path check, candidate assembler, and
whitelist with synthetic sibling paths and reserved roots. The assembler uses a
filesystem stub that fails on any access. The whitelist paths miss every rule.
The driver is optimized and links the Debug plugin core. Results are medians of
three process medians measured against `c5002939` on arm64 macOS with Xcode 27.1.

| Workload | 500 entries before → after | 5,000 entries before → after |
| --- | ---: | ---: |
| All entries selected | 18.293 → 1.524 ms | 1,673.310 → 14.764 ms |
| Candidate assembly | 8.206 → 2.652 ms | 662.081 → 25.573 ms |
| One entry selected | 0.037 → 0.039 ms | 0.374 → 0.379 ms |
| Whitelist review | 71.309 → 41.976 ms | 705.912 → 424.788 ms |

Build the Debug XCTest products for each revision before compiling the same
driver.

```sh
products="$PWD/build/DerivedDataTests/Build/Products/Debug"
xcrun swiftc -O -swift-version 6 -parse-as-library -I "$products" -F "$products" \
  -I "$PWD/Plugins/DiskClean/Sources" scripts/benchmarks/disk-clean-path-review.swift \
  "$products/libDiskCleanPluginCore.a" "$products/libMacToolsFileSystem.a" \
  -framework MacToolsPluginKit -framework IOKit -framework Security \
  -Xlinker -rpath -Xlinker "$products" -o build/disk-clean-path-review-benchmark
build/disk-clean-path-review-benchmark
```
