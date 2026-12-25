// Castle against asc: the same AssemblyScript compiled by both. The same
// problems must be found, at the same places; the modules must give the same
// values for the same calls, and leave the same in what they export; Castle's
// as it comes, and optimized (`.O`).
//
//   zig build castle-asc -- <a built assemblyscript package> [programs] [seed]
//
// The cases of cases.txt, all of Math, asc's own tests where the package has
// them (its repository, built), then so many random programs (100). `// file:
// b.ts` begins another file of a program. A first line of these words, commas
// between, says how it is compiled: `// asserts` (they are kept), `collects`
// (with asc's collector), `minimal` (with its smaller one), `exports` (the
// host may make objects). About 25 programs a second on each processor.

import { execFileSync, spawn } from "node:child_process";
import { createHash } from "node:crypto";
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

// Where only the words differ.
const known = [
  /return i32; }$/, // a type for a value: one problem, asc two
  /i32<f32>/, // the type's name inside asc
  /bar: externref = null/, // Castle has no references of the host's
];

const cases = fs.readFileSync(new URL("cases.txt", import.meta.url), "utf8").trimEnd().split("\n---\n").map((source) => ({ source, hand: true }));
cases.push(...cases.filter((c) => !settings(c.source).size).map((c) => ({ ...c, source: `// collects\n${c.source}` })));
cases.push(...["Math", "Mathf"].map((name) => ({ source: everyFunction(name), dense: true })));
cases.push(...theirTests());
for (let i = 0; i < +count; i++) {
  // Of ten: seven correct, one all but, two with many mistakes.
  const how = i % 10 < 7 ? {} : i % 10 < 8 ? { loose: 1 } : i % 10 < 9 ? { loose: 30 } : { wrong: 5 };
  cases.push({ source: random(+seed * 100000 + i, how), hand: false });
}

const { default: compiler } = await import(pathToFileURL(path.resolve(asc, "dist/asc.js")));
// What asc does when it crashes.
process.exit = () => {
  throw new Error("asc: assertion");
};
const dir = fs.mkdtempSync(path.join(os.tmpdir(), "castle-asc-"));
const mine = cases.map((c, i) => ({ ...c, i })).filter((c) => c.i % workers == +share);
for (const c of mine) {
  c.file = path.join(dir, `${c.i}.ts`);
  if (c.folder) {
    c.files = new Proxy({}, { get: (_, name) => (name == "m.ts" ? c.source : text(path.join(c.folder, name))) });
    fs.writeFileSync(c.file, c.source);
    fs.symlinkSync(c.folder, path.join(dir, String(c.i)));
    continue;
  }
  const [first, ...others] = c.source.split(/^\/\/ file: (.*)\n/m);
  c.files = { "m.ts": first };
  for (let i = 0; i < others.length; i += 2) c.files[others[i]] = others[i + 1];
  fs.writeFileSync(c.file, first);
  for (const [name, text] of Object.entries(c.files).slice(1)) {
    const whole = path.join(dir, String(c.i), name);
    fs.mkdirSync(path.dirname(whole), { recursive: true });
    fs.writeFileSync(whole, text);
  }
}
execFileSync(castle, mine.map((c) => c.file), { stdio: "inherit" });

let same = 0, bad = 0, unsupported = 0;
for (const c of mine) {
  const why = await difference(c);
  if (why === "unsupported") {
    unsupported++;
    if (process.env.UNSUPPORTED) console.log(`--- not implemented: ${c.name ?? `case ${c.i}\n${c.hand ? c.source : c.file}`}`);
  }
  else if (why === null) same++;
  else {
    bad++;
    console.log(`--- ${c.name ?? (c.hand ? `case ${c.i}\n${c.source}` : `random program ${c.i} (${c.file})`)}\n${why}`);
  }
}
console.log(`${same} ${bad} ${unsupported}`);
if (!bad) fs.rmSync(dir, { recursive: true });

function text(file) {
  try {
    return fs.readFileSync(file, "utf8");
  } catch {
    return null;
  }
}

/** The words of a program's first line. */
function settings(source) {
  const words = /^\/\/ ((?:asserts|collects|minimal|exports)(?:, (?:asserts|collects|minimal|exports))*)\n/.exec(source);
  return new Set(words?.[1].split(", "));
}

/** The programs asc itself is tested with, but those that want other options. */
function theirTests() {
  const root = path.resolve(asc, "tests/compiler");
  if (!fs.existsSync(root)) return [];
  const not = [
    /node_modules|bindings|\.d\.ts$/,
    /^(loop-flow|possibly-null|recursive|issues\/2825)\.ts$/, // called, these never end
    /^packages\.ts$/, // reads node_modules
    /^issues\/2202\.ts$/, // names v128 on its own
  ];
  return fs.readdirSync(root, { recursive: true })
    .filter((name) => name.endsWith(".ts") && !not.some((n) => n.test(name)) && !JSON.parse(text(path.join(root, name.replace(/ts$/, "json"))) ?? "{}").asc_flags?.length)
    .sort()
    .map((name) => ({ name, source: `// collects, asserts\n${text(path.join(root, name))}`, folder: path.dirname(path.join(root, name)), hand: true }));
}

