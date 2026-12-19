use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

const RUNNING: u32 = 1;
const COMPLETE: u32 = 2;
const STOPPED: u32 = 3;
const STALLED: u32 = 4;
const LEASE_MS: u64 = 1500;

type Emit = extern "C" fn(u64) -> u32;

#[derive(Clone, Copy)]
struct Plan {
    period: Duration,
    limit: u64,
}

impl Plan {
    fn new(value: u32, milliseconds: bool, limit: u64) -> Option<Self> {
        let period = match (milliseconds, value) {
            (false, 1..=10_000) => Duration::from_secs_f64(1.0 / f64::from(value)),
            (true, 1..=60_000) => Duration::from_millis(u64::from(value)),
            _ => return None,
        };
        Some(Self { period, limit })
    }
}

#[repr(C)]
#[derive(Default)]
pub struct Progress {
    pub clicks: u64,
    pub state: u32,
}

struct Run {
    epoch: Instant,
    last_poll: AtomicU64,
    clicks: AtomicU64,
    state: AtomicU32,
    cancelled: AtomicBool,
}

impl Run {
    fn new() -> Self {
        Self {
            epoch: Instant::now(),
            last_poll: AtomicU64::new(0),
            clicks: AtomicU64::new(0),
            state: AtomicU32::new(RUNNING),
            cancelled: AtomicBool::new(false),
        }
    }

    fn elapsed_ms(&self, now: Instant) -> u64 {
        now.duration_since(self.epoch).as_millis() as u64
    }

    fn progress(&self) -> Progress {
        self.last_poll
            .store(self.elapsed_ms(Instant::now()), Ordering::Release);
        let state = self.state.load(Ordering::Acquire);
        Progress {
            clicks: self.clicks.load(Ordering::Relaxed),
            state,
        }
    }

    fn drive(&self, plan: Plan, emit: Emit) -> u32 {
        let mut next = Instant::now();
        let mut clicks = 0;
        loop {
            if self.cancelled.load(Ordering::Acquire) {
                return STOPPED;
            }
            let last_poll = self.last_poll.load(Ordering::Acquire);
            let now = Instant::now();
            let silence = self.elapsed_ms(now).saturating_sub(last_poll);
            if silence >= LEASE_MS {
                return STALLED;
            }
            if now < next {
                let remaining = Duration::from_millis(LEASE_MS - silence);
                let delay = (next - now).min(remaining);
                if cfg!(windows) {
                    let margin = Duration::from_millis(20);
                    if delay <= margin {
                        thread::sleep(delay);
                    } else {
                        thread::park_timeout(delay - margin);
                    }
                } else {
                    thread::park_timeout(delay);
                }
                continue;
            }
            match emit(clicks + 1) {
                0 => {}
                reason => return reason,
            }
            clicks += 1;
            self.clicks.store(clicks, Ordering::Relaxed);
            if clicks == plan.limit {
                return COMPLETE;
            }
            next += plan.period;
            if next <= Instant::now() {
                next = now + plan.period;
            }
        }
    }
}

struct Worker {
    run: Arc<Run>,
    thread: JoinHandle<()>,
}

impl Worker {
    fn stop(self) -> Progress {
        self.run.cancelled.store(true, Ordering::Release);
        self.thread.thread().unpark();
        let _ = self.thread.join();
        self.run.progress()
    }
}

static WORKER: Mutex<Option<Worker>> = Mutex::new(None);

#[unsafe(no_mangle)]
pub extern "C" fn knell_start(
    value: u32,
    milliseconds: bool,
    limit: u64,
    emit: Option<Emit>,
) -> bool {
    let (Some(plan), Some(emit)) = (Plan::new(value, milliseconds, limit), emit) else {
        return false;
    };
    let mut slot = WORKER.lock().unwrap();
    if let Some(worker) = slot.as_ref()
        && worker.run.state.load(Ordering::Acquire) == RUNNING
    {
        return false;
    }
    if let Some(previous) = slot.take() {
        previous.stop();
    }
    let run = Arc::new(Run::new());
    let driver = Arc::clone(&run);
    let Ok(thread) = thread::Builder::new()
        .name("knell.clock".to_owned())
        .spawn(move || {
            let reason = driver.drive(plan, emit);
            driver.state.store(reason, Ordering::Release);
        })
    else {
        return false;
    };
    *slot = Some(Worker { run, thread });
    true
}

#[unsafe(no_mangle)]
pub extern "C" fn knell_poll() -> Progress {
    WORKER
        .lock()
        .unwrap()
        .as_ref()
        .map(|worker| worker.run.progress())
        .unwrap_or_default()
}

#[unsafe(no_mangle)]
pub extern "C" fn knell_stop() -> Progress {
    WORKER
        .lock()
        .unwrap()
        .take()
        .map(Worker::stop)
        .unwrap_or_default()
}
