#!/usr/bin/env bash
# ABOUTME: Tests for setup/dns.sh — Cloud DNS zone and record management.
# ABOUTME: Covers plan/apply, add, rm, show subcommands and validation.
. "$(dirname "$0")/lib.sh"

DNS="$ROOT/setup/dns.sh"
BASE=(--domain example.com --project p1)

plan() { run "$DNS" plan "$@"; }

test_plan_shows_enable_api_and_create_zone() {
  plan "${BASE[@]}"
  assert_status "plan" 0
  assert_contains "enable api" "$OUT" "services enable dns.googleapis.com"
  assert_contains "create zone" "$OUT" "dns managed-zones create example-com"
  assert_contains "dns name" "$OUT" "--dns-name=example.com."
  assert_contains "visibility" "$OUT" "--visibility=public"
}

test_domain_derives_zone_name() {
  plan --domain my.sub.example.org --project p1
  assert_status "plan" 0
  assert_contains "derived zone" "$OUT" "dns managed-zones create my-sub-example-org"
  assert_contains "dns name" "$OUT" "--dns-name=my.sub.example.org."
}

test_zone_name_override() {
  plan "${BASE[@]}" --zone-name custom-zone
  assert_status "plan" 0
  assert_contains "custom zone" "$OUT" "dns managed-zones create custom-zone"
}

test_custom_description() {
  plan "${BASE[@]}" --description "My DNS zone"
  assert_status "plan" 0
  assert_contains "desc" "$OUT" "--description=My DNS zone"
}

test_plan_header_shows_summary() {
  plan "${BASE[@]}"
  assert_status "plan" 0
  assert_contains "project" "$OUT" "p1"
  assert_contains "domain" "$OUT" "example.com"
}

test_domain_is_required() {
  plan --project p1
  assert_status "missing domain" 1
  assert_contains "why" "$ERR" "--domain"
}

test_validation_rejects_bad_characters() {
  plan --domain 'example;.com' --project p1
  assert_status "bad domain" 1
  assert_contains "why" "$ERR" "invalid"
}

test_apply_needs_yes_or_tty() {
  export FAKE_GCLOUD_LOG="$T/gcloud.log"
  run "$DNS" apply "${BASE[@]}"
  assert_status "needs confirmation" 1
  assert_contains "why" "$ERR" "--yes"
}

test_apply_runs_gcloud_commands() {
  export FAKE_GCLOUD_LOG="$T/gcloud.log"
  run "$DNS" apply --yes "${BASE[@]}"
  assert_status "apply" 0
  local log
  log="$(cat "$FAKE_GCLOUD_LOG")"
  assert_contains "enable" "$log" "services enable dns.googleapis.com"
  assert_contains "create zone" "$log" "dns managed-zones create example-com"
}

test_apply_continues_past_already_exists() {
  export FAKE_GCLOUD_LOG="$T/gcloud.log"
  export FAKE_GCLOUD_EXISTS="dns managed-zones create"
  run "$DNS" apply --yes "${BASE[@]}"
  assert_status "apply" 0
  assert_contains "already exists" "$ERR" "already exists"
}

test_apply_stops_on_other_errors() {
  run "$DNS" apply --yes "${BASE[@]}"
  assert_status "gcloud failure" 1
}

test_add_creates_record() {
  export FAKE_GCLOUD_LOG="$T/gcloud.log"
  run "$DNS" add "${BASE[@]}" --name apis.example.com --type A --data 1.2.3.4 --yes
  assert_status "add" 0
  local log
  log="$(cat "$FAKE_GCLOUD_LOG")"
  assert_contains "create" "$log" "dns record-sets create apis.example.com."
  assert_contains "type" "$log" "--type=A"
  assert_contains "data" "$log" "--rrdatas=1.2.3.4"
  assert_contains "zone" "$log" "--zone=example-com"
  assert_contains "ttl" "$log" "--ttl=300"
}