async function difference({ source, files, file, hand, dense }) {
  const problems = [];
  let theirs = null;
  const quiet = { write() {} };
  const said = console.error;
  console.error = () => {};
  const how = settings(source);
  const flags = ["--runtime", how.has("collects") ? "incremental" : how.has("minimal") ? "minimal" : "stub"];
  if (how.has("exports")) flags.push("--exportRuntime");
  if (!how.has("asserts")) flags.push("--noAssert");
  const { error } = await compiler.main(["m.ts", "-o", "m.wasm", ...flags], {
    stdout: quiet,
    stderr: quiet,
    readFile: (name) => files[name] ?? null,
    writeFile: (name, bytes) => { if (name == "m.wasm") theirs = bytes; },
    listFiles: () => [],
    reportDiagnostic: (d) => { if (d.category == 3) problems.push(`${d.range ? `${d.range.source.normalizedPath} ${d.code} ${d.range.start} ${d.range.end}` : d.code} ${d.message}`); },
  }).catch((error) => ({ error }));
  console.error = said;
  if (known.some((k) => k.test(source))) return null;
  const ours = fs.existsSync(`${file}.txt`) ? fs.readFileSync(`${file}.txt`, "utf8").trimEnd().split("\n") : [];
  // asc crashed, some of its problems may be missing; or it made a module
  // that Binaryen refused.
  if (/assertion|validate error/i.test(String(error))) return "unsupported";
  // In a function inlined twice one problem is two.
  const plain = [...new Set(problems)];
  if (ours.some((p) => p.includes("Not implemented")) && !plain.some((p) => p.includes("Not implemented"))) return "unsupported";
  const at = plain.findIndex((p, i) => p != ours[i]);
  if (at >= 0 || ours.length > plain.length) {
    const k = at >= 0 ? at : plain.length;
    return `asc: ${plain[k] ?? "nothing"}\nCastle: ${ours[k] ?? "nothing"}`;
  }
  if (plain.length) return null;
  // Loops of these run on from a large negative number.
  const values = { small: hand && /while|for/.test(source), dense };
  const a = run(theirs, values);
  for (const [who, name] of [["Castle", `${file}.wasm`], ["Castle, optimized", `${file}.O.wasm`]]) {
    const module = fs.readFileSync(name);
    if (!WebAssembly.validate(module)) return `${who}: the module is not valid`;
    const b = run(module, values);
    const k = a.findIndex((line, i) => line != b[i]);
    if (k >= 0 || a.length != b.length) return `asc: ${a[k]?.slice(0, 500)}\n${who}: ${b[k]?.slice(0, 500)}`;
  }
  return null;
}

/** All that Math has, each function exported. */
function everyFunction(name) {
  const t = name == "Math" ? "f64" : "f32";
  const text = fs.readFileSync(path.join(asc, "std/assembly/math.ts"), "utf8");
  const from = text.indexOf(`export namespace Native${name} {`);
  const part = text.slice(from, text.indexOf("\n}\n", from));
  const out = [];
  for (const [, f, list] of part.matchAll(/export function (\w+)\((.*?)\)/g)) {
    if (f == "random" || f == "seedRandom") continue;
    const names = list.split(", ").map((x) => x.split(":")[0]).join(", ");
    if (f == "sincos") out.push(`export function ${f}(${list}): ${t} { ${name}.sincos(x); return ${name}.sincos_sin - ${name}.sincos_cos; }`);
    else out.push(`export function ${f}(${list}): ${f == "signbit" ? "bool" : t} { return ${name}.${f}(${names}); }`);
  }
  for (const [, c] of part.matchAll(/export const (\w+) /g)) out.push(`export function ${c}_(): ${t} { return ${name}.${c}; }`);
  out.push(`export function power(x: ${t}, y: ${t}): ${t} { return x ** y; }`, `export function rest(x: ${t}, y: ${t}): ${t} { return x % y; }`);
  return out.join("\n");
}

/** What a module imports, and what each function it exports takes. */
function needs(bytes) {
  const kinds = ["func", "table", "memory", "global"];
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
  const text = () => {
    const length = uint();
    return Buffer.from(bytes.subarray(p, (p += length))).toString();
  };
  const types = [], functions = [], params = {}, imports = [];
  while (p < bytes.length) {
    const id = bytes[p++];
    const end = uint() + p;
    if (id == 1)
      for (let n = uint(); n > 0; n--) {
        p++;
        types.push({ params: Array.from({ length: uint() }, () => bytes[p++]), result: uint() ? bytes[p++] : null });
      }
    if (id == 2)
      for (let n = uint(); n > 0; n--) {
        const x = { module: text(), name: text(), kind: kinds[bytes[p++]] };
        if (x.kind == "func") functions.push((x.type = types[uint()]));
        else if (x.kind == "global") (x.type = bytes[p++]), (x.mutable = bytes[p++]);
        else throw new Error(`imports a ${x.kind}`);
        imports.push(x);
      }
    if (id == 3) for (let n = uint(); n > 0; n--) functions.push(types[uint()]);
    if (id == 7)
      for (let n = uint(); n > 0; n--) {
        const name = text();
        const kind = bytes[p++], index = uint();
        if (kind == 0) params[name] = functions[index].params;
      }
    p = end;
  }
  return { params, imports };
}

