#!/usr/bin/env bash
# ABOUTME: Manages Cloud DNS zones and records for domains used by Apigee.
# ABOUTME: Supports zone creation (plan/apply), record add/rm, and show.
#
#   setup/dns.sh plan|apply --domain D --project P [options]
#   setup/dns.sh add  --domain D --name N --type T --data V [--ttl S] [--yes]
#   setup/dns.sh rm   --domain D --name N --type T [--yes]
#   setup/dns.sh show --domain D [--project P]
set -euo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Usage: dns.sh plan|apply --domain DOMAIN [options]
       dns.sh add  --domain D --name N --type T --data V [--ttl S] [--yes]
       dns.sh rm   --domain D --name N --type T [--yes]
       dns.sh show --domain D [--project P]

Subcommands:
  plan        Show what zone creation will do
  apply       Create the Cloud DNS managed zone
  add         Add or update a DNS record (creates if new, updates if exists)
  rm          Remove a DNS record
  show        Display the zone's NS records and all record sets

Options:
  --project P       GCP project (default: $APIGEE_ORG or gcloud default)
  --domain D        Domain to manage (required)
  --zone-name Z     Cloud DNS zone name (default: derived from domain)
  --description S   Zone description (plan/apply only)
  --name N          Record name (add/rm); short names auto-expand
  --type T          Record type: A, AAAA, CNAME, TXT, MX, etc. (add/rm)
  --data V          Record data, e.g. 1.2.3.4 (add)
  --ttl S           TTL in seconds (add; default 300)
  --yes             Skip interactive confirmation
EOF
}

MODE="${1:-}"; [[ -n "$MODE" ]] || { usage >&2; exit 1; }
shift || true
case "$MODE" in
  -h|--help|help) usage; exit 0 ;;
  plan|apply|add|rm|show) ;;
  *) die "unknown command '$MODE'" ;;
esac

PROJECT="" DOMAIN="" ZONE_NAME="" DESC="Managed by apigee-script-toolkit"
REC_NAME="" REC_TYPE="" REC_DATA="" TTL="300" YES=""
while (($#)); do
  case "$1" in
    --project) PROJECT="${2:-}"; shift 2 ;;
    --domain) DOMAIN="${2:-}"; shift 2 ;;
    --zone-name) ZONE_NAME="${2:-}"; shift 2 ;;
    --description) DESC="${2:-}"; shift 2 ;;
    --name) REC_NAME="${2:-}"; shift 2 ;;
    --type) REC_TYPE="${2:-}"; shift 2 ;;
    --data) REC_DATA="${2:-}"; shift 2 ;;
    --ttl) TTL="${2:-}"; shift 2 ;;
    --yes) YES=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option '$1'" ;;
  esac
done

# ---- defaults
[[ -n "$PROJECT" ]] || PROJECT="${APIGEE_ORG:-}"
[[ -n "$PROJECT" ]] || PROJECT="$(gcloud config get-value project 2>/dev/null || true)"
[[ -n "$PROJECT" ]] || die "--project is required (or set APIGEE_ORG)"

[[ -n "$DOMAIN" ]] || die "--domain is required"

# Strip trailing dot from domain for consistency
DOMAIN="${DOMAIN%.}"

# Derive zone name from domain (dots become dashes)
[[ -n "$ZONE_NAME" ]] || ZONE_NAME="${DOMAIN//./-}"

