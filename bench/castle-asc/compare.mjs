// Castle against asc: the same AssemblyScript compiled by both. The same
// problems must be found, at the same places; the modules must give the same
// values for the same calls, and leave the same in what they export.
//
//   zig build castle-asc -- <a built assemblyscript package> [programs] [seed]
//
// The cases of cases.txt, then so many random programs (100). About 1 s a
// program on each processor, nearly all of it asc's.

import { execFileSync, spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { random } from "./random.mjs";

const [castle, asc, count = "100", seed = "1", share] = process.argv.slice(2);
const workers = os.availableParallelism();

if (share === undefined) {
  let same = 0, bad = 0, unsupported = 0;
  await Promise.all(Array.from({ length: workers }, (_, i) => new Promise((done) => {
    const p = spawn(process.execPath, [process.argv[1], castle, asc, count, seed, String(i)], { stdio: ["ignore", "pipe", "inherit"] });
    let text = "";
    p.stdout.on("data", (d) => (text += d));
    p.on("close", () => {
      const lines = text.trimEnd().split("\n");
      const [s, b, u] = (/^\d+ \d+ \d+$/.test(lines.at(-1)) ? lines.pop() : "0 1 0").split(" ").map(Number);
      same += s, bad += b, unsupported += u;
      if (lines.length) console.log(lines.join("\n"));
      done();
    });
  })));
  console.log(`${same} the same, ${bad} different, ${unsupported} not implemented by Castle yet`);
  process.exit(bad ? 1 : 0);
}

// Where Castle differs on purpose: its reason stands in the README.
const known = [
  /return i32; }$/, // one problem, not two
  /x & -2/, // asc's mask bug
  /i32<f32>/, // the type's internal name
  /^type T = U; type U = T/, // another problem
  /return 18446744073709551615; }\nexport function h/, // asc: -1
  /b: i32 = a \+ 1.*<i32>f\(a\);/, // asc: void
];
const voidCast = /^2322 \d+ \d+ Type 'void' is not assignable to type '\w+'\.$/;

const cases = fs.readFileSync(new URL("cases.txt", import.meta.url), "utf8").trimEnd().split("\n---\n").map((source) => ({ source, hand: true }));
for (let i = 0; i < +count; i++) {
  // Of ten: seven correct, one all but, two with many mistakes.
  const how = i % 10 < 7 ? {} : i % 10 < 8 ? { loose: 1 } : i % 10 < 9 ? { loose: 30 } : { wrong: 5 };
  cases.push({ source: random(+seed * 100000 + i, how), hand: false });
}

const { default: compiler } = await import(pathToFileURL(path.resolve(asc, "dist/asc.js")));
const dir = fs.mkdtempSync(path.join(os.tmpdir(), "castle-asc-"));
const mine = cases.map((c, i) => ({ ...c, i })).filter((c) => c.i % workers == +share);
for (const c of mine) fs.writeFileSync((c.file = path.join(dir, `${c.i}.ts`)), c.source);
execFileSync(castle, mine.map((c) => c.file), { stdio: "inherit" });

let same = 0, bad = 0, unsupported = 0;
for (const c of mine) {
  const why = await difference(c);
  if (why === "unsupported") unsupported++;
  else if (why === null) same++;
  else {
    bad++;
    console.log(`--- ${c.hand ? `case ${c.i}\n${c.source}` : `random program ${c.i} (${c.file})`}\n${why}`);
  }
}
console.log(`${same} ${bad} ${unsupported}`);
if (!bad) fs.rmSync(dir, { recursive: true });

