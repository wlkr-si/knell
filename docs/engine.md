# Click engine

[The Rust library](../src/lib.rs) has no OS-specific imports or third-party dependencies. It builds as a static library and an rlib. The native host calls three functions through [the C header](../include/knell.h).

1. Register a stop shortcut and check the operating system’s input permission. Set up the target before starting the worker.
2. Call `knell_start(value, milliseconds, limit, emit)`. The value is 1–1,000 clicks per second or 1–60,000 milliseconds between clicks. A zero limit means continuous. The function returns false for invalid input, a missing callback, a second active run, or a thread creation failure.
3. Poll with `knell_poll()` on the UI thread. The Mac app polls every 40 ms. The worker stops after 1.5 seconds without a heartbeat.
4. Call `knell_stop()` before releasing the callback or its state. It wakes the worker, joins it, and returns the final count and reason. A pair already in flight can finish before it returns.

## Callback

The first callback runs immediately on a dedicated worker thread. Each callback receives a one-based click number and emits one complete down/up pair. Return 0 on success or a host-defined stop reason of 5 or higher. Failed pairs do not increment the count. The callback must return promptly and must never wait for the UI thread or re-enter the engine.

Subsequent deadlines use a monotonic clock. The worker parks between clicks. When a deadline has already passed at the end of a pair, the clock schedules the next pair one interval ahead to avoid a burst of missed clicks.

| State | Meaning |
| --- | --- |
| 0 | Idle |
| 1 | Running |
| 2 | Reached the repeat limit |
| 3 | Stopped by the host |
| 4 | UI heartbeat expired |
| 5–8 | Mac host stopped at the menu bar, over Knell, on loss of permission, or after a delivery failure |

## Native hosts

The [Mac output adapter](../macos/Output.swift) reads the pointer in Quartz coordinates, checks protected areas, builds both events before sending either, and clears modifier flags. The local test sends serialized events directly to a private AppKit receiver. Only live mode calls Core Graphics event posting.

A Windows host can link the same engine, use its own UI timer to poll, bind shortcuts with RegisterHotKey, and submit mouse pairs through SendInput. Keep coordinate conversion, permission checks, suspend handling, and input delivery in that host. Recheck effective timer resolution and actual receipt on Windows before shipping.
