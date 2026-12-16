# shellcheck shell=bash
#
# apigee proxy|sharedflow <verb>  — API proxy and shared flow bundles.
# Both resources share one implementation; $1 of every function is the
# resource label ("proxy" or "sharedflow").

BUNDLE_VERBS="list revisions latest deployed stale export download import deploy push undeploy delete delete-revision clean-revisions compare"
PROXY_ONLY_VERBS="openapi"

# shellcheck disable=SC2086
proxy_verbs() { printf '%s\n' $BUNDLE_VERBS $PROXY_ONLY_VERBS; }
# shellcheck disable=SC2086
sharedflow_verbs() { printf '%s\n' $BUNDLE_VERBS; }
proxy_help() { bundle_help proxy "${1:-}"; }
sharedflow_help() { bundle_help sharedflow "${1:-}"; }
proxy_main() { bundle_main proxy "$@"; }
sharedflow_main() { bundle_main sharedflow "$@"; }

bundle_collection() {
  if [[ "$1" == proxy ]]; then printf 'apis\n'; else printf 'sharedflows\n'; fi
}

bundle_dir_name() {
  if [[ "$1" == proxy ]]; then printf 'apiproxy\n'; else printf 'sharedflowbundle\n'; fi
}

bundle_help() {
  local label="$1" verb="${2:-}" noun nouns article
  if [[ "$label" == proxy ]]; then
    noun="API proxy" nouns="API proxies" article="an"
  else
    noun="shared flow" nouns="shared flows" article="a"
  fi
  case "$verb" in
    "")
      cat <<EOF
Usage: apigee $label <verb> [options]

Verbs:
  list                         List $nouns in the organization
  revisions NAME               List revisions of $article $noun
  latest NAME                  Print the newest revision number
  deployed NAME [--all-envs]   Print revision(s) deployed in --env (or every env)
  stale [--include-undeployed] List $nouns whose deployed revision is older than the latest
  download NAME [REV]          Download a revision bundle (.zip)
  export [--dir DIR]           Download the latest revision of every $noun
  import NAME ZIP|DIR          Import a bundle as a new revision
  deploy NAME REV|--latest     Deploy a revision to --env
  push NAME [ZIP|DIR]          Import a local bundle and deploy it to --env
  undeploy NAME [REV]          Undeploy from --env (default: whatever is deployed)
  delete-revision NAME REV...  Delete revisions (ranges like 3-7 allowed)
  clean-revisions NAME...|--all  Delete old undeployed revisions (keeps newest N)
  compare NAME [A [B]]         Diff two revisions, or a revision and a local dir$(if [[ "$label" == proxy ]]; then printf '\n  openapi NAME [REV]           Generate an OpenAPI 2.0/3.0 spec from a proxy bundle'; fi)

Run 'apigee $label <verb> --help' for details.
EOF
      ;;
    list) printf 'Usage: apigee %s list\n\nList all %s in the organization, one per line.\n' "$label" "$nouns" ;;
    revisions) printf 'Usage: apigee %s revisions NAME\n\nList revision numbers of NAME in ascending order.\n' "$label" ;;
    latest) printf 'Usage: apigee %s latest NAME\n\nPrint the highest revision number of NAME.\n' "$label" ;;
    deployed)
      cat <<EOF
Usage: apigee $label deployed NAME [--all-envs]

Print revisions of NAME deployed in the current environment (--env), or
"environment revision" pairs for every environment with --all-envs.
EOF
      ;;
    stale)
      cat <<EOF
Usage: apigee $label stale [--include-undeployed]

List every $noun whose newest deployed revision in --env is older than its latest
revision, as "NAME (latest: L, deployed: D)". --include-undeployed also lists
those with no deployment in --env ("deployed: none").
EOF
      ;;
    export)
      cat <<EOF
Usage: apigee $label export [--dir DIR]

Download the latest revision of every $noun to DIR (default .) as NAME-revN.zip.
EOF
      ;;
    download)
      cat <<EOF
Usage: apigee $label download NAME [REV] [--latest | --deployed] [-o FILE]

Download a revision bundle. Defaults to the latest revision; --deployed picks
the revision deployed in --env. Output defaults to ./NAME-revREV.zip.
EOF
      ;;
    import)
      cat <<EOF
Usage: apigee $label import NAME ZIP|DIR [--validate]

Import a bundle as a new revision. DIR may be a directory containing
$(bundle_dir_name "$label")/ or the $(bundle_dir_name "$label") directory itself (it is zipped for you).
Prints the new revision number. Mutating: asks for confirmation unless --yes.
EOF
      ;;
    deploy)
      cat <<EOF
Usage: apigee $label deploy NAME (REV | --latest) [--no-override] [--service-account EMAIL | --no-service-account]

Deploy a revision to --env. By default override=true so the new revision
replaces the currently deployed one without downtime.

On Apigee X/hybrid, when neither --service-account nor --no-service-account is
given, deploy reuses the service account of the active deployment in --env, or
attaches \$APIGEE_SERVICE_ACCOUNT when the bundle uses Google-authenticated
policies (CloudLogging, GoogleAccessToken, GoogleIDToken, callouts, Vertex AI).
Mutating: asks for confirmation unless --yes.
EOF
      ;;
    push)
      local default_subdir
      if [[ "$label" == proxy ]]; then default_subdir="apiproxies/NAME"; else default_subdir="sharedflows/NAME"; fi
      cat <<EOF