async function difference({ source, file, hand }) {
  const problems = [];
  let theirs = null;
  const quiet = { write() {} };
  const { error } = await compiler.main(["m.ts", "-o", "m.wasm", "--runtime", "stub", "--noAssert"], {
    stdout: quiet,
    stderr: quiet,
    readFile: (name) => (name == "m.ts" ? source : null),
    writeFile: (name, bytes) => { if (name == "m.wasm") theirs = bytes; },
    listFiles: () => [],
    reportDiagnostic: (d) => { if (d.category == 3) problems.push(`${d.code} ${d.range.start} ${d.range.end} ${d.message}`); },
  });
  if (known.some((k) => k.test(source))) return null;
  const ours = fs.existsSync(`${file}.txt`) ? fs.readFileSync(`${file}.txt`, "utf8").trimEnd().split("\n") : [];
  // asc crashed: some of its problems may be missing.
  if (/assertion/i.test(String(error))) return "unsupported";
  // asc names things by their file and function.
  const plain = problems.map((p) => p.replace(/'m\/(?:\w+[~/])*(\w+)'/g, "'$1'").replace("Module 'm'", "Module 'this file'"));
  if (ours.some((p) => p.includes("Not implemented")) && !plain.some((p) => p.includes("Not implemented"))) return "unsupported";
  // asc's own mistake (README): passed over, but it leaves no module.
  if (!hand && plain.some((p) => voidCast.test(p) && !ours.includes(p))) {
    const rest = plain.filter((p) => !voidCast.test(p) || ours.includes(p));
    return rest.join("\n") == ours.join("\n") ? "unsupported" : `asc: ${plain.join("\n")}\nCastle: ${ours.join("\n")}`;
  }
  const at = plain.findIndex((p, i) => p != ours[i]);
  if (at >= 0 || ours.length > plain.length) {
    const k = at >= 0 ? at : plain.length;
    return `asc: ${plain[k] ?? "nothing"}\nCastle: ${ours[k] ?? "nothing"}`;
  }
  if (plain.length) return null;
  const module = fs.readFileSync(`${file}.wasm`);
  if (!WebAssembly.validate(module)) return "Castle's module is not valid";
  // Loops of these run on from a large negative number.
  const small = hand && /while|for/.test(source);
  const params = signatures(theirs);
  const a = run(theirs, params, small);
  const b = run(module, params, small);
  const k = a.findIndex((line, i) => line != b[i]);
  return k < 0 && a.length == b.length ? null : `asc: ${a[k]}\nCastle: ${b[k]}`;
}

/** What each exported function takes, as Wasm's types. */
function signatures(bytes) {
  let p = 8;
  const uint = () => {
    let r = 0, shift = 0, b;
    do {
      b = bytes[p++];
      r |= (b & 127) << shift;
      shift += 7;
    } while (b & 128);
    return r >>> 0;
  };
  const types = [], functions = [], out = {};
  while (p < bytes.length) {
    const id = bytes[p++];
    const end = uint() + p;
    if (id == 1)
      for (let n = uint(); n > 0; n--) {
        p++;
        types.push(Array.from({ length: uint() }, () => bytes[p++]));
        const results = uint();
        p += results;
      }
    if (id == 3) for (let n = uint(); n > 0; n--) functions.push(uint());
    if (id == 7)
      for (let n = uint(); n > 0; n--) {
        const length = uint();
        const name = Buffer.from(bytes.subarray(p, (p += length))).toString();
        const kind = bytes[p++], index = uint();
        if (kind == 0) out[name] = types[functions[index]];
      }
    p = end;
  }
  return out;
}

function run(bytes, params, small) {
  const i32 = [0, 1, -1, 2, 3, 5, 7, 100, 127, 128, 200, 255, 256, -128, -129, 32767, 65535, 65536, 2147483647, -2147483648, -5];
  const values = {
    0x7f: small ? i32.filter((x) => Math.abs(x) < 1e5) : i32,
    0x7e: [0n, 1n, -1n, 5n, 63n, 64n, 255n, 1n << 32n, (1n << 63n) - 1n, -(1n << 63n), -77n, 3n],
    0x7d: [0, -0, 1, -1, 0.5, 2.5, -3.7, 127.9, 300, -129.5, 4e9, -4e9, 1e19, 1e30, NaN, Infinity, -Infinity, 5e-324, 3],
  };
  values[0x7c] = values[0x7d];
  const text = (v) => (Object.is(v, -0) ? "-0" : typeof v == "bigint" ? `${v}n` : String(v));
  let e;
  try {
    e = new WebAssembly.Instance(new WebAssembly.Module(bytes)).exports;
  } catch (x) {
    return [`start: ${x.message}`];
  }
  const names = Object.keys(e).filter((k) => k != "memory").sort();
  const globals = () => names.filter((k) => e[k] instanceof WebAssembly.Global).map((k) => `${k}=${text(e[k].value)}`).join();
  const out = [`exports ${names}`, globals()];
  let state = 1;
  const upTo = (n) => (((state = (state * 1103515245 + 12345) & 0x7fffffff) >> 8) % n);
  for (const name of names) {
    if (!params[name] || name == "__setArgumentsLength") continue;
    const ps = params[name];
    for (let i = 0; i < [3, 22][ps.length] || (ps.length > 1 && i < 50); i++) {
      const args = ps.map((t) => values[t][ps.length == 1 ? i % values[t].length : upTo(values[t].length)]);
      e.__setArgumentsLength?.(args.length - Math.min(args.length, i % 3));
      let r;
      try {
        r = text(e[name](...args));
      } catch (x) {
        r = `trap: ${x.message}`;
      }
      out.push(`${name}(${args.map(text)}) = ${r}`);
    }
    out.push(globals());
  }
  return out;
}
