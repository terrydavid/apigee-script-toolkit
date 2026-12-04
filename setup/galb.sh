#!/usr/bin/env bash
# ABOUTME: Provisions a Global Application Load Balancer for Apigee X PSC orgs.
# ABOUTME: Creates the full chain: PSC NEG -> Backend -> URL Map -> HTTPS Proxy -> Forwarding Rule.
#
#   setup/galb.sh plan  --hostname H --project P --region R --service-attachment SA [options]
#   setup/galb.sh apply --hostname H ... --yes
#
# With auto-discovery (requires the toolkit and a valid gcloud login):
#   setup/galb.sh plan  --hostname H --project P
#   setup/galb.sh apply --hostname H --project P --yes
set -euo pipefail
ROOT="$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APIGEE="${APIGEE_BIN:-$ROOT/bin/apigee}"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Usage: galb.sh plan|apply --hostname DOMAIN [options]
Options:
  --project P             GCP project (default: $APIGEE_ORG or gcloud default)
  --region R              Region for the PSC NEG (auto-discovered if omitted)
  --hostname DOMAIN       Domain for the Google-managed cert (required)
  --instance NAME         Apigee instance (auto-discovered if omitted)
  --service-attachment SA PSC service attachment URL (auto-discovered if omitted)
  --network NAME          VPC network for the PSC NEG (default: default)
  --subnet NAME           Subnet for the PSC NEG (default: default)
  --prefix NAME           Name prefix for all resources (default: apigee)
  --ip-name NAME          Reuse an existing reserved global IP
  --cert-name NAME        Reuse an existing Google-managed cert
  --neg-name NAME         Override PSC NEG name (default: {prefix}-psc-neg)
  --backend-name NAME     Override backend service name (default: {prefix}-backend)
  --urlmap-name NAME      Override URL map name (default: {prefix}-urlmap)
  --proxy-name NAME       Override HTTPS proxy name (default: {prefix}-https-proxy)
  --fr-name NAME          Override forwarding rule name (default: {prefix}-forwarding-rule)
  --yes                   Apply without prompting
EOF
}

MODE="${1:-}"; [[ -n "$MODE" ]] || { usage >&2; exit 1; }
shift || true
case "$MODE" in
  -h|--help|help) usage; exit 0 ;;
  plan|apply) ;;
  *) die "unknown command '$MODE'" ;;
esac

PROJECT="" REGION="" HOSTNAME="" INSTANCE="" SA="" NETWORK="default" SUBNET="default"
PREFIX="apigee" IP_NAME="" CERT_NAME="" NEG_NAME="" BACKEND_NAME="" URLMAP_NAME=""
PROXY_NAME="" FR_NAME="" YES=""
while (($#)); do
  case "$1" in
    --project) PROJECT="${2:-}"; shift 2 ;;
    --region) REGION="${2:-}"; shift 2 ;;
    --hostname) HOSTNAME="${2:-}"; shift 2 ;;
    --instance) INSTANCE="${2:-}"; shift 2 ;;
    --service-attachment) SA="${2:-}"; shift 2 ;;
    --network) NETWORK="${2:-}"; shift 2 ;;
    --subnet) SUBNET="${2:-}"; shift 2 ;;
    --prefix) PREFIX="${2:-}"; shift 2 ;;
    --ip-name) IP_NAME="${2:-}"; shift 2 ;;
    --cert-name) CERT_NAME="${2:-}"; shift 2 ;;
    --neg-name) NEG_NAME="${2:-}"; shift 2 ;;
    --backend-name) BACKEND_NAME="${2:-}"; shift 2 ;;
    --urlmap-name) URLMAP_NAME="${2:-}"; shift 2 ;;
    --proxy-name) PROXY_NAME="${2:-}"; shift 2 ;;
    --fr-name) FR_NAME="${2:-}"; shift 2 ;;
    --yes) YES=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option '$1'" ;;
  esac
done

# ---- defaults
[[ -n "$PROJECT" ]] || PROJECT="${APIGEE_ORG:-}"
[[ -n "$PROJECT" ]] || PROJECT="$(gcloud config get-value project 2>/dev/null || true)"
[[ -n "$PROJECT" ]] || die "--project is required (or set APIGEE_ORG)"

[[ -n "$HOSTNAME" ]] || die "--hostname is required"

# ---- validation
for v in PROJECT REGION HOSTNAME INSTANCE SA NETWORK SUBNET PREFIX IP_NAME CERT_NAME NEG_NAME BACKEND_NAME URLMAP_NAME PROXY_NAME FR_NAME; do
  [[ -z "${!v}" || "${!v}" =~ ^[A-Za-z0-9._/,-]+$ ]] || die "invalid characters in $v"
done

# ---- auto-discovery
# The toolkit reads these env vars to find the management API.
export APIGEE_PLATFORM=x APIGEE_ORG="$PROJECT"
if [[ -z "$SA" || -z "$REGION" ]]; then
  if [[ -z "$INSTANCE" ]]; then
    # Discover the first instance
    INST_JSON="$("$APIGEE" --yes raw GET "/organizations/$PROJECT/instances" 2>/dev/null || true)"
    if [[ -n "$INST_JSON" ]]; then
      INSTANCE="$(printf '%s' "$INST_JSON" | python3 -c 'import sys,json
try:
  d=json.load(sys.stdin)
  insts=d.get("instances",[])
  if insts: print(insts[0]["name"])