Usage: apigee $label push NAME [ZIP|DIR] [--validate] [--no-override] [--service-account EMAIL | --no-service-account]

Zip (if DIR), import as a new revision, and deploy to --env in one step.
When ZIP|DIR is omitted, searches the current directory for $article $noun
checkout (./$default_subdir, ./NAME, ./$(bundle_dir_name "$label"), or ./NAME.zip).
Resolves the runtime service account on Apigee X/hybrid the same way as deploy.
Mutating: asks for confirmation once unless --yes.
EOF
      ;;
    undeploy)
      cat <<EOF
Usage: apigee $label undeploy NAME [REV]

Undeploy REV (default: every revision deployed in --env).
Mutating: asks for confirmation unless --yes.
EOF
      ;;
    delete)
      admin_help "$label" delete
      ;;
    delete-revision)
      cat <<EOF
Usage: apigee $label delete-revision NAME REV [REV|A-B ...]

Delete one or more revisions. Ranges (3-7) are expanded. Revisions deployed
in any environment are skipped. Mutating: asks for confirmation unless --yes.
EOF
      ;;
    clean-revisions)
      cat <<EOF
Usage: apigee $label clean-revisions (NAME... | --all) [--keep N]

Delete revisions that are neither among the newest N (default 5) nor deployed
in any environment. Use --dry-run to preview. Mutating: asks for confirmation
unless --yes.
EOF
      ;;
    compare)
      cat <<EOF
Usage: apigee $label compare NAME [REV_A [REV_B]]
       apigee $label compare NAME [REV] --dir LOCAL_DIR

Recursive diff of two revisions (default: latest vs. the one deployed in
--env), or of a revision (default: deployed in --env, else latest) and a local
source directory. Exit status: 0 identical, 1 different.
EOF
      ;;
    openapi)
      [[ "$label" == proxy ]] || apigee_die "unknown $label verb '$verb' (see 'apigee $label --help')"
      cat <<EOF
Usage: apigee proxy openapi NAME [REV] [--latest | --deployed] [-e URL] [-o FILE | -d DIR] [--openapi 2.0|3.0]
       apigee proxy openapi [NAME] (--dir LOCAL_DIR | --bundle ZIP) [-e URL] [-o FILE | -d DIR] [--openapi 2.0|3.0]

Generate an OpenAPI 2.0 (Swagger, default) or 3.0.3 (--openapi 3.0 / --oas3)
JSON specification from an API proxy bundle.

Without --dir or --bundle, downloads the revision bundle (default: latest, or
--deployed in --env) using the active platform configuration. Output defaults
to ./NAME-openapi.json (use -o - for stdout, or -d DIR for per-ProxyEndpoint
files). Read-only against Apigee.
EOF
      ;;
    *) apigee_die "unknown $label verb '$verb' (see 'apigee $label --help')" ;;
  esac
}

bundle_path() {
  local label="$1" name="$2"
  printf '%s/%s/%s\n' "$(apigee_org_path)" "$(bundle_collection "$label")" "$(apigee_urlencode "$name")"
}

bundle_env_path() {
  local label="$1" name="$2"
  printf '%s/%s/%s\n' "$(apigee_env_path)" "$(bundle_collection "$label")" "$(apigee_urlencode "$name")"
}

bundle_require_name() {
  [[ -n "${2:-}" ]] || apigee_die "missing NAME (see 'apigee $1 ${3:-} --help')"
  [[ "$2" != -* ]] || apigee_die "unknown option $2 (see 'apigee $1 ${3:-} --help')"
}

bundle_list() {
  local label="$1" body
  body="$(apigee_get "$(apigee_org_path)/$(bundle_collection "$label")")" || exit 1
  printf '%s' "$body" | apigee_json names | sort
}

bundle_revisions() {
  local label="$1" name="$2" body
  body="$(apigee_get "$(bundle_path "$label" "$name")/revisions")" || exit 1
  printf '%s' "$body" | apigee_json names | sort -n
}

bundle_latest() {
  local label="$1" name="$2" revs
  revs="$(bundle_revisions "$label" "$name")" || exit 1
  [[ -n "$revs" ]] || apigee_die "$label '$name' has no revisions"
  printf '%s\n' "$revs" | tail -n 1
}

bundle_deployed_env() {
  local label="$1" name="$2" body
  body="$(apigee_get "$(bundle_env_path "$label" "$name")/deployments" --ok 400,404)" || exit 1
  case "$(apigee_last_status)" in
    400 | 404) return 0 ;;
  esac
  printf '%s' "$body" | apigee_json deployed-revs | sort -n
}

bundle_deployed_all() {
  local label="$1" name="$2" body
  body="$(apigee_get "$(bundle_path "$label" "$name")/deployments" --ok 400,404)" || exit 1
  case "$(apigee_last_status)" in
    400 | 404) return 0 ;;
  esac
  printf '%s' "$body" | apigee_json deployed-all
}

bundle_deployed() {
  local label="$1" name="" all=false
  shift
  while (($#)); do
    case "$1" in
      --all-envs) all=true; shift ;;
      -*) apigee_die "unknown option $1" ;;
      *)
        [[ -z "$name" ]] || apigee_die "unexpected argument '$1' (see 'apigee $label deployed --help')"
        name="$1"
        shift
        ;;
    esac
  done
  bundle_require_name "$label" "$name" deployed
  if [[ "$all" == true ]]; then
    bundle_deployed_all "$label" "$name"
  else
    bundle_deployed_env "$label" "$name"
  fi
}

