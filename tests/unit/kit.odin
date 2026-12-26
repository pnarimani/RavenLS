package unit_tests

import "../testkit"

when ODIN_OS == .Windows {
	OTHER_BUILD_TAG :: "linux"
} else {
	OTHER_BUILD_TAG :: "windows"
}

expect_completion_edit :: testkit.expect_completion_edit
expect_command_fix :: testkit.expect_command_fix
expect_completions :: testkit.expect_completions
expect_declaration :: testkit.expect_declaration
expect_definition :: testkit.expect_definition
expect_definition_in_library :: testkit.expect_definition_in_library
expect_diagnostics :: testkit.expect_diagnostics
expect_accepted_hints :: testkit.expect_accepted_hints
expect_formatting :: testkit.expect_formatting
expect_formatting_after_typing :: testkit.expect_formatting_after_typing
expect_highlights :: testkit.expect_highlights
expect_hint_detail :: testkit.expect_hint_detail
expect_hint_target :: testkit.expect_hint_target
expect_hint_style :: testkit.expect_hint_style
expect_hints :: testkit.expect_hints
expect_inactive :: testkit.expect_inactive
expect_hover :: testkit.expect_hover
expect_library_references :: testkit.expect_library_references
expect_first_completions :: testkit.expect_first_completions
expect_completion_item :: testkit.expect_completion_item
expect_completion_list :: testkit.expect_completion_list
expect_completions_while_typing :: testkit.expect_completions_while_typing
expect_folds :: testkit.expect_folds
expect_links :: testkit.expect_links
expect_no_code_action :: testkit.expect_no_code_action
expect_offered_fixes :: testkit.expect_offered_fixes
expect_no_completions :: testkit.expect_no_completions
expect_no_diagnostics :: testkit.expect_no_diagnostics
expect_no_definition :: testkit.expect_no_definition
expect_no_formatting :: testkit.expect_no_formatting
expect_no_hover :: testkit.expect_no_hover
expect_no_hover_text :: testkit.expect_no_hover_text
expect_signatures :: testkit.expect_signatures
expect_no_signatures :: testkit.expect_no_signatures
expect_signature_documentation :: testkit.expect_signature_documentation
expect_no_references :: testkit.expect_no_references
expect_no_type_definition :: testkit.expect_no_type_definition
expect_quick_fix :: testkit.expect_quick_fix
expect_refactoring :: testkit.expect_refactoring
expect_references :: testkit.expect_references
expect_references_without_declaration :: testkit.expect_references_without_declaration
expect_refused_refactoring :: testkit.expect_refused_refactoring
expect_rename :: testkit.expect_rename
expect_refused_rename :: testkit.expect_refused_rename
expect_no_rename_here :: testkit.expect_no_rename_here
expect_prepared_rename :: testkit.expect_prepared_rename
expect_resolution :: testkit.expect_resolution
expect_selections :: testkit.expect_selections
expect_source_action :: testkit.expect_source_action
expect_symbol_search :: testkit.expect_symbol_search
expect_symbols :: testkit.expect_symbols
expect_announced_tokens :: testkit.expect_announced_tokens
expect_no_refresh :: testkit.expect_no_refresh
expect_range_tokens :: testkit.expect_range_tokens
expect_token_delta :: testkit.expect_token_delta
expect_refresh :: testkit.expect_refresh
expect_tokens :: testkit.expect_tokens
expect_type_definition :: testkit.expect_type_definition
start_indexed_server :: testkit.start_indexed_server
start_server :: testkit.start_server
stop_server :: testkit.stop_server
type_in_editor :: testkit.type_in_editor
