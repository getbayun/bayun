// SPDX-License-Identifier: MPL-2.0
{{flutter_js}}
{{flutter_build_config}}

// Letters that our font doesn't have. Without this Flutter asks Google (ADR-0087).
_flutter.loader.load({ config: { fontFallbackBaseUrl: "fonts/" } });