bundle_stale() {
  local label="$1" undeployed=false name latest deployed
  shift
  while (($#)); do
    case "$1" in
      --include-undeployed) undeployed=true; shift ;;
      *) apigee_die "unknown option $1 (see 'apigee $label stale --help')" ;;
    esac
  done
  while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    latest="$(bundle_latest "$label" "$name")" || continue
    deployed="$(bundle_deployed_env "$label" "$name" | tail -n 1)"
    if [[ -z "$deployed" ]]; then
      [[ "$undeployed" == true ]] && printf '%s (latest: %s, deployed: none)\n' "$name" "$latest"
    elif ((deployed < latest)); then
      printf '%s (latest: %s, deployed: %s)\n' "$name" "$latest" "$deployed"
    fi
  done < <(bundle_list "$label")
  return 0
}

# Expand "3 5-7 9..10" into one revision per line.
bundle_expand_revs() {
  local spec a b i
  for spec in "$@"; do
    if [[ "$spec" =~ ^([0-9]+)(-|\.\.)([0-9]+)$ ]]; then
      a="${BASH_REMATCH[1]}"
      b="${BASH_REMATCH[3]}"
      ((a <= b)) || apigee_die "bad revision range '$spec'"
      for ((i = a; i <= b; i++)); do printf '%s\n' "$i"; done
    elif [[ "$spec" =~ ^[0-9]+$ ]]; then
      printf '%s\n' "$spec"
    else
      apigee_die "bad revision '$spec'"
    fi
  done
}

bundle_download_to() {
  local label="$1" name="$2" rev="$3" out="$4"
  # bundles can hold credentials in policies; keep the file private
  (umask 077 && apigee_request GET "$(bundle_path "$label" "$name")/revisions/$rev?format=bundle" \
    --accept '*/*' --output "$out") || apigee_die "download of $label $name revision $rev failed"
}

bundle_download() {
  local label="$1" name="" rev="" mode=latest out=""
  shift
  while (($#)); do
    case "$1" in
      --latest) mode=latest; shift ;;
      --deployed) mode=deployed; shift ;;
      -o | --output) out="$2"; shift 2 ;;
      -*) apigee_die "unknown option $1" ;;
      *) if [[ -z "$name" ]]; then name="$1"; else rev="$1"; fi; shift ;;
    esac
  done
  bundle_require_name "$label" "$name" download
  if [[ -z "$rev" ]]; then
    if [[ "$mode" == deployed ]]; then
      rev="$(bundle_deployed_env "$label" "$name" | tail -n 1)"
      [[ -n "$rev" ]] || apigee_die "$label '$name' is not deployed in $(apigee_env)"
    else
      rev="$(bundle_latest "$label" "$name")" || exit 1
    fi
  fi
  out="${out:-./$name-rev$rev.zip}"
  bundle_download_to "$label" "$name" "$rev" "$out"
  apigee_info "downloaded $label $name revision $rev to $out"
}