except Exception: pass' 2>/dev/null || true)"
    fi
    [[ -n "$INSTANCE" ]] || die "could not auto-discover instance; pass --instance, --region and --service-attachment explicitly"
  fi

  DETAIL="$("$APIGEE" --yes raw GET "/organizations/$PROJECT/instances/$INSTANCE" 2>/dev/null || true)"
  if [[ -n "$DETAIL" ]]; then
    if [[ -z "$REGION" ]]; then
      REGION="$(printf '%s' "$DETAIL" | python3 -c 'import sys,json
try: print(json.load(sys.stdin).get("location",""))
except Exception: pass' 2>/dev/null || true)"
    fi
    if [[ -z "$SA" ]]; then
      SA="$(printf '%s' "$DETAIL" | python3 -c 'import sys,json
try: print(json.load(sys.stdin).get("serviceAttachment",""))
except Exception: pass' 2>/dev/null || true)"
    fi
  fi
  [[ -n "$REGION" ]] || die "could not auto-discover region; pass --region explicitly"
  [[ -n "$SA" ]] || die "could not auto-discover service attachment; pass --service-attachment explicitly"
fi

# ---- resource names
[[ -n "$NEG_NAME" ]] || NEG_NAME="${PREFIX}-psc-neg"
[[ -n "$BACKEND_NAME" ]] || BACKEND_NAME="${PREFIX}-backend"
[[ -n "$URLMAP_NAME" ]] || URLMAP_NAME="${PREFIX}-urlmap"
[[ -n "$PROXY_NAME" ]] || PROXY_NAME="${PREFIX}-https-proxy"
[[ -n "$FR_NAME" ]] || FR_NAME="${PREFIX}-forwarding-rule"

CREATE_IP=1 CREATE_CERT=1
if [[ -n "$IP_NAME" ]]; then
  CREATE_IP=0
else
  IP_NAME="${PREFIX}-lb-ip"
fi
if [[ -n "$CERT_NAME" ]]; then
  CREATE_CERT=0
else
  CERT_NAME="${PREFIX}-cert"
fi

# ---- step list
KIND=() ARG1=()
g() { KIND+=(g); ARG1+=("$*"); }

# 1. PSC NEG
g compute network-endpoint-groups create "$NEG_NAME" --network-endpoint-type=private-service-connect \
  --psc-target-service="$SA" --region="$REGION" --network="$NETWORK" --subnet="$SUBNET" --project="$PROJECT"

# 2. Global IP (unless reusing existing)
if ((CREATE_IP)); then
  g compute addresses create "$IP_NAME" --global --project="$PROJECT"
fi

# 3. Backend service
g compute backend-services create "$BACKEND_NAME" --load-balancing-scheme=EXTERNAL_MANAGED --protocol=HTTPS --global --project="$PROJECT"

# 4. Add NEG backend
g compute backend-services add-backend "$BACKEND_NAME" --network-endpoint-group="$NEG_NAME" --network-endpoint-group-region="$REGION" --global --project="$PROJECT"

# 5. Google-managed SSL cert (unless reusing existing)
if ((CREATE_CERT)); then
  g compute ssl-certificates create "$CERT_NAME" --domains="$HOSTNAME" --global --project="$PROJECT"
fi

# 6. URL map
g compute url-maps create "$URLMAP_NAME" --default-service="$BACKEND_NAME" --global --project="$PROJECT"

# 7. Target HTTPS proxy
g compute target-https-proxies create "$PROXY_NAME" --url-map="$URLMAP_NAME" --ssl-certificates="$CERT_NAME" --global --project="$PROJECT"

# 8. Forwarding rule
g compute forwarding-rules create "$FR_NAME" --load-balancing-scheme=EXTERNAL_MANAGED --address="$IP_NAME" --target-https-proxy="$PROXY_NAME" --ports=443 --global --project="$PROJECT"

# ---- plan
print_plan() {
  local i n
  printf '# GALB setup for project '\''%s'\''\n' "$PROJECT"
  printf '#   Hostname:           %s\n' "$HOSTNAME"
  printf '#   Region:             %s\n' "$REGION"
  printf '#   Service attachment: %s\n' "$SA"
  printf '#   Resource prefix:    %s\n' "$PREFIX"
  printf '#\n'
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
    read -r -p "Apply this GALB setup to project '$PROJECT'? [y/N] " ans
    [[ "$ans" == y || "$ans" == Y ]] || die "aborted"
  else
    die "apply needs --yes when not run interactively (review with 'plan' first)"
  fi
fi

command -v gcloud >/dev/null || die "gcloud is required"
ERRFILE="$(mktemp "${TMPDIR:-/tmp}/galb.XXXXXX")"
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

# ---- post-apply summary
IP="$(gcloud compute addresses describe "$IP_NAME" --global --project="$PROJECT" --format='value(address)' 2>/dev/null || true)"
printf '\nGALB created for %s\n' "$PROJECT"
if [[ -n "$IP" ]]; then
  printf '  IP address: %s\n' "$IP"
  printf '  DNS: point %s -> %s via an A record\n' "$HOSTNAME" "$IP"
else
  printf '  DNS: point %s -> the IP of %s via an A record\n' "$HOSTNAME" "$IP_NAME"
fi
printf '  Cert status: gcloud compute ssl-certificates describe %s --global --project=%s\n' "$CERT_NAME" "$PROJECT"
printf '  The Google-managed cert provisions automatically once DNS resolves.\n'
