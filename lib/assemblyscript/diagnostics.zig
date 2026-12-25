//! What asc's tokenizer, parser and compiler report, with asc's own numbers and
//! texts (TypeScript's for those below 100 and above 1000), so a problem
//! found here can be matched with the compiler's.
//!
//! Derived from AssemblyScript 0.28.21 (src/diagnosticMessages.json,
//! src/diagnostics.ts), Apache-2.0: see LICENSE-asc.txt and NOTICE.md.

const std = @import("std");

pub const Code = enum(u16) {
    not_implemented = 100,
    conversion_from_type_to_requires_an_explicit_cast = 200,
    type_cannot_be_changed_to_type = 202,
    operation_cannot_be_applied_to_type = 203,
    type_cannot_be_nullable = 204,
    invalid_regular_expression_flags = 209,
    decorator_is_not_valid_here = 212,
    duplicate_decorator = 213,
    optional_parameter_must_have_an_initializer = 215,
    optional_properties_are_not_supported = 219,
    expression_must_be_a_compile_time_constant = 220,
    must_be_a_value_between_inclusive = 222,
    must_be_a_power_of_two = 223,
    array_literal_expected = 227,
    keyword_cannot_be_used_here = 230,
    expression_does_not_compile_to_a_value_at_runtime = 234,
    literal_does_not_fit_into_i64_or_u64_types = 236,
    unterminated_string_literal = 1002,
    identifier_expected = 1003,
    expected = 1005,
    unexpected_token = 1012,
    a_rest_parameter_must_be_last_in_a_parameter_list = 1014,
    parameter_cannot_have_question_mark_and_initializer = 1015,
    a_required_parameter_cannot_follow_an_optional_parameter = 1016,
    modifier_cannot_appear_on_class_elements_of_this_kind = 1031,
    super_must_be_followed_by_an_argument_list_or_member_access = 1034,
    a_declare_modifier_cannot_be_used_in_an_already_ambient_context = 1038,
    initializers_are_not_allowed_in_ambient_contexts = 1039,
    modifier_cannot_be_used_here = 1042,
    a_rest_parameter_cannot_be_optional = 1047,
    a_rest_parameter_cannot_have_an_initializer = 1048,
    a_set_accessor_must_have_exactly_one_parameter = 1049,
    a_set_accessor_parameter_cannot_have_an_initializer = 1052,
    a_get_accessor_cannot_have_parameters = 1054,
    type_parameters_cannot_appear_on_a_constructor_declaration = 1092,
    type_annotation_cannot_appear_on_a_constructor_declaration = 1093,
    an_accessor_cannot_have_type_parameters = 1094,
    a_set_accessor_cannot_have_a_return_type_annotation = 1095,
    type_parameter_list_cannot_be_empty = 1098,
    type_argument_list_cannot_be_empty = 1099,
    a_continue_statement_can_only_be_used_within_an_enclosing_iteration_statement = 1104,
    a_break_statement_can_only_be_used_within_an_enclosing_iteration_or_switch_statement = 1105,
    a_return_statement_can_only_be_used_within_a_function_body = 1108,
    expression_expected = 1109,
    type_expected = 1110,
    an_export_assignment_cannot_have_modifiers = 1120,
    octal_literals_are_not_allowed_in_strict_mode = 1121,
    digit_expected = 1124,
    hexadecimal_digit_expected = 1125,
    unexpected_end_of_text = 1126,
    invalid_character = 1127,
    case_or_default_expected = 1130,
    type_argument_expected = 1140,
    string_literal_expected = 1141,
    const_declarations_must_be_initialized = 1155,
    unterminated_regular_expression_literal = 1161,
    interface_declaration_cannot_have_implements_clause = 1176,
    binary_digit_expected = 1177,
    octal_digit_expected = 1178,
    an_implementation_cannot_be_declared_in_ambient_contexts = 1183,
    the_variable_declaration_of_a_for_of_statement_cannot_have_an_initializer = 1190,
    an_extended_unicode_escape_value_must_be_between_0x0_and_0x10ffff_inclusive = 1198,
    unterminated_unicode_escape_sequence = 1199,
    decorators_are_not_valid_here = 1206,
    abstract_modifier_can_only_appear_on_a_class_method_or_property_declaration = 1242,
    method_cannot_have_an_implementation_because_it_is_marked_abstract = 1245,
    a_definite_assignment_assertion_is_not_permitted_in_this_context = 1255,
    declarations_with_initializers_cannot_also_have_definite_assignment_assertions = 1263,
    a_parameter_property_cannot_be_declared_using_a_rest_parameter = 1317,
    a_default_export_can_only_be_used_in_a_module = 1319,
    an_expression_of_type_cannot_be_tested_for_truthiness = 1345,
    an_identifier_or_keyword_cannot_immediately_follow_a_numeric_literal = 1351,
    duplicate_identifier = 2300,
    cannot_find_name = 2304,
    module_has_no_exported_member = 2305,
    type_is_not_generic = 2315,
    type_is_not_assignable_to_type = 2322,
    property_does_not_exist_on_type = 2339,
    cannot_invoke_an_expression_whose_type_lacks_a_call_signature = 2349,
    a_function_whose_declared_type_is_not_void_must_return_a_value = 2355,
    the_operand_of_an_increment_or_decrement_operator_must_be_a_variable_or_a_property_access = 2357,
    operator_cannot_be_applied_to_types_and = 2365,
    constructor_implementation_is_missing = 2390,
    function_implementation_is_missing_or_not_immediately_following_the_declaration = 2391,
    duplicate_function_implementation = 2393,
    individual_declarations_in_merged_declaration_must_be_all_exported_or_all_local = 2395,
    variable_used_before_its_declaration = 2448,
    cannot_redeclare_block_scoped_variable = 2451,
    variable_is_used_before_being_assigned = 2454,
    type_alias_circularly_references_itself = 2456,
    the_operator_cannot_be_applied_to_type = 2469,
    export_declaration_conflicts_with_exported_declaration_of = 2484,
    cannot_assign_to_because_it_is_a_constant_or_a_read_only_property = 2540,
    expected_arguments_but_got = 2554,
    expected_at_least_arguments_but_got = 2555,
    expected_type_arguments_but_got = 2558,
    namespace_can_only_have_declarations = 2695,
    required_type_parameters_may_not_follow_optional_type_parameters = 2706,
    file_not_found = 6054,
    numeric_separators_are_not_allowed_here = 6188,
    multiple_consecutive_numeric_separators_are_not_permitted = 6189,

    /// The message, `{0}` standing for the problem's argument.
    pub fn message(code: Code) []const u8 {
        return switch (code) {
            .not_implemented => "Not implemented: {0}",
            .conversion_from_type_to_requires_an_explicit_cast => "Conversion from type '{0}' to '{1}' requires an explicit cast.",
            .type_cannot_be_changed_to_type => "Type '{0}' cannot be changed to type '{1}'.",
            .operation_cannot_be_applied_to_type => "Operation '{0}' cannot be applied to type '{1}'.",
            .type_cannot_be_nullable => "Type '{0}' cannot be nullable.",
            .invalid_regular_expression_flags => "Invalid regular expression flags.",
            .decorator_is_not_valid_here => "Decorator '{0}' is not valid here.",
            .duplicate_decorator => "Duplicate decorator.",
            .optional_parameter_must_have_an_initializer => "Optional parameter must have an initializer.",
            .optional_properties_are_not_supported => "Optional properties are not supported.",
            .expression_must_be_a_compile_time_constant => "Expression must be a compile-time constant.",
            .must_be_a_value_between_inclusive => "'{0}' must be a value between '{1}' and '{2}' inclusive.",
            .must_be_a_power_of_two => "'{0}' must be a power of two.",
            .array_literal_expected => "Array literal expected.",
            .keyword_cannot_be_used_here => "'{0}' keyword cannot be used here.",
            .expression_does_not_compile_to_a_value_at_runtime => "Expression does not compile to a value at runtime.",
            .literal_does_not_fit_into_i64_or_u64_types => "Literal '{0}' does not fit into 'i64' or 'u64' types.",
            .unterminated_string_literal => "Unterminated string literal.",
            .identifier_expected => "Identifier expected.",
            .expected => "'{0}' expected.",
            .unexpected_token => "Unexpected token.",
            .a_rest_parameter_must_be_last_in_a_parameter_list => "A rest parameter must be last in a parameter list.",
            .parameter_cannot_have_question_mark_and_initializer => "Parameter cannot have question mark and initializer.",
            .a_required_parameter_cannot_follow_an_optional_parameter => "A required parameter cannot follow an optional parameter.",
            .modifier_cannot_appear_on_class_elements_of_this_kind => "'{0}' modifier cannot appear on class elements of this kind.",
            .super_must_be_followed_by_an_argument_list_or_member_access => "'super' must be followed by an argument list or member access.",
            .a_declare_modifier_cannot_be_used_in_an_already_ambient_context => "A 'declare' modifier cannot be used in an already ambient context.",
            .initializers_are_not_allowed_in_ambient_contexts => "Initializers are not allowed in ambient contexts.",
            .modifier_cannot_be_used_here => "'{0}' modifier cannot be used here.",
            .a_rest_parameter_cannot_be_optional => "A rest parameter cannot be optional.",
            .a_rest_parameter_cannot_have_an_initializer => "A rest parameter cannot have an initializer.",
            .a_set_accessor_must_have_exactly_one_parameter => "A 'set' accessor must have exactly one parameter.",
            .a_set_accessor_parameter_cannot_have_an_initializer => "A 'set' accessor parameter cannot have an initializer.",
            .a_get_accessor_cannot_have_parameters => "A 'get' accessor cannot have parameters.",
            .type_parameters_cannot_appear_on_a_constructor_declaration => "Type parameters cannot appear on a constructor declaration.",
            .type_annotation_cannot_appear_on_a_constructor_declaration => "Type annotation cannot appear on a constructor declaration.",
            .an_accessor_cannot_have_type_parameters => "An accessor cannot have type parameters.",
            .a_set_accessor_cannot_have_a_return_type_annotation => "A 'set' accessor cannot have a return type annotation.",
            .type_parameter_list_cannot_be_empty => "Type parameter list cannot be empty.",
            .type_argument_list_cannot_be_empty => "Type argument list cannot be empty.",
            .a_continue_statement_can_only_be_used_within_an_enclosing_iteration_statement => "A 'continue' statement can only be used within an enclosing iteration statement.",
            .a_break_statement_can_only_be_used_within_an_enclosing_iteration_or_switch_statement => "A 'break' statement can only be used within an enclosing iteration or switch statement.",
            .a_return_statement_can_only_be_used_within_a_function_body => "A 'return' statement can only be used within a function body.",
            .expression_expected => "Expression expected.",
            .type_expected => "Type expected.",
            .an_export_assignment_cannot_have_modifiers => "An export assignment cannot have modifiers.",
            .octal_literals_are_not_allowed_in_strict_mode => "Octal literals are not allowed in strict mode.",
            .digit_expected => "Digit expected.",
            .hexadecimal_digit_expected => "Hexadecimal digit expected.",
            .unexpected_end_of_text => "Unexpected end of text.",
            .invalid_character => "Invalid character.",
            .case_or_default_expected => "'case' or 'default' expected.",
            .type_argument_expected => "Type argument expected.",
            .string_literal_expected => "String literal expected.",
            .const_declarations_must_be_initialized => "'const' declarations must be initialized.",
            .unterminated_regular_expression_literal => "Unterminated regular expression literal.",
            .interface_declaration_cannot_have_implements_clause => "Interface declaration cannot have 'implements' clause.",
            .binary_digit_expected => "Binary digit expected.",
            .octal_digit_expected => "Octal digit expected.",
            .an_implementation_cannot_be_declared_in_ambient_contexts => "An implementation cannot be declared in ambient contexts.",
            .the_variable_declaration_of_a_for_of_statement_cannot_have_an_initializer => "The variable declaration of a 'for...of' statement cannot have an initializer.",
            .an_extended_unicode_escape_value_must_be_between_0x0_and_0x10ffff_inclusive => "An extended Unicode escape value must be between 0x0 and 0x10FFFF inclusive.",
            .unterminated_unicode_escape_sequence => "Unterminated Unicode escape sequence.",
            .decorators_are_not_valid_here => "Decorators are not valid here.",
            .abstract_modifier_can_only_appear_on_a_class_method_or_property_declaration => "'abstract' modifier can only appear on a class, method, or property declaration.",
            .method_cannot_have_an_implementation_because_it_is_marked_abstract => "Method '{0}' cannot have an implementation because it is marked abstract.",
            .a_definite_assignment_assertion_is_not_permitted_in_this_context => "A definite assignment assertion '!' is not permitted in this context.",
            .declarations_with_initializers_cannot_also_have_definite_assignment_assertions => "Declarations with initializers cannot also have definite assignment assertions.",
            .a_parameter_property_cannot_be_declared_using_a_rest_parameter => "A parameter property cannot be declared using a rest parameter.",
            .a_default_export_can_only_be_used_in_a_module => "A default export can only be used in a module.",
            .an_expression_of_type_cannot_be_tested_for_truthiness => "An expression of type '{0}' cannot be tested for truthiness.",
            .an_identifier_or_keyword_cannot_immediately_follow_a_numeric_literal => "An identifier or keyword cannot immediately follow a numeric literal.",
            .duplicate_identifier => "Duplicate identifier '{0}'.",
            .cannot_find_name => "Cannot find name '{0}'.",
            .module_has_no_exported_member => "Module '{0}' has no exported member '{1}'.",
            .type_is_not_generic => "Type '{0}' is not generic.",
            .type_is_not_assignable_to_type => "Type '{0}' is not assignable to type '{1}'.",
            .property_does_not_exist_on_type => "Property '{0}' does not exist on type '{1}'.",
            .cannot_invoke_an_expression_whose_type_lacks_a_call_signature => "Cannot invoke an expression whose type lacks a call signature. Type '{0}' has no compatible call signatures.",
            .a_function_whose_declared_type_is_not_void_must_return_a_value => "A function whose declared type is not 'void' must return a value.",
            .the_operand_of_an_increment_or_decrement_operator_must_be_a_variable_or_a_property_access => "The operand of an increment or decrement operator must be a variable or a property access.",
            .operator_cannot_be_applied_to_types_and => "Operator '{0}' cannot be applied to types '{1}' and '{2}'.",
            .constructor_implementation_is_missing => "Constructor implementation is missing.",
            .function_implementation_is_missing_or_not_immediately_following_the_declaration => "Function implementation is missing or not immediately following the declaration.",
            .duplicate_function_implementation => "Duplicate function implementation.",
            .individual_declarations_in_merged_declaration_must_be_all_exported_or_all_local => "Individual declarations in merged declaration '{0}' must be all exported or all local.",
            .variable_used_before_its_declaration => "Variable '{0}' used before its declaration.",
            .cannot_redeclare_block_scoped_variable => "Cannot redeclare block-scoped variable '{0}'",
            .variable_is_used_before_being_assigned => "Variable '{0}' is used before being assigned.",
            .type_alias_circularly_references_itself => "Type alias '{0}' circularly references itself.",
            .the_operator_cannot_be_applied_to_type => "The '{0}' operator cannot be applied to type '{1}'.",
            .export_declaration_conflicts_with_exported_declaration_of => "Export declaration conflicts with exported declaration of '{0}'.",
            .cannot_assign_to_because_it_is_a_constant_or_a_read_only_property => "Cannot assign to '{0}' because it is a constant or a read-only property.",
            .expected_arguments_but_got => "Expected {0} arguments, but got {1}.",
            .expected_at_least_arguments_but_got => "Expected at least {0} arguments, but got {1}.",
            .expected_type_arguments_but_got => "Expected {0} type arguments, but got {1}.",
            .namespace_can_only_have_declarations => "Namespace can only have declarations.",
            .required_type_parameters_may_not_follow_optional_type_parameters => "Required type parameters may not follow optional type parameters.",
            .file_not_found => "File '{0}' not found.",
            .numeric_separators_are_not_allowed_here => "Numeric separators are not allowed here.",
            .multiple_consecutive_numeric_separators_are_not_permitted => "Multiple consecutive numeric separators are not permitted.",
        };
    }
};

