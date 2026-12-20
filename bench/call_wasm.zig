//! The Wasm side of the call benchmark (bench/call_bench.zig): a formula
//! computed inside, one that calls a host function, a loop of host calls,
//! and one that hands its result to a rendezvous through the host.

extern "bench" fn host(x: f64) f64;
extern "bench" fn deliver(slot: u32, v: f64) void;

/// y = 2x + 1, no host call.
export fn pure(x: f64) f64 {
    return 2 * x + 1;
}

/// The host's transform of x.
export fn through(x: f64) f64 {
    return host(x);
}

/// n host calls in a row; their sum.
export fn many(n: u32, x: f64) f64 {
    var s: f64 = 0;
    var i: u32 = 0;
    while (i < n) : (i += 1) s += host(x + @as(f64, @floatFromInt(i)));
    return s;
}

/// The host's transform of x, given back through a rendezvous slot.
export fn answer(slot: u32, x: f64) void {
    deliver(slot, host(x));
}