bundle_zip_dir() {
  local label="$1" dir="$2" zipfile="$3" sub abs_dir
  sub="$(bundle_dir_name "$label")"
  apigee_have zip || apigee_die "zip is required to import a directory"
  [[ "$zipfile" == /* ]] || zipfile="$PWD/$zipfile"
  abs_dir="$(CDPATH='' cd "$dir" 2>/dev/null && pwd)" || apigee_die "no such directory: $dir"
  if [[ -d "$abs_dir/$sub" ]]; then
    (cd "$abs_dir" && zip -qr "$zipfile" "$sub" -x '*.DS_Store')
  elif [[ "$(basename "$abs_dir")" == "$sub" ]]; then
    (cd "$abs_dir/.." && zip -qr "$zipfile" "$sub" -x '*.DS_Store')
  else
    apigee_die "$dir does not contain $sub/"
  fi
}

bundle_resolve_source() {
  local label="$1" name="$2" sub c cur_base
  sub="$(bundle_dir_name "$label")"
  if [[ "$label" == proxy ]]; then
    for c in "./apiproxies/$name" "./proxies/$name" "./apis/$name" "./$name"; do
      [[ -d "$c/$sub" ]] && { printf '%s\n' "$c"; return 0; }
    done
  else
    for c in "./sharedflows/$name" "./sharedflow/$name" "./$name"; do
      [[ -d "$c/$sub" ]] && { printf '%s\n' "$c"; return 0; }
    done
  fi
  if [[ -d "./$sub" ]]; then
    printf '.\n'
    return 0
  fi
  cur_base="$(basename "$PWD")"
  if [[ "$cur_base" == "$sub" ]]; then
    printf '.\n'
    return 0
  fi
  if [[ -f "./$name.zip" ]]; then
    printf './%s.zip\n' "$name"
    return 0
  fi
  apigee_die "missing ZIP or DIR (could not find $label '$name' in current directory; pass ZIP|DIR)"
}

# Prints the first XML policy/target element that requires a GCP runtime
# service account on Apigee X, ignoring XML comments; exits 1 if none found.
_bundle_xml_first_gcp_tag() {
  local cleaned tag
  cleaned="$(awk '
    { buf = buf "\n" $0 }
    END {
      while (match(buf, /<!--/)) {
        pre = substr(buf, 1, RSTART - 1)
        rest = substr(buf, RSTART + 4)
        if (match(rest, /-->/)) {
          buf = pre substr(rest, RSTART + 3)
        } else {
          buf = pre
          break
        }
      }
      print buf
    }
  ')"
  tag="$(printf '%s\n' "$cleaned" | grep -Eo '<[[:space:]]*(CloudLogging|GoogleAccessToken|GoogleIDToken|ExternalCallout|ExtensionCallout|SemanticCacheLookup|SemanticCachePopulate|SanitizeUserPrompt|SanitizeModelResponse)([[:space:]/>]|$)' | head -n 1 | sed -E 's/^<[[:space:]]*//; s/[[:space:]/>].*$//')" || true
  if [[ -z "$tag" ]]; then
    tag="$(printf '%s\n' "$cleaned" | grep -Eo '<[[:space:]]*Authentication([[:space:]/>]|$)' | head -n 1 | sed -E 's/^<[[:space:]]*//; s/[[:space:]/>].*$//')" || true
  fi
  [[ -n "$tag" ]] && printf '%s\n' "$tag"
}

bundle_detect_gcp_auth_policy() {
  local target="$1"
  [[ -n "$target" && -e "$target" ]] || return 1
  if apigee_have python3 && [[ "${APIGEE_XML_ENGINE:-auto}" != shell ]]; then
    python3 - "$target" <<'PY'
import os, re, sys, zipfile

SPECIFIC_RE = re.compile(
    r"<\s*(CloudLogging|GoogleAccessToken|GoogleIDToken|ExternalCallout|"
    r"ExtensionCallout|SemanticCacheLookup|SemanticCachePopulate|"
    r"SanitizeUserPrompt|SanitizeModelResponse)(?:[\s/>]|$)"
)
AUTH_RE = re.compile(r"<\s*(Authentication)(?:[\s/>]|$)")
COMMENT_RE = re.compile(r"<!--.*?-->", re.S)

def check_xml(text):
    cleaned = COMMENT_RE.sub("", text)
    m = SPECIFIC_RE.search(cleaned) or AUTH_RE.search(cleaned)
    return m.group(1) if m else None

target = sys.argv[1]
fallback = None
if os.path.isdir(target):
    for dp, _, fns in sorted(os.walk(target)):
        for fn in sorted(fns):
            if fn.lower().endswith(".xml"):
                try:
                    with open(os.path.join(dp, fn), "r", encoding="utf-8", errors="ignore") as f:
                        cleaned = COMMENT_RE.sub("", f.read())
                except OSError:
                    continue
                m = SPECIFIC_RE.search(cleaned)
                if m:
                    print(m.group(1))
                    sys.exit(0)
                if fallback is None:
                    ma = AUTH_RE.search(cleaned)
                    if ma:
                        fallback = ma.group(1)
elif os.path.isfile(target):
    try:
        with zipfile.ZipFile(target, "r") as zf:
            for name in sorted(zf.namelist()):
                if name.lower().endswith(".xml") and not name.endswith("/"):
                    cleaned = COMMENT_RE.sub("", zf.read(name).decode("utf-8", errors="ignore"))
                    m = SPECIFIC_RE.search(cleaned)
                    if m:
                        print(m.group(1))
                        sys.exit(0)
                    if fallback is None:
                        ma = AUTH_RE.search(cleaned)
                        if ma:
                            fallback = ma.group(1)
    except (zipfile.BadZipFile, OSError):
        sys.exit(1)
if fallback:
    print(fallback)
    sys.exit(0)
sys.exit(1)
PY
    return $?
  fi
  if [[ -d "$target" ]]; then
    find "$target" -type f \( -name '*.xml' -o -name '*.XML' \) -exec cat {} + 2>/dev/null | _bundle_xml_first_gcp_tag
  elif [[ -f "$target" ]] && apigee_have unzip; then
    unzip -tq "$target" >/dev/null 2>&1 || return 1
    local udir rc=0
    udir="$(apigee_tmpdir)/xmlcheck.$$"
    mkdir -p "$udir"
    unzip -qo "$target" -d "$udir" 2>/dev/null || { rm -rf "$udir"; return 1; }
    find "$udir" -type f \( -name '*.xml' -o -name '*.XML' \) -exec cat {} + 2>/dev/null | _bundle_xml_first_gcp_tag || rc=$?
    rm -rf "$udir"
    return "$rc"
  else
    return 1
  fi
}

# Prints the service account email of NAME's active deployment in ENV, or nothing.
bundle_active_service_account() {
  local label="$1" name="$2" env="${3:-$(apigee_env)}" body line rev best_rev=-1 best_sa="" sa
  apigee_token >/dev/null || exit 1
  body="$(apigee_get "$(apigee_org_path)/environments/$(apigee_urlencode "$env")/$(bundle_collection "$label")/$(apigee_urlencode "$name")/deployments" --ok 400,404 2>/dev/null)" || return 0
  case "$(apigee_last_status)" in
    400 | 404) return 0 ;;
  esac
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    rev="$(printf '%s' "$line" | apigee_json get revision)"
    sa="$(printf '%s' "$line" | apigee_json get serviceAccount | sed 's|.*/serviceAccounts/||')"
    if [[ "$rev" =~ ^[0-9]+$ ]] && ((rev >= best_rev)); then
      best_rev="$rev"
      best_sa="$sa"
    fi
  done <<EOF
$(printf '%s' "$body" | apigee_json items deployments)
EOF
  if [[ -z "$best_sa" && "$best_rev" -ge 0 ]]; then
    best_sa="$(bundle_source_service_account "$label" "$name" "$best_rev" "$env")"
  fi
  [[ -n "$best_sa" ]] && printf '%s\n' "$best_sa"
  return 0
}

# Resolves the runtime service account to attach when deploying NAME to --env.
#   bundle_resolve_deploy_sa LABEL NAME MODE EXPLICIT_SA [LOCAL_BUNDLE] [REV]
bundle_resolve_deploy_sa() {
  local label="$1" name="$2" mode="$3" explicit_sa="${4:-}" local_src="${5:-}" rev="${6:-}"
  case "$mode" in
    explicit)
      [[ -n "$explicit_sa" ]] || apigee_die "--service-account needs an EMAIL"
      apigee_require_platform x "--service-account"
      printf '%s\n' "$explicit_sa"
      return 0
      ;;
    none)
      return 0
      ;;
  esac
  [[ "$APIGEE_KIND" == x ]] || return 0
  local env active_sa
  env="$(apigee_env)" || exit 1
  active_sa="$(bundle_active_service_account "$label" "$name" "$env")"
  if [[ -n "$active_sa" ]]; then
    apigee_info "using service account from active deployment in $env: $active_sa"
    printf '%s\n' "$active_sa"
    return 0
  fi
  [[ -n "${APIGEE_SERVICE_ACCOUNT:-}" ]] || return 0
  local inspect="$local_src" tmpzip="" tag=""
  if [[ -z "$inspect" || ! -e "$inspect" ]]; then
    if [[ -n "$rev" ]]; then
      tmpzip="$(apigee_mktemp bundle)"
      if (umask 077 && apigee_request GET "$(bundle_path "$label" "$name")/revisions/$rev?format=bundle" \
        --accept '*/*' --output "$tmpzip" --ok 400,404 >/dev/null 2>&1) && [[ "$(apigee_last_status)" == 200 ]]; then
        inspect="$tmpzip"
      fi
    fi
  fi
  if [[ -n "$inspect" && -e "$inspect" ]]; then
    tag="$(bundle_detect_gcp_auth_policy "$inspect")" || tag=""
  fi
  [[ -n "$tmpzip" ]] && rm -f "$tmpzip"
  if [[ -n "$tag" ]]; then
    apigee_info "using APIGEE_SERVICE_ACCOUNT ($APIGEE_SERVICE_ACCOUNT): bundle uses <$tag>"
    printf '%s\n' "$APIGEE_SERVICE_ACCOUNT"
  fi
  return 0
}

