#!/bin/bash
# Behavioral handler for `lspInstallHintPlatforms`: the platforms ami can print a language-server install hint for.
# The hint text depends on the platform the process runs on, so a binary shows only its own platform's hint;
# the other platforms' hints come from a pure function the core tests call with each platform in turn.

behave__lspInstallHintPlatforms() {
  local item
  while IFS= read -r item; do [ -z "$item" ] && continue
    case "$item" in
      linux|darwin|win32)
        bh_delegated lspInstallHintPlatforms "$item" "the hint for $item is printed only when ami runs on $item; the platform-parameterised hint builder is covered by core/core/test/lsp-install-hints.test.ts" ;;
      *)
        bh_fail lspInstallHintPlatforms "$item" "no behavior check for this platform — add one to tests/introspect-behavior/34-lsp-install-hint-platforms.sh" ;;
    esac
  done < <(bh_list_items lspInstallHintPlatforms)
}
