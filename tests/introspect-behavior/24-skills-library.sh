#!/bin/bash
# Behavioral handler for the core skills library baked into the build under test.
# ci tests the artifact alone (it never reads the ui source): a library was found, its
# skill count matches the core-tier skills the manifest lists, and the hash is a sha256.
# Exact equality with the ui skills/ is the ui repo's pre-release gate
# (scripts/check-core-skills.mjs, run in its CI on the bundle and the binary).

# ── KIND 3: object dimension — each field must reflect the loaded library. ──
behave__bundledSkillsLibrary() {
  local fld val core_n
  core_n=$(jq '[.skills[]? | select(.tier == "core")] | length' "$BH_LIVE")
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -c '.bundledSkillsLibrary["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      found)
        if [ "$val" = "true" ]; then bh_pass bundledSkillsLibrary "$fld" "a bundled core skills library ships with the build"
        else bh_fail bundledSkillsLibrary "$fld" "no bundled skills library found — the build ships no core skills"; fi ;;
      skillCount)
        if [ "$val" != "null" ] && [ "$val" -gt 0 ] 2>/dev/null && [ "$val" = "$core_n" ]; then
          bh_pass bundledSkillsLibrary "$fld" "$val skills shipped = $core_n core-tier skills loaded"
        else bh_fail bundledSkillsLibrary "$fld" "library holds $val skills but $core_n load from the core tier"; fi ;;
      contentHash)
        if echo "$val" | grep -qE '^"[0-9a-f]{64}"$'; then bh_pass bundledSkillsLibrary "$fld" "sha256 content fingerprint of the baked library"
        else bh_fail bundledSkillsLibrary "$fld" "content hash missing or malformed: $val"; fi ;;
      description)
        if [ "$val" != "null" ] && [ "$val" != '""' ]; then bh_pass bundledSkillsLibrary "$fld" "described"
        else bh_fail bundledSkillsLibrary "$fld" "no description"; fi ;;
      *)
        bh_untestable bundledSkillsLibrary "$fld" "new field — add an assertion" ;;
    esac
  done < <(bh_object_fields bundledSkillsLibrary)
}