bundle_import() {
  local label="$1" name="" src="" validate=false
  shift
  while (($#)); do
    case "$1" in
      --validate) validate=true; shift ;;
      -*) apigee_die "unknown option $1" ;;
      *) if [[ -z "$name" ]]; then name="$1"; else src="$1"; fi; shift ;;
    esac
  done
  bundle_require_name "$label" "$name" import
  [[ -n "$src" ]] || apigee_die "missing ZIP or DIR"
  local zipfile="$src"
  if [[ -d "$src" ]]; then
    zipfile="$(apigee_tmpdir)/$name.zip"
    bundle_zip_dir "$label" "$src" "$zipfile"
  fi
  [[ -f "$zipfile" ]] || apigee_die "bundle not found: $src"
  apigee_confirm "Import $src as a new revision of $label '$name'."
  local query body
  query="action=import&name=$(apigee_urlencode "$name")"
  [[ "$validate" == true ]] && query="$query&validate=true"
  body="$(apigee_request POST "$(apigee_org_path)/$(bundle_collection "$label")?$query" --form "file=@$zipfile")" || exit 1
  if [[ -n "$body" ]]; then
    printf '%s' "$body" | apigee_json get revision
  fi
}

bundle_deploy() {
  local label="$1" name="" rev="" latest=false override=true sa="" sa_mode=auto
  shift
  while (($#)); do
    case "$1" in
      --latest) latest=true; shift ;;
      --no-override) override=false; shift ;;
      --override) override=true; shift ;;
      --service-account)
        [[ $# -ge 2 ]] || apigee_die "--service-account needs an EMAIL"
        sa="$2"; sa_mode=explicit; shift 2 ;;
      --service-account=*)
        sa="${1#--service-account=}"; sa_mode=explicit; shift ;;
      --no-service-account)
        sa=""; sa_mode=none; shift ;;
      -*) apigee_die "unknown option $1" ;;
      *) if [[ -z "$name" ]]; then name="$1"; else rev="$1"; fi; shift ;;
    esac
  done
  bundle_require_name "$label" "$name" deploy
  local env
  env="$(apigee_env)" || exit 1
  if [[ -z "$rev" ]]; then
    [[ "$latest" == true ]] || apigee_die "specify a revision or --latest"
    rev="$(bundle_latest "$label" "$name")" || exit 1
  fi
  [[ "$rev" =~ ^[0-9]+$ ]] || apigee_die "bad revision '$rev'"
  sa="$(bundle_resolve_deploy_sa "$label" "$name" "$sa_mode" "$sa" "${APIGEE_BUNDLE_SOURCE:-}" "$rev")" || exit 1
  local query="override=$override"
  if [[ -n "$sa" ]]; then
    query="$query&serviceAccount=$(apigee_urlencode "$sa")"
  fi
  apigee_confirm "Deploy $label '$name' revision $rev to environment '$env'${sa:+ (service account: $sa)}."
  local body
  body="$(apigee_request POST "$(bundle_env_path "$label" "$name")/revisions/$rev/deployments?$query" \
    --content-type application/x-www-form-urlencoded)" || exit 1
  if [[ -n "$body" ]]; then
    printf '%s' "$body" | apigee_json pretty
  fi
}

