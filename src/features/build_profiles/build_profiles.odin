package build_profiles

import "../../compiler"
import "../../lsp"
import "../../request"

FEATURE := request.Feature {
	methods = METHODS,
}

@(private)
METHODS := []request.Method{request.method("ravenls/buildProfiles", list_profiles)}

@(private)
Nothing :: struct {}

@(private)
list_profiles :: proc(ctx: ^request.Context, params: Nothing) -> []lsp.Build_Profile {
	settings := ctx.view.settings
	executable := compiler.executable_of(settings)
	profiles := make([]lsp.Build_Profile, len(settings.builds))
	for build, i in settings.builds {
		release := compiler.build_product(settings, build, false)
		debug := compiler.build_product(settings, build, true)
		profiles[i] = {
			name              = settings.configurations[build.configuration].profile,
			is_default        = build.is_default,
			compiler          = executable if executable != "" else "odin",
			arguments         = release.arguments,
			output            = release.output,
			debug_arguments   = debug.arguments,
			debug_output      = debug.output,
			program_arguments = build.args,
			cwd               = build.cwd,
			directory         = build.directory,
			runnable          = compiler.can_run(settings, build),
		}
	}
	return profiles
}
