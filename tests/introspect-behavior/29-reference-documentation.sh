#!/bin/bash
# Behavioral handlers for the reference documentation the manifest carries
# (`documentation`, `hookEventCatalog`) and the value lists of --effort and
# --teammate-mode. The site renders `documentation` (tests/introspect-docs-object.jq),
# so a gap here is a gap on superinference.org/docs.

behave__documentation() {
  local fld missing d dim
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      dimensions)
        missing=$(jq -r '. as $m | [keys[] | select((($m.documentation.dimensions[.] // "") | length) < 12)] | join(", ")' "$BH_LIVE")
        [ -z "$missing" ] && bh_pass documentation dimensions "every one of the $(jq 'keys|length' "$BH_LIVE") dimensions is described" \
          || bh_fail documentation dimensions "dimensions without a description: $missing" ;;
      values)
        missing=""
        while IFS= read -r dim; do [ -z "$dim" ] && continue
          d=$(jq -r --arg d "$dim" '. as $m | [(.[$d] // [])[] | tostring | select((($m.documentation.values[$d][.] // "") | length) < 12)] | join(",")' "$BH_LIVE")
          [ -n "$d" ] && missing="$missing $dim:[$d]"
        done < <(jq -r '.documentation.values | keys[]' "$BH_LIVE")
        [ -z "$missing" ] && bh_pass documentation values "every value of each described list has a description" \
          || bh_fail documentation values "values without a description:$missing" ;;
      *) bh_fail documentation "$fld" "unknown documentation field" ;;
    esac
  done < <(bh_object_fields documentation)
}

behave__hookEventCatalog() {
  local ev obj
  while IFS= read -r ev; do [ -z "$ev" ] && continue
    obj=$(bh_item_obj hookEventCatalog "$ev")
    if jq -e --arg e "$ev" '(.summary // "" | length) > 0 and (.description // "" | length) > 0' <<<"$obj" >/dev/null \
       && jq -e --arg e "$ev" '.hookEvents | index($e)' "$BH_LIVE" >/dev/null; then
      bh_pass hookEventCatalog "$ev" "a hookEvents event, documented with when it fires and what its hook receives"
    else
      bh_fail hookEventCatalog "$ev" "missing from hookEvents, or without a summary/description: $obj"
    fi
  done < <(bh_list_items hookEventCatalog)
}

_doc_flag() {  # $@ = flags → "<exit> <stderr>" of a keyless --introspect run with them
  local err rc
  # shellcheck disable=SC2086
  err=$(timeout 60 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI "$@" --introspect 2>&1 >/dev/null); rc=$?
  printf '%s %s' "$rc" "$err"
}

behave__effortLevels() {
  local v r bad
  bad=$(_doc_flag --effort not-a-level)
  while IFS= read -r v; do [ -z "$v" ] && continue
    r=$(_doc_flag --effort "$v")
    if [ "${r%% *}" = 0 ] && [ "${bad%% *}" != 0 ] && grep -q -- "$v" <<<"$bad"; then
      bh_pass effortLevels "$v" "--effort $v is accepted, and an unknown level is rejected with $v among the choices"
    else
      bh_fail effortLevels "$v" "--effort $v → '$r'; unknown level → '$bad'"
    fi
  done < <(bh_list_items effortLevels)
}

behave__teammateModes() {
  local v r active
  while IFS= read -r v; do [ -z "$v" ] && continue
    case "$v" in
      auto|in-process)
        # shellcheck disable=SC2086
        active=$(timeout 60 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI --teammate-mode "$v" --introspect 2>/dev/null \
          | jq -r '.teammateMode | "\(.requested)/\(.active)"' 2>/dev/null)
        [ "$active" = "$v/in-process" ] && bh_pass teammateModes "$v" "--teammate-mode $v runs teammates in-process, as documented" \
          || bh_fail teammateModes "$v" "--teammate-mode $v reported '$active', expected '$v/in-process'" ;;
      *)
        r=$(_doc_flag --teammate-mode "$v")
        if [ "${r%% *}" != 0 ] && grep -qi "not supported yet" <<<"$r"; then
          bh_pass teammateModes "$v" "--teammate-mode $v is recognized and refused as not supported yet, as documented"
        else
          bh_fail teammateModes "$v" "--teammate-mode $v → '$r' (documented as recognized, not supported yet)"
        fi ;;
    esac
  done < <(bh_list_items teammateModes)
}
