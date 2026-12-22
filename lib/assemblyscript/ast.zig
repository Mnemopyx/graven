//! The syntax tree: asc's, node for node, as its parser makes it, with one
//! kind added (`invalid`, where asc drops what it could not read).
//!
//! Left out because they can be derived from the tree: the fields a
//! class gets from its constructor's `public`/`private`/`protected`/
//! `readonly` parameters (asc puts them in among the members), the module
//! name a `module "x"` statement gives the declarations after it, and the
//! decorators of a variable statement repeated on each of its variables.
//!
//! Derived from AssemblyScript 0.28.21 (src/ast.ts, src/common.ts),
//! Apache-2.0: see LICENSE-asc.txt and NOTICE.md.

const std = @import("std");
const Kind = @import("token.zig").Kind;

/// Bytes of the source.
pub const Range = struct {
    start: u32,
    end: u32,

    pub fn join(a: Range, b: Range) Range {
        return .{ .start = @min(a.start, b.start), .end = @max(a.end, b.end) };
    }

    pub fn atEnd(range: Range) Range {
        return .{ .start = range.end, .end = range.end };
    }
};

/// Modifiers and what follows from them, bit for bit asc's.
pub const Flags = packed struct(u32) {
    import: bool = false,
    @"export": bool = false,
    declare: bool = false,
    @"const": bool = false,
    let: bool = false,
    static: bool = false,
    readonly: bool = false,
    abstract: bool = false,
    public: bool = false,
    private: bool = false,
    protected: bool = false,
    get: bool = false,
    set: bool = false,
    override: bool = false,
    /// `x!: i32`
    definitely_assigned: bool = false,
    /// Declared, or in something declared.
    ambient: bool = false,
    generic: bool = false,
    /// In something generic.
    generic_context: bool = false,
    instance: bool = false,
    constructor: bool = false,
    _compiler: u8 = 0,
    /// An interface's member.
    overridden: bool = false,
    _compiler_too: u3 = 0,
};

