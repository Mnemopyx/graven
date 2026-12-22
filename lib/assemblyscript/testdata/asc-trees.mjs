// asc's tree of a source as text, in the form of ../dump.zig, with asc's
// problems after it: what the Zig parser is compared with.
//
//     node asc-trees.mjs <assemblyscript package> <file.ts>…
//
// writes <file>.tree beside each file. The package is asc's own
// (npm: assemblyscript@0.28.21, with its dependencies), at a path.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));

// Tokens by asc's number: token.zig keeps its order.
const kinds = /pub const Kind = enum\(u8\) \{([\s\S]*?)\n    identifier,/.exec(fs.readFileSync(path.join(here, "../token.zig"), "utf8"))[1]
  .split("\n").map(line => /^    (?:@"(.*)"|(\w+)),$/.exec(line)).filter(Boolean).map(m => m[1] ?? m[2]);

/** Loads asc; what it gives makes the dump of a text. */
export async function load(root) {
  const asc = await import(pathToFileURL(path.join(root, "dist/assemblyscript.js")));
  // The package is minified: its classes are known by what they are exported as.
  const classes = new Map(Object.entries(asc).map(([name, value]) => [value, name]));
  // At the end of the source asc leaves the token's start at the last space,
  // or at the token before; here it is the end.
  const END_OF_FILE = kinds.length + 6; // after 5 literals and Invalid
  const unsafeNext = asc.Tokenizer.prototype.unsafeNext;
  asc.Tokenizer.prototype.unsafeNext = function (...args) {
    const token = unsafeNext.apply(this, args);
    if (token == END_OF_FILE) this.tokenPos = this.pos;
    return token;
  };
  const floats = new Float64Array(1), bits = new BigUint64Array(floats.buffer);

  /** The dump of `text`. */
  return function dump(text, tuples = true) {
    // Byte offsets of UTF-16 positions.
    const offsets = new Uint32Array(text.length + 1);
    let bytes = 0;
    for (let i = 0; i < text.length; ++i) {
      offsets[i] = bytes;
      const c = text.charCodeAt(i);
      if (c >= 0xD800 && c < 0xDC00 && i + 1 < text.length) { bytes += 4; offsets[++i] = bytes; }
      else bytes += c < 0x80 ? 1 : c < 0x800 ? 2 : 3;
    }
    offsets[text.length] = bytes;
    const at = i => offsets[Math.max(0, Math.min(i, text.length))];

    const str = s => {
      let out = '"';
      const byte = b => out += b == 0x22 || b == 0x5C ? "\\" + String.fromCharCode(b)
        : b < 32 || b > 126 ? "\\x" + b.toString(16).padStart(2, "0") : String.fromCharCode(b);
      for (const ch of s) {
        const c = ch.codePointAt(0);
        if (c >= 0xD800 && c <= 0xDFFF) [0xE0 | c >> 12, 0x80 | c >> 6 & 63, 0x80 | c & 63].forEach(byte);
        else Buffer.from(ch).forEach(byte);
      }
      return out + '"';
    };
    const num = n => String(n >>> 0), bool = b => b ? "1" : "0";

    function node(n, depth) {
      const N = x => x ? node(x, depth + 1) : "-";
      const L = (list, f = N) => "[" + (list ?? []).map(f).join("") + "]";
      const M = list => list ? L(list) : "-";
      const strs = list => "[" + list.map(s => " " + str(s)).join("") + "]";
      const typeName = name => { const all = []; for (; name; name = name.next) all.push(name.identifier); return L(all); };
      const fn = (d, arrow) => [N(d.name), L(d.decorators), num(d.flags), M(d.typeParameters), N(d.signature), N(d.body), num(arrow)];
      const cls = d => {
        const members = d.members.filter(m => !(m.parameterIndex >= 0));
        // asc keeps an index signature apart: put it back where it stood.
        if (d.indexSignature) {
          const i = members.findIndex(m => m.range.start > d.indexSignature.range.start);
          members.splice(i < 0 ? members.length : i, 0, d.indexSignature);
        }
        return [N(d.name), L(d.decorators), num(d.flags), M(d.typeParameters), N(d.extendsType), M(d.implementsTypes), L(members)];
      };
      const member = (name, renamed) => [N(name), renamed === name ? "-" : N(renamed)];
      const forms = {
        Source: () => ["file", L(n.statements)],
        NamedTypeNode: () => n.name.identifier.text == "" ? ["omitted_type"] : ["named_type", typeName(n.name), L(n.typeArguments), bool(n.isNullable)],
        FunctionTypeNode: () => ["function_type", L(n.parameters), N(n.returnType), N(n.explicitThisType), bool(n.isNullable)],
        TupleTypeNode: () => ["tuple_type", L(n.elements), n.elementNames ? "[" + n.elementNames.map(e => " " + N(e)).join("") + "]" : "-", bool(n.isNullable)],
        TypeParameterNode: () => ["type_parameter", N(n.name), N(n.extendsType), N(n.defaultType)],
        ParameterNode: () => ["parameter", num(n.parameterKind), N(n.name), N(n.type), N(n.initializer), num(n.flags)],
        IdentifierExpression: () => ["identifier", str(n.text), bool(n.isQuoted)],
        NullExpression: () => ["null"], TrueExpression: () => ["true"], FalseExpression: () => ["false"],
        ThisExpression: () => ["this"], SuperExpression: () => ["super"], ConstructorExpression: () => ["constructor"],
        IntegerLiteralExpression: () => ["integer", BigInt.asUintN(64, BigInt(n.value.toString())).toString()],
        FloatLiteralExpression: () => { floats[0] = n.value; return ["float", "f" + bits[0].toString(16)]; },
        StringLiteralExpression: () => ["string", str(n.value)],
        TemplateLiteralExpression: () => ["template", N(n.tag), strs(n.parts), strs(n.rawParts), L(n.expressions)],
        RegexpLiteralExpression: () => ["regexp", str(n.pattern), str(n.patternFlags)],
        ArrayLiteralExpression: () => ["array", L(n.elementExpressions)],
        ObjectLiteralExpression: () => ["object", L(n.names), L(n.values)],
        OmittedExpression: () => ["omitted"],
        ParenthesizedExpression: () => ["parenthesized", N(n.expression)],
        UnaryPrefixExpression: () => ["unary_prefix", kinds[n.operator], N(n.operand)],
        UnaryPostfixExpression: () => ["unary_postfix", kinds[n.operator], N(n.operand)],
        BinaryExpression: () => ["binary", kinds[n.operator], N(n.left), N(n.right)],
        TernaryExpression: () => ["ternary", N(n.condition), N(n.ifThen), N(n.ifElse)],
        CommaExpression: () => ["comma", L(n.expressions)],
        AssertionExpression: () => ["assertion", num(n.assertionKind), N(n.expression), N(n.toType)],
        InstanceOfExpression: () => ["instance_of", N(n.expression), N(n.isType)],
        CallExpression: () => ["call", N(n.expression),
          // asc gives `f<T>()()`'s second call the first one's type arguments too.
          n.typeArguments && n.typeArguments === n.expression.typeArguments ? "-" : M(n.typeArguments), L(n.args)],
        NewExpression: () => ["new", typeName(n.typeName), M(n.typeArguments), L(n.args)],
        PropertyAccessExpression: () => ["property_access", N(n.expression), N(n.property)],
        ElementAccessExpression: () => ["element_access", N(n.expression), N(n.elementExpression)],
        FunctionExpression: () => ["function_expression", N(n.declaration)],
        ClassExpression: () => ["class_expression", N(n.declaration)],
        BlockStatement: () => ["block", L(n.statements)],
        EmptyStatement: () => ["empty"],
        ExpressionStatement: () => ["expression_statement", N(n.expression)],
        VariableStatement: () => ["variables", L(n.decorators), L(n.declarations)],
        IfStatement: () => ["if", N(n.condition), N(n.ifTrue), N(n.ifFalse)],
        DoStatement: () => ["do", N(n.body), N(n.condition)],
        WhileStatement: () => ["while", N(n.condition), N(n.body)],
        ForStatement: () => ["for", N(n.initializer), N(n.condition), N(n.incrementor), N(n.body)],
        ForOfStatement: () => ["for_of", N(n.variable), N(n.iterable), N(n.body)],
        SwitchStatement: () => ["switch", N(n.condition), L(n.cases)],
        SwitchCase: () => ["switch_case", N(n.label), L(n.statements)],
        BreakStatement: () => ["break", N(n.label)],
        ContinueStatement: () => ["continue", N(n.label)],
        ReturnStatement: () => ["return", N(n.value)],
        ThrowStatement: () => ["throw", N(n.value)],
        TryStatement: () => ["try", L(n.bodyStatements), N(n.catchVariable), M(n.catchStatements), M(n.finallyStatements)],
        VoidStatement: () => ["void", N(n.expression)],
        ImportStatement: () => ["import", M(n.declarations), N(n.namespaceName), N(n.path)],
        ImportDeclaration: () => ["import_member", ...member(n.foreignName, n.name)],
        ExportStatement: () => ["export", M(n.members), N(n.path), bool(n.isDeclare)],
        ExportMember: () => ["export_member", ...member(n.localName, n.exportedName)],
        ExportDefaultStatement: () => ["export_default", N(n.declaration)],
        ExportImportStatement: () => ["export_import", N(n.name), N(n.externalName)],
        ModuleDeclaration: () => ["module", str(n.moduleName), num(n.flags)],
        VariableDeclaration: () => ["variable", N(n.name), num(n.flags), N(n.type), N(n.initializer)],
        FunctionDeclaration: () => ["function", ...fn(n, n.arrowKind)],
        MethodDeclaration: () => ["method", ...fn(n, 0)],
        FieldDeclaration: () => ["field", N(n.name), L(n.decorators), num(n.flags), N(n.type), N(n.initializer)],
        IndexSignatureNode: () => ["index_signature", N(n.keyType), N(n.valueType), num(n.flags)],
        ClassDeclaration: () => ["class", ...cls(n)],
        InterfaceDeclaration: () => ["interface", ...cls(n)],
        EnumDeclaration: () => ["enum", N(n.name), L(n.decorators), num(n.flags), L(n.values)],
        EnumValueDeclaration: () => ["enum_value", N(n.name), N(n.initializer)],
        NamespaceDeclaration: () => ["namespace", N(n.name), L(n.decorators), num(n.flags), L(n.members)],
        TypeDeclaration: () => ["type", N(n.name), L(n.decorators), num(n.flags), M(n.typeParameters), N(n.type)],
        DecoratorNode: () => ["decorator", N(n.name), M(n.args)],
      };
      const [tag, ...fields] = forms[classes.get(n.constructor)]();
      return (depth ? "\n" + " ".repeat(depth) : "") + "(" + [tag, at(n.range.start), at(n.range.end), ...fields].join(" ") + ")";
    }

    const options = new asc.Options();
    if (tuples) options.setFeature(asc.Feature.MultiValue);
    const program = new asc.Program(options);
    program.parser.parseFile(text, "x.ts", true);
    let out = node(program.sources[0], 0) + "\n";
    for (const d of program.diagnostics) out += `${d.code} ${at(d.range.start)} ${at(d.range.end)} ${d.message}\n`;
    return out;
  };
}

if (process.argv[1] == fileURLToPath(import.meta.url)) {
  const [root, ...files] = process.argv.slice(2);
  const dump = await load(path.resolve(root));
  for (const file of files) fs.writeFileSync(file + ".tree", dump(fs.readFileSync(file, "utf8")));
}