function run(bytes, { small, dense }) {
  const { params, imports } = needs(bytes);
  const i32 = [0, 1, -1, 2, 3, 5, 7, 100, 127, 128, 200, 255, 256, -128, -129, 32767, 65535, 65536, 2147483647, -2147483648, -5];
  const values = {
    0x7f: small ? i32.filter((x) => Math.abs(x) < 1e5) : i32,
    0x7e: [0n, 1n, -1n, 5n, 63n, 64n, 255n, 1n << 32n, (1n << 63n) - 1n, -(1n << 63n), -77n, 3n],
    0x7d: [0, -0, 1, -1, 0.5, 2.5, -3.7, 127.9, 300, -129.5, 4e9, -4e9, 1e19, 1e30, NaN, Infinity, -Infinity, 5e-324, 3],
  };
  let state = 1;
  const upTo = (n) => (((state = (state * 1103515245 + 12345) & 0x7fffffff) >> 8) % n);
  if (dense) {
    // Near what functions change at, and any bits at all.
    for (let k = -40; k <= 40; k++) values[0x7d].push((k * Math.PI) / 8, k / 4, 1 + k * 2 ** -30, 2 ** k, Math.exp(k) * 1.1);
    const view = new DataView(new ArrayBuffer(8));
    for (let k = 0; k < 1500; k++) {
      for (let i = 0; i < 8; i++) view.setUint8(i, upTo(256));
      values[0x7d].push(view.getFloat64(0), view.getFloat32(0), (upTo(1e6) - 5e5) / 1000);
    }
  }
  values[0x7c] = values[0x7d];
  const text = (v) => (Object.is(v, -0) ? "-0" : typeof v == "bigint" ? `${v}n` : String(v));
  // The host's: functions that tell what they were called with, and give a
  // number made of it.
  const calls = [];
  const host = {};
  const number = (t, n) => (t == 0x7e ? BigInt(n) : t == 0x7f ? n : n / 8);
  for (const x of imports) {
    const of = [...x.module + x.name].reduce((n, c) => (n * 31 + c.charCodeAt(0)) % 1000, 7);
    (host[x.module] ??= {})[x.name] = x.kind == "global"
      ? new WebAssembly.Global({ value: { 0x7f: "i32", 0x7e: "i64", 0x7d: "f32", 0x7c: "f64" }[x.type], mutable: !!x.mutable }, number(x.type, of))
      : (...args) => {
          if (calls.length < 2000) calls.push(`${x.module}.${x.name}(${args.map(text)})`);
          return x.type.result && number(x.type.result, (of + 17 * calls.length) % 300);
        };
  }
  const told = () => calls.splice(0).join(" ");
  const wanted = imports.map((x) => JSON.stringify(x)).sort().join(" ");
  let e;
  try {
    e = new WebAssembly.Instance(new WebAssembly.Module(bytes), host).exports;
  } catch (x) {
    return [wanted, told(), `start: ${x.message}`];
  }
  const names = Object.keys(e).filter((k) => k != "memory").sort();
  const memory = () => {
    const all = Buffer.from(e.memory.buffer);
    const part = all.subarray(0, 1 << 20).toString("base64").replace(/A{9,}/g, "~");
    const hash = createHash("sha256");
    for (let i = 0; i < all.length; i += 1 << 26) hash.update(all.subarray(i, i + (1 << 26)));
    return `${all.length} ${part} ${hash.digest("hex")}`;
  };
  const globals = () => names.filter((k) => e[k] instanceof WebAssembly.Global).map((k) => `${k}=${text(e[k].value)}`).join();
  const out = [wanted, told(), `exports ${names}`, globals(), memory()];
  for (const name of names) {
    if (!params[name] || name == "__setArgumentsLength") continue;
    const ps = params[name];
    const least = dense ? (ps.length > 1 ? 20000 : 5000) : 50;
    for (let i = 0; i < [3, 22][ps.length] || (ps.length > (dense ? 0 : 1) && i < least); i++) {
      const args = ps.map((t) => values[t][ps.length == 1 ? i % values[t].length : upTo(values[t].length)]);
      e.__setArgumentsLength?.(args.length - Math.min(args.length, i % 3));
      let r;
      try {
        r = text(e[name](...args));
      } catch (x) {
        r = `trap: ${x.message}`;
      }
      out.push(`${name}(${args.map(text)}) = ${r} ${told()}`);
    }
    out.push(globals());
  }
  out.push(memory());
  return out;
}
