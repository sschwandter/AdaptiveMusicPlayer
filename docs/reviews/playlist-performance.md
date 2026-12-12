# Playlist performance · issue #47

## Measurements

On the same Mac Studio, run the Debug `PlaylistPerformanceTests/measurePlaylistUpdates` test alone before and after the change. The baseline uses the 0.9.1 source at `28ad937` with the measurement code added. Each size uses a fresh store and one committed playlist. The first interval dispatches one title per URL. The second builds ten complete content projections, including the first cold projection. Xcode stores each timing as a test attachment.

| Tracks | Titles before (ms) | Titles after (ms) | Ten projections before (ms) | Ten projections after (ms) |
| ---: | ---: | ---: | ---: | ---: |
| 1,000 | 42.85 | 0.96 | 2.94 | 0.33 |
| 2,000 | 162.73 | 1.89 | 5.68 | 0.59 |
| 4,000 | 643.32 | 3.97 | 11.05 | 1.15 |

These single-run timings isolate the reducer and presentation code. They exclude URL creation, playlist indexing, disk I/O, metadata parsing and SwiftUI rendering. They do not predict end-to-end folder load times. Compare scaling across sizes rather than treating an absolute runtime as a pass threshold.

## Trade-offs

The playlist owns a URL set alongside its ordered tracks. Navigation shares both collections. A title lookup now uses the set, and the reducer can update the store's dictionary in place while preserving value semantics for state snapshots. This keeps incremental updates without a batching delay.

The store caches one row array. New commits and title updates invalidate it. Progress ticks reuse it. A redraw after every individual title would still rebuild the rows each time, so profile actual rendering separately if the browser remains slow during metadata reads.
