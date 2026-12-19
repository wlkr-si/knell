# Measuring Knell

**Test** measures how quickly Knell can build and validate mouse-down and mouse-up pairs. A desktop run also depends on macOS and the receiving app. Knell follows the pointer for every live pair, including at the highest setting.

## Desktop delivery

On an Apple M1 Max running macOS 27.2.1, a separate AppKit window counted 2,000 left clicks per run. At the same 1,000/s target, Knell used **74% less CPU time per received pair** on average. The speed ranges overlapped. Two runs per build are too few to establish a reliable increase in desktop throughput.

| Build and target | Pairs received per second | Knell CPU time per pair |
| --- | ---: | ---: |
| [Original](https://github.com/wlkr-si/knell/commit/132bf0e2f424602a31083dd3ac161119fa13bd5f) at 1,000/s | 489, 426 | 317, 372 µs |
| Updated at 1,000/s | 457, 512 | 88, 93 µs |
| Updated at 10,000/s | 531 | 83 µs |

Each run used the signed app, a stationary pointer and a finite count. The receiver matched presses and releases by number and checked the button and order. Rate uses the time between first and last receipt, with one fewer interval than pairs. CPU time covers Knell’s process over that span, excluding the receiver and WindowServer. Background load varied between runs.

An intermediate build using the original posting route produced 2,382 pairs at the window for 2,000 reported submissions in one trial. The cause was unresolved. That build is excluded from the table. The updated build posts to the current login session. Across the three updated runs above and a shorter 1,000-pair run, both the receiving app and its window counted 7,000 unique pairs in total, with no repeats or missing releases.

## Local processing

The old Test path serialized each event, queued it and rebuilt it on the main thread. Knell now validates each pair on the worker and retains only the count and timestamps. In seven alternating 50,000-pair runs per build, median CPU time for this work fell from **10.74 to 0.31 µs per pair**. This isolates local event handling and excludes the timer, UI and desktop delivery.

Including the Rust timer at 1,000/s, median CPU time fell from 30.42 to 11.56 µs per pair across five alternating 2,000-pair runs per build. At a 10,000/s target, three 30,000-pair runs of the updated local receiver reached a median 9,973/s.

To measure the current build on your Mac, run the following from the repository root.

```sh
./project bench
```

The command builds optimized Rust and Swift code, measures seven unpaced samples, then runs paced samples at 1,000/s and 10,000/s. It uses the same event builder and validator as Test. It never posts mouse events or changes your settings.