# ---- validation
for v in PROJECT DOMAIN ZONE_NAME REC_NAME REC_TYPE REC_DATA TTL; do
  [[ -z "${!v}" || "${!v}" =~ ^[A-Za-z0-9._/,=:\ ~\*\+\"-]+$ ]] || die "invalid characters in $v"
done

# ---- FQDN expansion for record names
qualify_name() {
  local name="$1"
  # Already has trailing dot — leave as is
  if [[ "$name" == *. ]]; then
    printf '%s' "$name"
    return
  fi
  # No dot at all — treat as subdomain
  if [[ "$name" != *.* ]]; then
    printf '%s.%s.' "$name" "$DOMAIN"
    return
  fi
  # Has dots but no trailing dot — append trailing dot
  printf '%s.' "$name"
}

# ========================================================================
# plan / apply — zone creation
# ========================================================================
if [[ "$MODE" == plan || "$MODE" == apply ]]; then
  KIND=() ARG1=()
  g() { KIND+=(g); ARG1+=("$*"); }

  g services enable dns.googleapis.com --project="$PROJECT"
  g dns managed-zones create "$ZONE_NAME" --dns-name="$DOMAIN." --description="$DESC" --visibility=public --project="$PROJECT"

  print_plan() {
    printf '# Cloud DNS zone for %s (project %s)\n' "$DOMAIN" "$PROJECT"
    printf '#   Zone name: %s\n' "$ZONE_NAME"
    printf '#\n'
    local i n
    n=${#KIND[@]}
    for ((i = 0; i < n; i++)); do
      printf 'gcloud %s\n' "${ARG1[i]}"
    done
  }

  if [[ "$MODE" == plan ]]; then print_plan; exit 0; fi

  # ---- apply
  if [[ -z "$YES" ]]; then
    if [[ -t 0 ]]; then
      print_plan
      read -r -p "Create this Cloud DNS zone? [y/N] " ans
      [[ "$ans" == y || "$ans" == Y ]] || die "aborted"
    else
      die "apply needs --yes when not run interactively (review with 'plan' first)"
    fi
  fi

  command -v gcloud >/dev/null || die "gcloud is required"
  ERRFILE="$(mktemp "${TMPDIR:-/tmp}/dns.XXXXXX")"
  trap 'rm -f "$ERRFILE"' EXIT
  n=${#KIND[@]}
  for ((i = 0; i < n; i++)); do
    read -ra words <<<"${ARG1[i]}"
    printf '+ gcloud %s\n' "${ARG1[i]}" >&2
    if ! gcloud "${words[@]}" 2>"$ERRFILE"; then
      if [[ "${ARG1[i]}" == *" create "* ]] && grep -q ALREADY_EXISTS "$ERRFILE"; then
        printf '  already exists, reusing it\n' >&2
      else
        cat "$ERRFILE" >&2
        exit 1
      fi
    else
      cat "$ERRFILE" >&2
    fi
  done

  # Post-apply: show nameservers
  NS="$(gcloud dns managed-zones describe "$ZONE_NAME" --project="$PROJECT" --format='value(nameServers)' 2>/dev/null || true)"
  printf '\nCloud DNS zone created: %s\n' "$ZONE_NAME"
  if [[ -n "$NS" ]]; then
    printf '\nNameservers (set these at your domain registrar):\n'
    printf '%s\n' "$NS" | tr ',' '\n' | sed 's/^[ ]*/  /'
  fi
  printf '\nDNS propagation may take up to 48 hours after updating nameservers.\n'
  exit 0
fi

# ========================================================================
# add — create or update a record
# ========================================================================
if [[ "$MODE" == add ]]; then
  [[ -n "$REC_NAME" ]] || die "--name is required for add"
  [[ -n "$REC_TYPE" ]] || die "--type is required for add"
  [[ -n "$REC_DATA" ]] || die "--data is required for add"

  FQDN="$(qualify_name "$REC_NAME")"

  if [[ -z "$YES" ]]; then
    if [[ -t 0 ]]; then
      printf 'Add %s %s -> %s (TTL %s) in zone %s?\n' "$REC_TYPE" "$FQDN" "$REC_DATA" "$TTL" "$ZONE_NAME"
      read -r -p "[y/N] " ans
      [[ "$ans" == y || "$ans" == Y ]] || die "aborted"
    else
      die "add needs --yes when not run interactively"
    fi
  fi

  command -v gcloud >/dev/null || die "gcloud is required"
  ERRFILE="$(mktemp "${TMPDIR:-/tmp}/dns.XXXXXX")"
  trap 'rm -f "$ERRFILE"' EXIT

  printf '+ gcloud dns record-sets create %s --type=%s --rrdatas=%s --ttl=%s --zone=%s --project=%s\n' \
    "$FQDN" "$REC_TYPE" "$REC_DATA" "$TTL" "$ZONE_NAME" "$PROJECT" >&2
  if ! gcloud dns record-sets create "$FQDN" --type="$REC_TYPE" --rrdatas="$REC_DATA" \
       --ttl="$TTL" --zone="$ZONE_NAME" --project="$PROJECT" 2>"$ERRFILE"; then
    if grep -q ALREADY_EXISTS "$ERRFILE"; then
      printf '  record exists, updating it\n' >&2
      printf '+ gcloud dns record-sets update %s --type=%s --rrdatas=%s --ttl=%s --zone=%s --project=%s\n' \
        "$FQDN" "$REC_TYPE" "$REC_DATA" "$TTL" "$ZONE_NAME" "$PROJECT" >&2
      if ! gcloud dns record-sets update "$FQDN" --type="$REC_TYPE" --rrdatas="$REC_DATA" \
           --ttl="$TTL" --zone="$ZONE_NAME" --project="$PROJECT" 2>"$ERRFILE"; then
        cat "$ERRFILE" >&2
        exit 1
      else
        cat "$ERRFILE" >&2
      fi
    else
      cat "$ERRFILE" >&2
      exit 1
    fi
  else
    cat "$ERRFILE" >&2
  fi
  printf '\n%s %s -> %s (TTL %s)\n' "$REC_TYPE" "$FQDN" "$REC_DATA" "$TTL"
  exit 0
fi

# ========================================================================
# rm — delete a record
# ========================================================================
if [[ "$MODE" == rm ]]; then
  [[ -n "$REC_NAME" ]] || die "--name is required for rm"
  [[ -n "$REC_TYPE" ]] || die "--type is required for rm"

  FQDN="$(qualify_name "$REC_NAME")"

  if [[ -z "$YES" ]]; then
    if [[ -t 0 ]]; then
      printf 'Delete %s %s from zone %s?\n' "$REC_TYPE" "$FQDN" "$ZONE_NAME"
      read -r -p "[y/N] " ans
      [[ "$ans" == y || "$ans" == Y ]] || die "aborted"
    else
      die "rm needs --yes when not run interactively"
    fi
  fi

  command -v gcloud >/dev/null || die "gcloud is required"
  printf '+ gcloud dns record-sets delete %s --type=%s --zone=%s --project=%s\n' \
    "$FQDN" "$REC_TYPE" "$ZONE_NAME" "$PROJECT" >&2
  gcloud dns record-sets delete "$FQDN" --type="$REC_TYPE" --zone="$ZONE_NAME" --project="$PROJECT"
  printf '\nDeleted %s %s\n' "$REC_TYPE" "$FQDN"
  exit 0
fi

# ========================================================================
# show — display zone info and records
# ========================================================================
if [[ "$MODE" == show ]]; then
  command -v gcloud >/dev/null || die "gcloud is required"
  gcloud dns managed-zones describe "$ZONE_NAME" --project="$PROJECT"
  printf '\n'
  gcloud dns record-sets list --zone="$ZONE_NAME" --project="$PROJECT"
  exit 0
fi