bundle_push() {
  local label="$1" name="" src="" validate=false override=true sa="" sa_mode=auto
  shift
  while (($#)); do
    case "$1" in
      --validate) validate=true; shift ;;
      --no-override) override=false; shift ;;
      --override) override=true; shift ;;
      --service-account)
        [[ $# -ge 2 ]] || apigee_die "--service-account needs an EMAIL"
        sa="$2"; sa_mode=explicit; shift 2 ;;
      --service-account=*)
        sa="${1#--service-account=}"; sa_mode=explicit; shift ;;
      --no-service-account)
        sa=""; sa_mode=none; shift ;;
      -*) apigee_die "unknown option $1" ;;
      *)
        if [[ -z "$name" ]]; then
          name="$1"
        elif [[ -z "$src" ]]; then
          src="$1"
        else
          apigee_die "unexpected argument '$1' (see 'apigee $label push --help')"
        fi
        shift
        ;;
    esac
  done
  bundle_require_name "$label" "$name" push
  local env
  env="$(apigee_env)" || exit 1
  [[ -n "$src" ]] || src="$(bundle_resolve_source "$label" "$name")" || exit 1
  local zipfile="$src"
  if [[ -d "$src" ]]; then
    zipfile="$(apigee_tmpdir)/$name.zip"
    bundle_zip_dir "$label" "$src" "$zipfile"
  fi
  [[ -f "$zipfile" ]] || apigee_die "bundle not found: $src"
  sa="$(bundle_resolve_deploy_sa "$label" "$name" "$sa_mode" "$sa" "$zipfile" "")" || exit 1
  apigee_confirm "Import $src and deploy $label '$name' to environment '$env'${sa:+ (service account: $sa)}."
  local import_query import_body rev deploy_query deploy_body
  import_query="action=import&name=$(apigee_urlencode "$name")"
  [[ "$validate" == true ]] && import_query="$import_query&validate=true"
  import_body="$(apigee_request POST "$(apigee_org_path)/$(bundle_collection "$label")?$import_query" --form "file=@$zipfile")" || exit 1
  if [[ "$APIGEE_DRY_RUN" == 1 ]]; then
    rev="<new-rev>"
  else
    rev="$(printf '%s' "$import_body" | apigee_json get revision)"
    [[ -n "$rev" ]] || apigee_die "import of $label '$name' returned no revision"
    apigee_info "imported $label $name as revision $rev"
  fi
  deploy_query="override=$override"
  if [[ -n "$sa" ]]; then
    deploy_query="$deploy_query&serviceAccount=$(apigee_urlencode "$sa")"
  fi
  deploy_body="$(apigee_request POST "$(bundle_env_path "$label" "$name")/revisions/$rev/deployments?$deploy_query" \
    --content-type application/x-www-form-urlencoded)" || exit 1
  if [[ -n "$deploy_body" ]]; then
    printf '%s' "$deploy_body" | apigee_json pretty
  fi
}

bundle_undeploy() {
  local label="$1" name="${2:-}" rev="${3:-}" revs r
  bundle_require_name "$label" "$name" undeploy
  if [[ -n "$rev" ]]; then
    revs="$rev"
  else
    revs="$(bundle_deployed_env "$label" "$name")" || exit 1
    if [[ -z "$revs" ]]; then
      apigee_info "$label '$name' is not deployed in $(apigee_env)"
      return 0
    fi
  fi
  apigee_confirm "Undeploy $label '$name' revision(s) $(printf '%s' "$revs" | tr '\n' ' ' | sed 's/ *$//') from '$(apigee_env)'."
  for r in $revs; do
    apigee_request DELETE "$(bundle_env_path "$label" "$name")/revisions/$r/deployments" >/dev/null || exit 1
    apigee_info "undeployed $label $name revision $r"
  done
}

# Prints revisions deployed in any environment.
bundle_deployed_any() {
  bundle_deployed_all "$1" "$2" | awk '{print $2}' | sort -un
}

bundle_delete_revisions() {
  local label="$1" name="$2"
  shift 2
  local revs deployed r todo="" failed=0
  revs="$(bundle_expand_revs "$@")" || exit 1
  deployed="$(bundle_deployed_any "$label" "$name")" || exit 1
  for r in $revs; do
    if printf '%s\n' "$deployed" | grep -x "$r" >/dev/null; then
      apigee_warn "skipping $label $name revision $r: it is deployed"
    else
      todo="$todo $r"
    fi
  done
  if [[ -z "${todo// /}" ]]; then
    apigee_info "nothing to delete for $label '$name'"
    return 0
  fi
  apigee_confirm "Delete $label '$name' revision(s)$todo."
  for r in $todo; do
    if apigee_request DELETE "$(bundle_path "$label" "$name")/revisions/$r" >/dev/null; then
      [[ "$APIGEE_DRY_RUN" == 1 ]] || apigee_info "deleted $label $name revision $r"
    else
      failed=1
    fi
  done
  return "$failed"
}

