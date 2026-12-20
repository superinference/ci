#!/bin/bash
# Behavioral handler for `searchBackend`: the ripgrep ami installs for itself. The released binary shows it
# through /doctor with ripgrep off PATH: with the default the check says ami installs it into the manifest's
# install dir on the first search; with the manifest's env knob off it says automatic install is off (naming the
# manifest's config key). Downloading, hash verification and the grep fallback need the network or a model, so
# the install itself is covered by the core tests that run it against a local mock release server.

_sb_doctor() {  # $1 = project dir, $2 = home, $3 = bin dir without rg, $4.. = extra env → the ripgrep /doctor check
  local proj="$1" home="$2" bin="$3"; shift 3
  # shellcheck disable=SC2086
  ( cd "$proj" && timeout 120 env -i PATH="$bin" HOME="$home" AMI_SANDBOX=off AI_API_KEY=x \
      AI_BASE_URL=http://127.0.0.1:9/v1 AI_MODEL=m "$@" $AMI --prompt hi --run-command /doctor \
      --max-turns 1 --output-format json 2>/dev/null ) \
    | jq -c '.runCommandResults[0].data.checks[]? | select(.name=="ripgrep")' 2>/dev/null
}

behave__searchBackend() {
  local root bin b path fld env_name config_key install_dir host on off problems
  root=$(mktemp -d -t bh-sb-XXXXXX); mkdir -p "$root/project" "$root/home" "$root/bin"; bin="$root/bin"
  for b in node env sh bash cat ls mkdir jq timeout git "${AMI%% *}"; do
    path=$(command -v "$b" 2>/dev/null) && [ -x "$path" ] && ln -sf "$path" "$bin/$(basename "$path")"
  done
  env_name=$(jq -r '.searchBackend.ripgrep.autoInstall.env' "$BH_LIVE")
  config_key=$(jq -r '.searchBackend.ripgrep.autoInstall.configKey' "$BH_LIVE")
  install_dir=$(jq -r '.searchBackend.ripgrep.autoInstall.installDir' "$BH_LIVE")
  case "$(uname -s)" in Linux) host=linux ;; Darwin) host=darwin ;; *) host=win32 ;; esac
  case "$(uname -m)" in x86_64|amd64) host="$host-x64" ;; aarch64|arm64) host="$host-arm64" ;; *) host="$host-$(uname -m)" ;; esac

  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      ripgrep)
        on=$(_sb_doctor "$root/project" "$root/home" "$bin")
        off=$(_sb_doctor "$root/project" "$root/home" "$bin" "$env_name=0")
        problems=""
        [ "$(jq -r '.searchBackend.ripgrep.autoInstall.default' "$BH_LIVE")" = true ] || problems="$problems default-not-on"
        grep -qF "AMI installs it into $install_dir on the first search" <<<"$(jq -r .detail <<<"$on")" \
          || problems="$problems default-says-'$(jq -r '.detail[0:80]' <<<"$on")'"
        grep -qF "$config_key is off" <<<"$(jq -r .detail <<<"$off")" \
          || problems="$problems $env_name=0-says-'$(jq -r '.detail[0:80]' <<<"$off")'"
        grep -qF "$env_name=0" <<<"$(jq -r '.fix // ""' <<<"$off")" || problems="$problems fix-lacks-$env_name"
        jq -e --arg h "$host" '.searchBackend.ripgrep.autoInstall.platforms | index($h) != null' "$BH_LIVE" >/dev/null \
          || problems="$problems host-$host-not-in-platforms"
        [ -z "$problems" ] \
          && bh_pass searchBackend "$fld" "/doctor says ami installs ripgrep into $install_dir by default, reports it off with $env_name=0 (naming $config_key), and the manifest covers this host ($host)" \
          || bh_fail searchBackend "$fld" "ripgrep auto-install is not reported as the manifest says:$problems" ;;
      *)
        bh_fail searchBackend "$fld" "no behavior check for this field — add one to tests/introspect-behavior/31-search-backend.sh" ;;
    esac
  done < <(bh_object_fields searchBackend)
  rm -rf "$root"
}