/// One problem, at a range of the source (bytes).
pub const Problem = struct {
    code: Code,
    start: u32,
    end: u32,
    /// What `{0}` in the message stands for: a fixed text, or a slice of
    /// the source.
    arg: []const u8 = "",
    /// `{1}` and `{2}`: only the compiler's (`lib/castle`) have them.
    more: [2][]const u8 = .{ "", "" },

    pub fn eql(a: Problem, b: Problem) bool {
        return a.code == b.code and a.start == b.start and a.end == b.end and std.mem.eql(u8, a.arg, b.arg) and
            std.mem.eql(u8, a.more[0], b.more[0]) and std.mem.eql(u8, a.more[1], b.more[1]);
    }

    pub fn format(problem: Problem, w: *std.Io.Writer) std.Io.Writer.Error!void {
        var rest = problem.code.message();
        while (std.mem.indexOfScalar(u8, rest, '{')) |at| {
            try w.writeAll(rest[0..at]);
            try w.writeAll(switch (rest[at + 1]) {
                '0' => problem.arg,
                else => |n| problem.more[n - '1'],
            });
            rest = rest[at + 3 ..];
        }
        try w.writeAll(rest);
    }
};

/// The problems found in one source, in the order found, each once: the
/// parser may read the same text again after stepping back (asc's emitter
/// drops repeats for the same reason).
pub const Problems = struct {
    gpa: std.mem.Allocator,
    list: std.ArrayList(Problem) = .empty,
    /// An allocation failed; the list is short.
    failed: bool = false,

    pub fn deinit(p: *Problems) void {
        p.list.deinit(p.gpa);
    }

    pub fn add(p: *Problems, problem: Problem) void {
        for (p.list.items) |it| if (it.eql(problem)) return;
        p.list.append(p.gpa, problem) catch {
            p.failed = true;
        };
    }
};
