package lsp

Diagnostic_Severity :: enum {
	Error       = 1,
	Warning     = 2,
	Information = 3,
	Hint        = 4,
}

Diagnostic_Tag :: enum {
	Unnecessary = 1,
	Deprecated  = 2,
}

Diagnostic :: struct {
	range:               Range,
	severity:            Maybe(Diagnostic_Severity) `json:"severity,omitempty"`,
	source:              string `json:"source,omitempty"`,
	message:             string,
	tags:                []Diagnostic_Tag `json:"tags,omitempty"`,
	related_information: []Related_Information `json:"relatedInformation,omitempty"`,
}

Related_Information :: struct {
	location: Location,
	message:  string,
}

Publish_Diagnostics_Params :: struct {
	uri:         string,
	version:     Maybe(int) `json:"version,omitempty"`,
	diagnostics: []Diagnostic,
}
