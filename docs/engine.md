# Click engine

[The Rust library](../src/lib.rs) has no OS-specific imports or third-party dependencies. It builds as a static library and an rlib. The native host calls three functions through [the C header](../include/knell.h).

1. Register a stop shortcut and check the operating system’s input permission. Set up the target before starting the worker.
2. Call `knell_start(value, milliseconds, limit, emit)`. The value is 1–10,000 clicks per second or 1–60,000 milliseconds between clicks. A zero limit means continuous. The function returns false for invalid input, a missing callback, a second active run, or a thread creation failure.
3. Poll with `knell_poll()` on the UI thread. The Mac app polls every 40 ms. The worker stops after 1.5 seconds without a heartbeat.
4. Call `knell_stop()` before releasing the callback or its state. It wakes the worker, joins it, and returns the final count and reason. A pair already in flight can finish before it returns.

## Callback

The first callback runs immediately on a dedicated worker thread. Each callback receives a one-based click number and emits one complete down/up pair. Return 0 on success or a host-defined stop reason of 5 or higher. Failed pairs do not increment the count. The callback must return promptly and must never wait for the UI thread or re-enter the engine.

Subsequent deadlines use a monotonic clock. The worker parks until the next deadline or the heartbeat expires. On Windows the final 20 milliseconds use a high-resolution sleep to avoid coarse timer rounding. A stop during that sleep waits for it to finish before joining the worker. If a pair misses the next deadline, the worker schedules from the start of that pair. Time spent delivering it counts toward the interval. The worker checks cancellation and the heartbeat before starting another pair and never replays missed clicks.

| State | Meaning |
| --- | --- |
| 0 | Idle |
| 1 | Running |
| 2 | Reached the repeat limit |
| 3 | Stopped by the host |
| 4 | UI heartbeat expired |
| 5–8 | Mac host stopped at the menu bar, over Knell, on loss of permission, or after a delivery failure |

## Native hosts

The [Mac output adapter](../macos/Output.swift) reads the pointer and checks the menu bars and Knell window before every live pair. It builds both events at that position, clears modifier flags and posts them through Core Graphics at `cgSessionEventTap`. The UI can update the protected areas while the worker is posting events. Live counts reflect completed submissions. Delivery to another app is asynchronous.

Test builds the same mouse events and checks the event types, button, sequence numbers and click states on the worker. It stores a count and the first and last timestamps. No events go to the desktop. The UI refreshes the visible count at most ten times a second during a run and reads the exact total after joining the worker. Safety polling still runs every 40 ms.

The [Windows output adapter](../windows/input.cpp) calls SendInput with a down and up pair at the current pointer. Before every live pair it checks the cursor, the window under it, the taskbar and modifier keys. It stops if Windows rejects a pair, the target is Knell, the pointer reaches the taskbar or a modifier is held. If Windows accepts only the first event, Knell attempts to release the button and stops. A successful submission counts as one pair. The receiving application can process fewer clicks.

The [Windows panel](../windows/main.cpp) polls every 32 ms. It uses RegisterHotKey for the chosen shortcut and registers Escape during a live run when available. A shortcut start waits for the keys to be released. Closing the panel, changing sessions, suspending or changing displays stops the run. The local Test path checks the selected event pair and measures its timing without calling SendInput.