bundle_delete_revision_cmd() {
  local label="$1" name="${2:-}"
  bundle_require_name "$label" "$name" delete-revision
  shift 2
  (($#)) || apigee_die "missing REV"
  bundle_delete_revisions "$label" "$name" "$@"
}

bundle_clean_revisions() {
  local label="$1" keep=5 all=false names="" n
  shift
  while (($#)); do
    case "$1" in
      --keep) keep="$2"; shift 2 ;;
      --all) all=true; shift ;;
      -*) apigee_die "unknown option $1" ;;
      *) names="$names $1"; shift ;;
    esac
  done
  [[ "$keep" =~ ^[0-9]+$ && "$keep" -ge 1 ]] || apigee_die "--keep must be a positive integer"
  if [[ "$all" == true ]]; then
    names="$(bundle_list "$label")" || exit 1
  fi
  [[ -n "${names// /}" ]] || apigee_die "specify NAME... or --all"
  for n in $names; do
    local revs deployed candidates
    revs="$(bundle_revisions "$label" "$n")" || exit 1
    deployed="$(bundle_deployed_any "$label" "$n")" || exit 1
    candidates="$(printf '%s\n' "$revs" | sed '/^$/d' | sort -n | awk -v keep="$keep" '{a[NR]=$0} END {for (i = 1; i <= NR - keep; i++) print a[i]}')"
    if [[ -n "$deployed" && -n "$candidates" ]]; then
      candidates="$(printf '%s\n' "$candidates" | grep -vxF "$deployed" || true)"
    fi
    if [[ -z "$candidates" ]]; then
      apigee_info "$label $n: nothing to clean (keeping newest $keep and deployed revisions)"
      continue
    fi
    # shellcheck disable=SC2086
    bundle_delete_revisions "$label" "$n" $candidates
  done
}

bundle_unpack() {
  local zipfile="$1" dest="$2"
  apigee_have unzip || apigee_die "unzip is required for compare"
  mkdir -p "$dest"
  unzip -qo "$zipfile" -d "$dest"
}

bundle_compare() {
  local label="$1" name="" a="" b="" dir=""
  shift
  while (($#)); do
    case "$1" in
      --dir) dir="$2"; shift 2 ;;
      -*) apigee_die "unknown option $1" ;;
      *)
        if [[ -z "$name" ]]; then name="$1"; elif [[ -z "$a" ]]; then a="$1"; else b="$1"; fi
        shift
        ;;
    esac
  done
  bundle_require_name "$label" "$name" compare
  local work sub left right rc=0
  work="$(apigee_tmpdir)/compare"
  sub="$(bundle_dir_name "$label")"
  if [[ -n "$dir" ]]; then
    [[ -d "$dir" ]] || apigee_die "no such directory: $dir"
    if [[ -z "$a" ]]; then
      a="$(bundle_deployed_env "$label" "$name" | tail -n 1)"
      [[ -n "$a" ]] || a="$(bundle_latest "$label" "$name")"
    fi
    bundle_download_to "$label" "$name" "$a" "$work-$a.zip"
    bundle_unpack "$work-$a.zip" "$work/$a"
    left="$work/$a/$sub"
    if [[ -d "$dir/$sub" ]]; then right="$dir/$sub"; else right="$dir"; fi
    apigee_info "comparing $label $name revision $a with $right"
  else
    [[ -n "$a" ]] || a="$(bundle_latest "$label" "$name")"
    if [[ -z "$b" ]]; then
      b="$(bundle_deployed_env "$label" "$name" | tail -n 1)"
      [[ -n "$b" ]] || apigee_die "no REV_B given and $label '$name' is not deployed in $(apigee_env)"
    fi
    if [[ "$a" == "$b" ]]; then
      apigee_info "revisions are the same ($a)"
      return 0
    fi
    bundle_download_to "$label" "$name" "$a" "$work-$a.zip"
    bundle_download_to "$label" "$name" "$b" "$work-$b.zip"
    bundle_unpack "$work-$a.zip" "$work/$a"
    bundle_unpack "$work-$b.zip" "$work/$b"
    left="$work/$a/$sub"
    right="$work/$b/$sub"
    apigee_info "comparing $label $name revision $a with revision $b"
  fi
  diff -ru -x manifests -x .DS_Store "$left" "$right" || rc=$?
  return "$rc"
}

