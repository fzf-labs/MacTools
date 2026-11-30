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
`metadataFull` includes any result-search completion. `--targeted` additionally measures
the controller's new known-ID update path while a query is active; the default probe
uses full-snapshot reconciliation so before/after measurements exercise the same API.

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