pub const Node = struct {
    range: Range,
    data: Data,

    pub const Tag = std.meta.Tag(Data);

    pub fn tag(node: *const Node) Tag {
        return node.data;
    }

    pub const Data = union(enum) {
        file: struct { statements: []const *Node },
        /// Tokens no statement or member could be made of; what is wrong is
        /// in the tree's problems.
        invalid,

        // Types

        /// `a.b<T> | null`. `T[]` is `Array<T>`, a string or boolean literal
        /// is `string` or `bool`, as asc has them.
        named_type: struct { name: []const *Node, arguments: []const *Node, nullable: bool = false },
        function_type: struct { parameters: []const *Node, returns: *Node, this: ?*Node, nullable: bool = false },
        tuple_type: struct { elements: []const *Node, names: ?[]const ?*Node, nullable: bool = false },
        /// Where a type is left out.
        omitted_type,
        type_parameter: struct { name: *Node, extends: ?*Node, default: ?*Node },
        parameter: struct { kind: ParameterKind, name: *Node, type: *Node, initializer: ?*Node, flags: Flags = .{} },

        // Expressions

        /// `quoted`: a name written as a string in an object literal.
        identifier: struct { text: []const u8, quoted: bool = false },
        null,
        true,
        false,
        this,
        super,
        constructor,
        integer: u64,
        float: f64,
        /// With its escapes read.
        string: []const u8,
        /// One more part than expressions.
        template: struct { tag: ?*Node, parts: []const []const u8, raw: []const []const u8, expressions: []const *Node },
        regexp: struct { pattern: []const u8, flags: []const u8 },
        array: struct { elements: []const *Node },
        object: struct { names: []const *Node, values: []const *Node },
        /// An element left out of an array.
        omitted,
        parenthesized: struct { expression: *Node },
        unary_prefix: struct { operator: Kind, operand: *Node },
        unary_postfix: struct { operator: Kind, operand: *Node },
        binary: struct { operator: Kind, left: *Node, right: *Node },
        ternary: struct { condition: *Node, if_true: *Node, if_false: *Node },
        comma: struct { expressions: []const *Node },
        assertion: struct { kind: AssertionKind, expression: *Node, type: ?*Node },
        instance_of: struct { expression: *Node, type: *Node },
        call: struct { callee: *Node, type_arguments: ?[]const *Node, arguments: []const *Node },
        new: struct { type: []const *Node, type_arguments: ?[]const *Node, arguments: []const *Node },
        property_access: struct { expression: *Node, property: *Node },
        element_access: struct { expression: *Node, element: *Node },
        function_expression: struct { declaration: *Node },
        class_expression: struct { declaration: *Node },

        // Statements

        block: struct { statements: []const *Node },
        empty,
        expression_statement: struct { expression: *Node },
        variables: struct { decorators: []const *Node, declarations: []const *Node },
        @"if": struct { condition: *Node, if_true: *Node, if_false: ?*Node },
        do: struct { body: *Node, condition: *Node },
        @"while": struct { condition: *Node, body: *Node },
        @"for": struct { initializer: ?*Node, condition: ?*Node, incrementor: ?*Node, body: *Node },
        for_of: struct { variable: *Node, iterable: *Node, body: *Node },
        @"switch": struct { condition: *Node, cases: []const *Node },
        /// `default` when it has no label.
        switch_case: struct { label: ?*Node, statements: []const *Node },
        @"break": struct { label: ?*Node },
        @"continue": struct { label: ?*Node },
        @"return": struct { value: ?*Node },
        throw: struct { value: *Node },
        @"try": struct { body: []const *Node, variable: ?*Node, catches: ?[]const *Node, finally: ?[]const *Node },
        void: struct { expression: *Node },
        import: struct { members: ?[]const *Node, namespace: ?*Node, path: *Node },
        /// `name as renamed`; a default import is `default as renamed`.
        import_member: struct { name: *Node, renamed: ?*Node },
        @"export": struct { members: ?[]const *Node, path: ?*Node, declare: bool },
        export_member: struct { name: *Node, renamed: ?*Node },
        export_default: struct { declaration: *Node },
        export_import: struct { name: *Node, external_name: *Node },
        module: struct { name: []const u8, flags: Flags },

        // Declarations

        variable: struct { name: *Node, flags: Flags, type: ?*Node, initializer: ?*Node },
        function: Function,
        method: Function,
        field: struct { name: *Node, decorators: []const *Node, flags: Flags, type: ?*Node, initializer: ?*Node },
        index_signature: struct { key: *Node, value: *Node, flags: Flags },
        class: Class,
        interface: Class,
        @"enum": struct { name: *Node, decorators: []const *Node, flags: Flags, values: []const *Node },
        enum_value: struct { name: *Node, value: ?*Node },
        namespace: struct { name: *Node, decorators: []const *Node, flags: Flags, members: []const *Node },
        type: struct { name: *Node, decorators: []const *Node, flags: Flags, type_parameters: ?[]const *Node, type: *Node },
        decorator: struct { name: *Node, arguments: ?[]const *Node },
    };

    pub const Function = struct {
        /// An identifier (empty when there is no name) or `constructor`.
        name: *Node,
        decorators: []const *Node,
        flags: Flags,
        type_parameters: ?[]const *Node,
        signature: *Node,
        body: ?*Node,
        arrow: ArrowKind = .none,
    };

    pub const Class = struct {
        name: *Node,
        decorators: []const *Node,
        flags: Flags,
        type_parameters: ?[]const *Node,
        extends: ?*Node,
        implements: ?[]const *Node,
        /// Index signatures among them, where asc keeps only the last, apart.
        members: []const *Node,
    };

    pub const ParameterKind = enum { default, optional, rest };
    pub const AssertionKind = enum { prefix, as, non_null, @"const" };
    /// `single`: `x => …`, without parentheses.
    pub const ArrowKind = enum { none, parenthesized, single };

    /// Calls `visit(context, child)` for each node directly under this one,
    /// in the order of the fields above.
    pub fn eachChild(node: *const Node, context: anytype, comptime visit: anytype) void {
        switch (node.data) {
            inline else => |*data| eachIn(data.*, context, visit),
        }
    }

    fn eachIn(value: anytype, context: anytype, comptime visit: anytype) void {
        const T = @TypeOf(value);
        if (T == *Node) return visit(context, value);
        switch (@typeInfo(T)) {
            .optional => if (value) |inner| eachIn(inner, context, visit),
            .pointer => |pointer| if (pointer.size == .slice and pointer.child != u8) {
                for (value) |item| eachIn(item, context, visit);
            },
            .@"struct" => if (T != Flags) {
                inline for (comptime std.meta.fieldNames(T)) |name| eachIn(@field(value, name), context, visit);
            },
            else => {},
        }
    }
};