bundle_openapi() {
  local label="$1" name="" rev="" mode=latest src="" endpoint="" dest_dir="" out_file="" oas_ver="2.0"
  shift
  [[ "$label" == proxy ]] || apigee_die "unknown $label verb 'openapi' (see 'apigee $label --help')"
  while (($#)); do
    case "$1" in
      --latest) mode=latest; shift ;;
      --deployed) mode=deployed; shift ;;
      --dir | --bundle | -l | --local)
        [[ $# -ge 2 ]] || apigee_die "$1 needs a path"
        src="$2"; shift 2 ;;
      --dir=* | --bundle=* | --local=*)
        src="${1#*=}"; shift ;;
      -e | --endpoint)
        [[ $# -ge 2 ]] || apigee_die "$1 needs a URL"
        endpoint="$2"; shift 2 ;;
      --endpoint=*)
        endpoint="${1#--endpoint=}"; shift ;;
      -d | --out | --destination)
        [[ $# -ge 2 ]] || apigee_die "$1 needs a directory"
        dest_dir="$2"; shift 2 ;;
      --out=* | --destination=*)
        dest_dir="${1#*=}"; shift ;;
      -o | --output)
        [[ $# -ge 2 ]] || apigee_die "$1 needs a file path (or -)"
        out_file="$2"; shift 2 ;;
      --output=*)
        out_file="${1#--output=}"; shift ;;
      --openapi)
        [[ $# -ge 2 ]] || apigee_die "--openapi needs 2.0 or 3.0"
        oas_ver="$2"; shift 2 ;;
      --openapi=*)
        oas_ver="${1#--openapi=}"; shift ;;
      --oas3)
        oas_ver="3.0"; shift ;;
      -*) apigee_die "unknown option $1 (see 'apigee proxy openapi --help')" ;;
      *)
        if [[ -z "$name" ]]; then
          name="$1"
        elif [[ -z "$rev" ]]; then
          rev="$1"
        else
          apigee_die "unexpected argument '$1' (see 'apigee proxy openapi --help')"
        fi
        shift
        ;;
    esac
  done

  apigee_have node || apigee_die "node is required for 'apigee proxy openapi' (install Node.js)"
  case "$oas_ver" in
    2 | 2.0) oas_ver="2.0" ;;
    3 | 3.0 | 3.0.3) oas_ver="3.0" ;;
    *) apigee_die "unsupported --openapi version '$oas_ver' (use 2.0 or 3.0)" ;;
  esac

  if [[ -n "$src" ]]; then
    [[ -e "$src" ]] || apigee_die "bundle not found: $src"
  else
    bundle_require_name "$label" "$name" openapi
    if [[ -z "$rev" ]]; then
      if [[ "$mode" == deployed ]]; then
        rev="$(bundle_deployed_env "$label" "$name" | tail -n 1)"
        [[ -n "$rev" ]] || apigee_die "$label '$name' is not deployed in $(apigee_env)"
      else
        rev="$(bundle_latest "$label" "$name")" || exit 1
      fi
    fi
    [[ "$rev" =~ ^[0-9]+$ ]] || apigee_die "bad revision '$rev'"
    src="$(apigee_tmpdir)/$name-rev$rev.zip"
    bundle_download_to "$label" "$name" "$rev" "$src"
  fi

  if [[ -z "$endpoint" ]]; then
    if [[ "${APIGEE_FLAVOR:-}" == edge && -n "${APIGEE_ORG:-}" && -n "${APIGEE_ENV:-}" ]]; then
      endpoint="https://${APIGEE_ORG}-${APIGEE_ENV}.apigee.net"
    else
      endpoint="https://example.com"
    fi
  fi

  if [[ -z "$dest_dir" && -z "$out_file" ]]; then
    local base_name="$name"
    if [[ -z "$base_name" ]]; then
      base_name="$(basename "$src")"
      base_name="${base_name%.zip}"
      base_name="${base_name%-rev[0-9]*}"
      [[ "$base_name" == apiproxy || "$base_name" == . ]] && base_name="openapi"
    fi
    out_file="./${base_name}-openapi.json"
  fi

  local node_args=(-l "$src" -e "$endpoint" --openapi "$oas_ver" --quiet)
  [[ -n "$name" ]] && node_args+=(-n "$name")
  [[ -n "$dest_dir" ]] && node_args+=(-d "$dest_dir")
  [[ -n "$out_file" ]] && node_args+=(-o "$out_file")

  node "$APIGEE_TOOLKIT_HOME/tools/apig2oapi/bin/apigee2openapi" "${node_args[@]}" || exit 1
  if [[ "$out_file" != "-" ]]; then
    if [[ -n "$out_file" ]]; then
      apigee_info "generated OpenAPI $oas_ver spec in $out_file"
    else
      apigee_info "generated OpenAPI $oas_ver spec(s) in $dest_dir"
    fi
  fi
}

bundle_main() {
  local label="$1" verb="${2:-}"
  shift 2 || true
  case "$verb" in
    list) bundle_list "$label" ;;
    revisions) bundle_require_name "$label" "${1:-}" revisions; bundle_revisions "$label" "$1" ;;
    latest) bundle_require_name "$label" "${1:-}" latest; bundle_latest "$label" "$1" ;;
    deployed) bundle_deployed "$label" "$@" ;;
    stale) bundle_stale "$label" "$@" ;;
    export) bundle_export "$label" "$@" ;;
    download) bundle_download "$label" "$@" ;;
    import) bundle_import "$label" "$@" ;;
    deploy) bundle_deploy "$label" "$@" ;;
    push) bundle_push "$label" "$@" ;;
    undeploy) bundle_undeploy "$label" "$@" ;;
    delete) bundle_delete_all "$label" "$@" ;;
    delete-revision) bundle_delete_revision_cmd "$label" "$@" ;;
    clean-revisions) bundle_clean_revisions "$label" "$@" ;;
    compare) bundle_compare "$label" "$@" ;;
    openapi) bundle_openapi "$label" "$@" ;;
    *) apigee_die "unknown $label verb '$verb' (see 'apigee $label --help')" ;;
  esac
}
