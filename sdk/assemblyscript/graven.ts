// Graven for extensions in AssemblyScript (prototype, 2026-12-09; not an
// agreed API): zparades' script library (shapes; its src/script/zparades.ts),
// and what an operation is given.

export * from "zparades";

// ── an operation's arguments ─────────────────────────────────────────────

const INPUT_SIZE: usize = 4096;
const INPUT: usize = memory.data(4096);

/// Room for `len` bytes of arguments, or 0: Graven writes them there before
/// it calls `op_run(len)`. An extension with operations exports this too.
export function op_input(len: usize): usize {
  return len <= INPUT_SIZE ? INPUT : 0;
}

/// What an operation is given: a JSON object, its values by name. Those
/// that are objects or lists themselves are passed over.
export class Arguments {
  /// Whether it could be read.
  valid: bool = false;
  private values: Map<string, string> = new Map();
  private text: string = "";
  private at: i32 = 0;

  /// Those in the `len` bytes that `op_run` is told of.
  constructor(len: usize) {
    if (len <= INPUT_SIZE) {
      this.text = String.UTF8.decodeUnsafe(INPUT, len);
      this.valid = this.object();
    }
  }

  number(name: string, otherwise: f64): f64 {
    return this.values.has(name) ? parseFloat(this.values.get(name)) : otherwise;
  }
  flag(name: string, otherwise: bool): bool {
    return this.values.has(name) ? this.values.get(name) == "true" : otherwise;
  }
  string(name: string, otherwise: string): string {
    return this.values.has(name) ? this.values.get(name) : otherwise;
  }

  /// The next character that is no space; 0 at the end.
  private next(): i32 {
    while (this.at < this.text.length && this.text.charCodeAt(this.at) <= 32) this.at++;
    return this.at < this.text.length ? this.text.charCodeAt(this.at) : 0;
  }
  private take(c: i32): bool {
    if (this.next() != c) return false;
    this.at++;
    return true;
  }

  private object(): bool {
    if (!this.take(0x7b)) return false; // {
    if (this.take(0x7d)) return this.next() == 0; // }
    do {
      const name = this.quoted();
      if (name === null || !this.take(0x3a)) return false; // :
      const c = this.next();
      if (c == 0x22) {
        const value = this.quoted();
        if (value === null) return false;
        this.values.set(name, value);
      } else if (c == 0x7b || c == 0x5b) {
        if (!this.pass()) return false;
      } else {
        const from = this.at;
        while (this.at < this.text.length && !this.ends(this.text.charCodeAt(this.at))) this.at++;
        if (this.at == from) return false;
        this.values.set(name, this.text.substring(from, this.at));
      }
    } while (this.take(0x2c)); // ,
    return this.take(0x7d) && this.next() == 0;
  }

  private ends(c: i32): bool {
    return c <= 32 || c == 0x2c || c == 0x7d;
  }

  /// Past an object or a list.
  private pass(): bool {
    let depth = 0;
    for (let c = this.next(); c != 0; c = this.next()) {
      if (c == 0x22) {
        if (this.quoted() === null) return false;
        continue;
      }
      this.at++;
      if (c == 0x7b || c == 0x5b) depth++;
      else if ((c == 0x7d || c == 0x5d) && --depth == 0) return true;
    }
    return false;
  }

  /// A string; null: there is none, or it does not end.
  private quoted(): string | null {
    if (!this.take(0x22)) return null;
    let out = "";
    let from = this.at;
    while (this.at < this.text.length) {
      const c = this.text.charCodeAt(this.at);
      if (c == 0x22) return out + this.text.substring(from, this.at++);
      if (c != 0x5c) { // not a backslash
        this.at++;
        continue;
      }
      out += this.text.substring(from, this.at);
      const e = this.text.charAt(this.at + 1);
      this.at += 2;
      if (e == "u") {
        out += String.fromCharCode(<i32>parseInt(this.text.substr(this.at, 4), 16));
        this.at += 4;
      } else out += e == "n" ? "\n" : e == "t" ? "\t" : e == "r" ? "\r" : e == "b" ? "\b" : e == "f" ? "\f" : e;
      from = this.at;
    }
    return null;
  }
}