test_add_short_name_expands_to_fqdn() {
  export FAKE_GCLOUD_LOG="$T/gcloud.log"
  run "$DNS" add "${BASE[@]}" --name apis --type A --data 1.2.3.4 --yes
  assert_status "add short" 0
  local log
  log="$(cat "$FAKE_GCLOUD_LOG")"
  assert_contains "expanded" "$log" "dns record-sets create apis.example.com."
}

test_add_full_fqdn_no_doubling() {
  export FAKE_GCLOUD_LOG="$T/gcloud.log"
  run "$DNS" add "${BASE[@]}" --name apis.example.com. --type A --data 1.2.3.4 --yes
  assert_status "add fqdn" 0
  local log
  log="$(cat "$FAKE_GCLOUD_LOG")"
  assert_contains "no double" "$log" "dns record-sets create apis.example.com."
  assert_not_contains "no double dot" "$log" "apis.example.com.."
}

test_add_falls_back_to_update_on_exists() {
  export FAKE_GCLOUD_LOG="$T/gcloud.log"
  export FAKE_GCLOUD_EXISTS="dns record-sets create"
  run "$DNS" add "${BASE[@]}" --name apis --type A --data 1.2.3.4 --yes
  assert_status "add update" 0
  local log
  log="$(cat "$FAKE_GCLOUD_LOG")"
  assert_contains "update" "$log" "dns record-sets update apis.example.com."
}

test_add_custom_ttl() {
  export FAKE_GCLOUD_LOG="$T/gcloud.log"
  run "$DNS" add "${BASE[@]}" --name apis --type A --data 1.2.3.4 --ttl 3600 --yes
  assert_status "add ttl" 0
  local log
  log="$(cat "$FAKE_GCLOUD_LOG")"
  assert_contains "ttl" "$log" "--ttl=3600"
}

test_add_requires_name_type_data() {
  export FAKE_GCLOUD_LOG="$T/gcloud.log"
  run "$DNS" add "${BASE[@]}" --type A --data 1.2.3.4 --yes
  assert_status "missing name" 1
  assert_contains "why name" "$ERR" "--name"
  run "$DNS" add "${BASE[@]}" --name apis --data 1.2.3.4 --yes
  assert_status "missing type" 1
  assert_contains "why type" "$ERR" "--type"
  run "$DNS" add "${BASE[@]}" --name apis --type A --yes
  assert_status "missing data" 1
  assert_contains "why data" "$ERR" "--data"
}

test_rm_deletes_record() {
  export FAKE_GCLOUD_LOG="$T/gcloud.log"
  run "$DNS" rm "${BASE[@]}" --name apis --type A --yes
  assert_status "rm" 0
  local log
  log="$(cat "$FAKE_GCLOUD_LOG")"
  assert_contains "delete" "$log" "dns record-sets delete apis.example.com."
  assert_contains "type" "$log" "--type=A"
  assert_contains "zone" "$log" "--zone=example-com"
}

test_rm_requires_name_and_type() {
  export FAKE_GCLOUD_LOG="$T/gcloud.log"
  run "$DNS" rm "${BASE[@]}" --type A --yes
  assert_status "missing name" 1
  run "$DNS" rm "${BASE[@]}" --name apis --yes
  assert_status "missing type" 1
}

test_show_calls_describe_and_list() {
  export FAKE_GCLOUD_LOG="$T/gcloud.log"
  run "$DNS" show "${BASE[@]}"
  assert_status "show" 0
  local log
  log="$(cat "$FAKE_GCLOUD_LOG")"
  assert_contains "describe" "$log" "dns managed-zones describe example-com"
  assert_contains "list" "$log" "dns record-sets list --zone=example-com"
}

test_help_shows_usage() {
  run "$DNS" --help
  assert_status "help" 0
  assert_contains "subcommands" "$OUT" "plan"
  assert_contains "add" "$OUT" "add"
  assert_contains "domain" "$OUT" "--domain"
}

run_tests
