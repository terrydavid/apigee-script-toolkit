#!/usr/bin/env bash
# ABOUTME: Tests for setup/galb.sh — GALB provisioning for Apigee X PSC orgs.
# ABOUTME: Covers plan output, apply with fake gcloud, validation, and idempotency.
. "$(dirname "$0")/lib.sh"

GALB="$ROOT/setup/galb.sh"
BASE=(--hostname api.example.com --project p1 --region us-central1 --service-attachment projects/tp/regions/us-central1/serviceAttachments/apigee-sa)

plan() { run "$GALB" plan "$@"; }

test_plan_shows_all_eight_steps() {
  plan "${BASE[@]}"
  assert_status "plan" 0
  assert_contains "neg" "$OUT" "network-endpoint-groups create apigee-psc-neg"
  assert_contains "neg type" "$OUT" "--network-endpoint-type=private-service-connect"
  assert_contains "neg sa" "$OUT" "--psc-target-service=projects/tp/regions/us-central1/serviceAttachments/apigee-sa"
  assert_contains "ip" "$OUT" "addresses create apigee-lb-ip --global"
  assert_contains "backend" "$OUT" "backend-services create apigee-backend"
  assert_contains "backend scheme" "$OUT" "--load-balancing-scheme=EXTERNAL_MANAGED"
  assert_contains "add backend" "$OUT" "backend-services add-backend apigee-backend"
  assert_contains "cert" "$OUT" "ssl-certificates create apigee-cert --domains=api.example.com"
  assert_contains "urlmap" "$OUT" "url-maps create apigee-urlmap --default-service=apigee-backend"
  assert_contains "proxy" "$OUT" "target-https-proxies create apigee-https-proxy --url-map=apigee-urlmap --ssl-certificates=apigee-cert"
  assert_contains "fr" "$OUT" "forwarding-rules create apigee-forwarding-rule"
  assert_contains "fr scheme" "$OUT" "--load-balancing-scheme=EXTERNAL_MANAGED"
  assert_contains "fr port" "$OUT" "--ports=443"
}

test_prefix_changes_all_resource_names() {
  plan "${BASE[@]}" --prefix myapp
  assert_status "plan" 0
  assert_contains "neg" "$OUT" "myapp-psc-neg"
  assert_contains "ip" "$OUT" "myapp-lb-ip"
  assert_contains "backend" "$OUT" "myapp-backend"
  assert_contains "cert" "$OUT" "myapp-cert"
  assert_contains "urlmap" "$OUT" "myapp-urlmap"
  assert_contains "proxy" "$OUT" "myapp-https-proxy"
  assert_contains "fr" "$OUT" "myapp-forwarding-rule"
  assert_not_contains "no default prefix" "$OUT" "apigee-psc-neg"
}

test_individual_name_overrides() {
  plan "${BASE[@]}" --neg-name custom-neg --backend-name custom-be --urlmap-name custom-um \
    --proxy-name custom-proxy --fr-name custom-fr
  assert_status "plan" 0
  assert_contains "neg" "$OUT" "network-endpoint-groups create custom-neg"
  assert_contains "backend" "$OUT" "backend-services create custom-be"
  assert_contains "add backend" "$OUT" "backend-services add-backend custom-be"
  assert_contains "urlmap" "$OUT" "url-maps create custom-um --default-service=custom-be"
  assert_contains "proxy" "$OUT" "target-https-proxies create custom-proxy --url-map=custom-um"
  assert_contains "fr" "$OUT" "--target-https-proxy=custom-proxy"
}

test_ip_name_skips_create() {
  plan "${BASE[@]}" --ip-name existing-ip
  assert_status "plan" 0
  assert_not_contains "no ip create" "$OUT" "addresses create"
  assert_contains "uses existing ip" "$OUT" "--address=existing-ip"
}

test_cert_name_skips_create() {
  plan "${BASE[@]}" --cert-name existing-cert
  assert_status "plan" 0
  assert_not_contains "no cert create" "$OUT" "ssl-certificates create"
  assert_contains "uses existing cert" "$OUT" "--ssl-certificates=existing-cert"
}

