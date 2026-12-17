//! Minimal std sample for armv5te-unknown-wince.
//! Writes the result to \Storage Card\RESULT-HELLO-STD.TXT (QEMU /
//! real device) and prints it. No generated SDK needed.
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::Instant;

fn main() {
    let started = Instant::now();
    let sum: u64 = (1..=100u64).filter(|n| n % 2 == 0).map(|n| n * n).sum();
    let mut map = HashMap::new();
    for i in 0..100u64 {
        map.insert(i, i * i);
    }
    let counter = Arc::new(Mutex::new(0u64));
    let handles: Vec<_> = (0..4)
        .map(|_| {
            let c = Arc::clone(&counter);
            std::thread::spawn(move || {
                for _ in 0..250 {
                    *c.lock().unwrap() += 1;
                }
            })
        })
        .collect();
    for h in handles {
        h.join().unwrap();
    }
    let caught = std::panic::catch_unwind(|| panic!("hello-std-panic-42"))
        .err()
        .and_then(|e| e.downcast_ref::<&str>().map(|s| s.to_string()));
    let ok = sum == 171_700
        && map.get(&9) == Some(&81)
        && *counter.lock().unwrap() == 1000
        && caught.as_deref() == Some("hello-std-panic-42");
    let line = format!(
        "hello-std sum={sum} map9={:?} counter={} caught={caught:?} \
         elapsed={:?} args={:?}\npass={}\n",
        map.get(&9),
        counter.lock().unwrap(),
        started.elapsed(),
        std::env::args().collect::<Vec<_>>(),
        if ok { 1 } else { 0 },
    );
    print!("{line}");
    let _ = std::fs::write("\\Storage Card\\RESULT-HELLO-STD.TXT", &line);
    if !ok {
        std::process::exit(1);
    }
}
