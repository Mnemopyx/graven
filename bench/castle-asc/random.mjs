// Random AssemblyScript programs on numbers, for compare.mjs. They end, and
// most are correct: `loose` in 100 expressions stand without their cast,
// `wrong` in 100 are of some other type, with a wrong statement here and
// there.

const types = ["i8", "u8", "i16", "u16", "i32", "u32", "i64", "u64", "f32", "f64", "bool", "isize", "usize"];
const integers = types.filter((t) => t[0] != "f" && t != "bool");
const functions1 = ["sin", "cos", "tan", "exp", "log", "sqrt", "cbrt", "atan", "abs", "floor", "round", "sign", "tanh", "log2"];
const functions2 = ["pow", "atan2", "hypot", "max", "min", "mod"];

export function random(seed, { loose = 0, wrong = 0 } = {}) {
  let state = (seed * 2654435761) | 1;
  const upTo = (n) => {
    state ^= state << 13;
    state ^= state >>> 17;
    state ^= state << 5;
    return (state >>> 0) % n;
  };
  const one = (xs) => xs[upTo(xs.length)];
  let locals = [];
  const globals = [];
  const functions = [];
  let loops = 0;
  let names = 0;
  let result = "void";

  const literal = (t) => {
    if (t == "bool") return one(["true", "false"]);
    if (t[0] == "f") return one(["0", "1", "-1", "0.5", "2.5", "-3.25", "1e10", "-0", "-0.0", "100", "NaN", "Infinity"]);
    if (t[0] == "u") return one(["0", "1", "2", "3", "7", "15", "100", "127", "200", "255"]);
    return one(["0", "1", "2", "3", "-1", "-2", "7", "15", "100", "127", "-128", "-100"]);
  };
  const variable = (t, writable = false) => {
    const all = [...locals, ...globals].filter((v) => v.type == t && (v.writable || !writable));
    return all.length ? one(all).name : null;
  };

  function expression(t, depth) {
    const x = bare(t, depth);
    return loose && upTo(100) < loose ? x : `<${t}>(${x})`;
  }
  function bare(t, depth) {
    if (wrong && upTo(100) < wrong) t = one(types);
    if (depth <= 0 || upTo(8) == 0) return upTo(4) ? (variable(t) ?? literal(t)) : literal(t);
    const float = t[0] == "f";
    const bool = t == "bool";
    const x = () => expression(t, depth - 1);
    for (;;)
      switch (upTo(19)) {
        case 0: case 1: case 2: {
          if (!bool) return `(${x()} ${one(float ? ["+", "-", "*", "/", "%", "**"] : ["+", "-", "*", "**"])} ${x()})`;
          const u = one(types);
          return `(${expression(u, depth - 1)} ${one(["<", ">", "<=", ">=", "==", "!=", "===", "!=="])} ${expression(u, 0)})`;
        }
        case 3:
          if (float || bool) continue;
          return `(${x()} ${one(["/", "%"])} ${upTo(3) ? `<${t}>${one(["3", "7", "10", "2"])}` : x()})`;
        case 4:
          if (float || bool) continue;
          return `(${x()} ${one(["&", "|", "^"])} ${x()})`;
        case 5:
          if (float || bool) continue;
          return `(${expression(t, 0)} ${one(["<<", ">>", ">>>"])} ${upTo(2) ? `<${t}>${one(["1", "3", "7", "9", "24", "31"])}` : x()})`;
        case 6: return `<${t}>${expression(one(types), depth - 1)}`;
        case 7: return `${t}(${expression(one(types), depth - 1)})`;
        case 8: return bool ? `!${expression(one(types), depth - 1)}` : `(-${x()})`;
        case 9:
          if (float || bool) continue;
          return `(~${x()})`;
        case 10: return `(${expression(upTo(2) ? "bool" : one(types), depth - 1)} ? ${x()} : ${x()})`;
        case 11: return `(${x()} ${one(["&&", "||"])} ${x()})`;
        case 12: {
          const v = variable(t, true);
          if (!v) continue;
          if (bool) return `(${v} = ${x()})`;
          const op = one(float ? ["+=", "-=", "*=", "/=", "%=", "**="] : ["+=", "-=", "*=", "&=", "|=", "^=", "<<=", ">>=", ">>>="]);
          return one([`${v}++`, `${v}--`, `++${v}`, `--${v}`, `(${v} = ${x()})`, `(${v} ${op} ${x()})`]);
        }
        case 13: {
          const known = functions.filter((f) => f.result == t);
          if (!known.length) continue;
          const f = one(known);
          const n = f.required + upTo(f.params.length - f.required + 1);
          return `${f.name}(${f.params.slice(0, n).map((p) => expression(p, depth - 2)).join(", ")})`;
        }
        case 14: return `(${effect(depth - 1)}, ${x()})`;
        case 15:
          if (float || bool) continue;
          return `(+${x()})`;
        case 16: {
          if (!float) continue;
          const f = upTo(3) ? one(functions1) : one(functions2);
          return `${t == "f32" ? "Mathf" : "Math"}.${f}(${x()}${functions2.includes(f) ? `, ${x()}` : ""})`;
        }
        case 17: {
          const u = one(["f32", "f64"]);
          if (bool) return `${one(["isNaN", "isFinite"])}<${u}>(${expression(u, depth - 1)})`;
          const given = upTo(4) ? `<${t}>` : "";
          if (upTo(2)) return `${one(["min", "max"])}${given}(${x()}, ${x()})`;
          if (float) return `${one(["ceil", "floor", "nearest", "trunc", "sqrt", "abs"])}${given}(${x()})`;
          return upTo(2) ? `${one(["clz", "ctz", "popcnt", "abs"])}<${t}>(${x()})` : `${one(["rotl", "rotr"])}<${t}>(${x()}, ${x()})`;
        }
        case 18: return `select<${t}>(${x()}, ${x()}, ${expression("bool", depth - 1)})`;
      }
  }
  function effect(depth) {
    const t = one(types);
    const v = variable(t, true);
    return v && upTo(5) ? `${v} = ${expression(t, depth)}` : expression(t, depth);
  }
  const condition = () => (upTo(12) ? expression(upTo(3) ? "bool" : one(types), 2) : one(["true", "false", "1", "0"]));
  const returned = () => (result == "void" ? "return;" : `return ${expression(result, 2)};`);

  function block(depth, least = 1) {
    const before = locals.length;
    let s = "";
    for (let n = least + upTo(4); n > 0; n--) s += ` ${statement(depth)}`;
    locals.length = before;
    return `{${s} }`;
  }
  function looped(depth) {
    loops++;
    const s = block(depth);
    loops--;
    return s;
  }
  function statement(depth) {
    if (wrong && !upTo(40))
      return one(["break;", "continue;", "return;", "let q: i32; q++;", "{ const w = 1; w = 2; }", "nope;", "nope();", "return 1;"]);
    switch (upTo(depth > 0 ? 13 : 6)) {
      case 0: case 1: {
        const type = one(types);
        const name = `v${names++}`;
        const x = expression(type, 3);
        const constant = upTo(2);
        locals.push({ name, type, writable: !constant });
        if (constant) return `const ${name}${upTo(2) ? `: ${type}` : ""} = ${x};`;
        return upTo(4) ? `let ${name}${upTo(2) ? `: ${type}` : ""} = ${x};` : `let ${name}: ${type}; ${name} = ${x};`;
      }
      case 2: case 3: case 4: {
        const t = one(types);
        const v = variable(t, true);
        if (!v) return `${effect(3)};`;
        if (upTo(3)) return `${v} = ${expression(t, 3)};`;
        return t == "bool" ? `${v} = !${v};` : one([`${v}++;`, `--${v};`, `${v} += ${expression(t, 2)};`, `${v} *= ${literal(t)};`]);
      }
      case 5: return `${effect(3)};`;
      case 6: case 7: return `if (${condition()}) ${block(depth - 1)}${upTo(2) ? ` else ${block(depth - 1)}` : ""}`;
      case 8: {
        const i = `i${names++}`;
        locals.push({ name: i, type: "i32", writable: false });
        const s = `for (let ${i} = 0; ${i} < ${1 + upTo(6)}; ${i}++) ${looped(depth - 1)}`;
        locals.pop();
        return s;
      }
      case 9: {
        const i = `w${names++}`;
        const n = 1 + upTo(5);
        if (upTo(2)) return `{ let ${i} = ${n}; while (${i}-- > 0) ${looped(depth - 1)} }`;
        return `{ let ${i} = ${n}; while (${one(["true", "1"])}) { if (${i}-- <= 0) break; ${looped(depth - 1)} } }`;
      }
      case 10: {
        const i = `d${names++}`;
        return `{ let ${i} = ${1 + upTo(5)}; do ${looped(depth - 1)} while (--${i} > 0); }`;
      }
      case 11: {
        let s = `switch (${expression(one(integers), 2)}) {`;
        const n = 1 + upTo(4);
        const other = upTo(n + 2);
        for (let k = 0; k < n; k++) {
          s += k == other ? " default:" : ` case ${one(["0", "1", "2", "3", "7", "100"])}:`;
          for (let m = upTo(3); m > 0; m--) s += ` ${block(depth - 1)}`;
          if (upTo(3)) s += one([" break;", " break;", loops ? " continue;" : " break;"]);
        }
        return `${s} }`;
      }
      case 12: return `if (${condition()}) ${loops ? one(["break;", "continue;", returned()]) : returned()}`;
    }
  }

  const out = [];
  for (let i = 0, n = 1 + upTo(5); i < n; i++) {
    const type = one(types);
    const writable = upTo(3) > 0;
    out.push(`${!writable && !upTo(3) ? "@inline " : upTo(3) ? "" : "export "}${writable ? "let" : "const"} g${i}: ${type} = ${expression(type, 2 * upTo(2))};`);
    globals.push({ name: `g${i}`, type, writable });
  }
  for (let i = 0, n = 2 + upTo(7); i < n; i++) {
    locals = [];
    const params = Array.from({ length: upTo(4) }, () => one(types));
    const required = upTo(params.length + 1);
    const written = params.map((type, j) => {
      const x = j < required ? "" : ` = ${upTo(2) ? literal(type) : expression(type, 1)}`;
      locals.push({ name: `p${j}`, type, writable: true });
      return `p${j}: ${type}${x}`;
    });
    result = upTo(8) ? one(types) : "void";
    let body = "";
    for (let n = 2 + upTo(6); n > 0; n--) body += `\n  ${statement(3)}`;
    if (result != "void" && !(wrong && !upTo(10))) body += `\n  ${returned()}`;
    out.push(`${upTo(6) ? "" : "@inline "}${upTo(4) ? "export " : ""}function f${i}(${written.join(", ")}): ${result} {${body}\n}`);
    if (result != "void") functions.push({ name: `f${i}`, params, required, result });
  }
  if (upTo(4)) return out.join("\n");
  // The first of it from another file.
  const other = out.splice(0, 1 + upTo(out.length - 1)).map((x) => x.replace(/^(@inline )?(export )?(?=let|const|function)/, "$1export "));
  const imported = other.map((x) => /(?:let|const|function) (\w+)/.exec(x)[1]).join(", ");
  return `import { ${imported} } from "./b";\n${out.join("\n")}\n// file: b.ts\n${other.join("\n")}`;
}