test_network_and_subnet_are_configurable() {
  plan "${BASE[@]}" --network custom-vpc --subnet custom-sub
  assert_status "plan" 0
  assert_contains "network" "$OUT" "--network=custom-vpc"
  assert_contains "subnet" "$OUT" "--subnet=custom-sub"
}

test_hostname_is_required() {
  plan --project p1 --region us-central1 --service-attachment projects/tp/regions/us-central1/serviceAttachments/apigee-sa
  assert_status "missing hostname" 1
  assert_contains "why" "$ERR" "--hostname"
}

test_service_attachment_is_required_without_auto_discovery() {
  plan --hostname api.example.com --project p1 --region us-central1
  assert_status "missing sa" 1
  assert_contains "why" "$ERR" "--service-attachment"
}

test_region_is_required_without_auto_discovery() {
  plan --hostname api.example.com --project p1 --service-attachment projects/tp/regions/us-central1/serviceAttachments/apigee-sa
  assert_status "missing region" 1
  assert_contains "why" "$ERR" "--region"
}

test_validation_rejects_bad_characters() {
  plan "${BASE[@]}" --prefix 'a;b'
  assert_status "bad prefix" 1
  assert_contains "why" "$ERR" "invalid"
}

test_plan_header_shows_summary() {
  plan "${BASE[@]}"
  assert_status "plan" 0
  assert_contains "project" "$OUT" "p1"
  assert_contains "hostname" "$OUT" "api.example.com"
  assert_contains "region" "$OUT" "us-central1"
}

test_apply_needs_yes_or_tty() {
  export FAKE_GCLOUD_LOG="$T/gcloud.log"
  run "$GALB" apply "${BASE[@]}"
  assert_status "needs confirmation" 1
  assert_contains "why" "$ERR" "--yes"
}

test_apply_runs_all_gcloud_commands() {
  export FAKE_GCLOUD_LOG="$T/gcloud.log"
  run "$GALB" apply --yes "${BASE[@]}"
  assert_status "apply" 0
  local log
  log="$(cat "$FAKE_GCLOUD_LOG")"
  assert_contains "neg" "$log" "network-endpoint-groups create apigee-psc-neg"
  assert_contains "ip" "$log" "addresses create apigee-lb-ip --global"
  assert_contains "backend create" "$log" "backend-services create apigee-backend"
  assert_contains "backend add" "$log" "backend-services add-backend apigee-backend"
  assert_contains "cert" "$log" "ssl-certificates create apigee-cert"
  assert_contains "urlmap" "$log" "url-maps create apigee-urlmap"
  assert_contains "proxy" "$log" "target-https-proxies create apigee-https-proxy"
  assert_contains "fr" "$log" "forwarding-rules create apigee-forwarding-rule"
}

test_apply_continues_past_already_exists() {
  export FAKE_GCLOUD_LOG="$T/gcloud.log"
  export FAKE_GCLOUD_EXISTS="addresses create apigee-lb-ip"
  run "$GALB" apply --yes "${BASE[@]}"
  assert_status "apply" 0
  assert_contains "already exists" "$ERR" "already exists"
  local log
  log="$(cat "$FAKE_GCLOUD_LOG")"
  assert_contains "continued" "$log" "backend-services create"
}

test_apply_stops_on_other_errors() {
  run "$GALB" apply --yes "${BASE[@]}"
  assert_status "gcloud failure stops apply" 1
}

test_help_shows_usage() {
  run "$GALB" --help
  assert_status "help" 0
  assert_contains "usage" "$OUT" "--hostname"
  assert_contains "options" "$OUT" "--prefix"
}

test_auto_discovery_queries_instance() {
  use_x
  export FAKE_GCLOUD_LOG="$T/gcloud.log"
  route GET '/organizations/p1/instances$' 200 '{"instances":[{"name":"inst1","location":"us-east1","serviceAttachment":"projects/tp/regions/us-east1/serviceAttachments/apigee-sa1"}]}'
  route GET '/organizations/p1/instances/inst1$' 200 '{"name":"inst1","location":"us-east1","serviceAttachment":"projects/tp/regions/us-east1/serviceAttachments/apigee-sa1"}'

  plan --hostname api.example.com --project p1
  assert_status "auto plan" 0
  assert_contains "discovered region" "$OUT" "us-east1"
  assert_contains "discovered sa" "$OUT" "apigee-sa1"
}

run_tests
