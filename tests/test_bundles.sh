#!/usr/bin/env bash
# Proxy / shared flow revision logic on both platforms.
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

test_latest_and_deployed_x() {
  use_x
  route GET '/apis/p1/revisions$' 200 '["1","10","2"]'
  route GET '/environments/test/apis/p1/deployments$' 200 '{"deployments":[{"environment":"test","apiProxy":"p1","revision":"2"}]}'
  run "$APIGEE" proxy latest p1
  assert_eq "numeric max" "10" "$OUT"
  run "$APIGEE" proxy deployed p1
  assert_eq "deployed" "2" "$OUT"
}

test_deployed_edge_and_not_deployed() {
  use_edge
  route GET '/environments/test/sharedflows/sf1/deployments$' 200 '{"name":"sf1","revision":[{"name":"4","state":"deployed"}]}'
  route GET '/environments/test/sharedflows/sf2/deployments$' 400 '{"code":"distribution.ApplicationNotDeployed"}'
  run "$APIGEE" sharedflow deployed sf1
  assert_eq "edge deployed" "4" "$OUT"
  run "$APIGEE" sharedflow deployed sf2
  assert_status "not deployed is not an error" 0
  assert_eq "empty" "" "$OUT"
}

test_deployed_all_envs_both_formats() {
  use_edge
  route GET '/organizations/org1/apis/p1/deployments$' 200 '{"environment":[{"name":"prod","revision":[{"name":"3"}]},{"name":"test","revision":[{"name":"5"}]}]}'
  run "$APIGEE" proxy deployed p1 --all-envs
  assert_eq "edge" "prod 3
test 5" "$OUT"
  use_x
  : >"$FAKE_CURL_ROUTES"
  route GET '/organizations/org1/apis/p1/deployments$' 200 '{"deployments":[{"environment":"prod","revision":"3"}]}'
  run "$APIGEE" proxy deployed p1 --all-envs
  assert_eq "x" "prod 3" "$OUT"
}

test_deployed_flags_work_in_any_position() {
  use_edge
  route GET '/organizations/org1/apis/p1/deployments$' 200 '{"environment":[{"name":"prod","revision":[{"name":"3"}]}]}'
  route GET '/environments/test/apis/p1/deployments$' 200 '{"name":"p1","revision":[{"name":"2"}]}'
  run "$APIGEE" proxy deployed --all-envs p1
  assert_status "flag first" 0
  assert_eq "flag before name" "prod 3" "$OUT"
  run "$APIGEE" proxy deployed p1
  assert_eq "env only" "2" "$OUT"
  run "$APIGEE" proxy deployed --all-envs
  assert_status "no name" 1
  assert_contains "missing name" "$ERR" "missing NAME"
  run "$APIGEE" proxy deployed --bogus p1
  assert_status "unknown flag" 1
  assert_contains "unknown option" "$ERR" "unknown option --bogus"
  run "$APIGEE" proxy latest --all-envs
  assert_status "option is not a name" 1
  assert_contains "latest rejects option" "$ERR" "unknown option --all-envs"
}

test_clean_revisions_keeps_newest_and_deployed() {
  use_x
  route GET '/apis/p1/revisions$' 200 '["1","2","3","4","5","6","7"]'
  route GET '/organizations/org1/apis/p1/deployments$' 200 '{"deployments":[{"environment":"prod","revision":"2"}]}'
  run "$APIGEE" --dry-run proxy clean-revisions p1 --keep 3
  assert_status "clean" 0
  local deletes
  deletes="$(printf '%s\n' "$OUT" | grep 'DRY-RUN: DELETE' | sed 's#.*/revisions/##')"
  assert_eq "deletes 1,3,4 only" "1
3
4" "$deletes"
}

test_delete_revision_expands_ranges_and_skips_deployed() {
  use_edge
  route GET '/organizations/org1/sharedflows/sf1/deployments$' 200 '{"environment":[{"name":"test","revision":[{"name":"4"}]}]}'
  run "$APIGEE" --yes sharedflow delete-revision sf1 3-5 8
  assert_status "delete" 0
  assert_contains "skip deployed" "$ERR" "skipping sharedflow sf1 revision 4"
  local deletes
  deletes="$(grep '^=== DELETE' "$FAKE_CURL_LOG" | sed 's#.*/revisions/##')"
  assert_eq "deleted" "3
5
8" "$deletes"
}

test_undeploy_defaults_to_deployed_revision() {
  use_x
  route GET '/environments/test/apis/p1/deployments$' 200 '{"deployments":[{"revision":"6"}]}'
  run "$APIGEE" --yes proxy undeploy p1
  assert_status "undeploy" 0
  assert_contains "delete deployment" "$(curl_log)" "=== DELETE https://apigee.googleapis.com/v1/organizations/org1/environments/test/apis/p1/revisions/6/deployments"
}

test_deploy_edge_override_and_service_account_x_only() {
  use_edge
  run "$APIGEE" --yes proxy deploy p1 3
  assert_status "deploy" 0
  assert_contains "edge deploy" "$(curl_log)" "=== POST https://api.enterprise.apigee.com/v1/organizations/org1/environments/test/apis/p1/revisions/3/deployments?override=true"
  assert_contains "form content type" "$(curl_log)" "header: Content-Type: application/x-www-form-urlencoded"
  run "$APIGEE" --yes proxy deploy p1 3 --service-account sa@example.com
  assert_status "sa on edge" 1
  assert_contains "sa msg" "$ERR" "not supported on Apigee Edge"
}

test_import_zips_directory() {
  use_x
  mkdir -p "$T/src/apiproxy/policies"
  printf '<APIProxy name="p1"/>' >"$T/src/apiproxy/p1.xml"
  route POST '/organizations/org1/apis\?action=import&name=p1&validate=true$' 200 '{"name":"p1","revision":"8"}'
  run "$APIGEE" --yes proxy import p1 "$T/src" --validate
  assert_status "import" 0
  assert_eq "new revision" "8" "$OUT"
  assert_contains "multipart" "$(curl_log)" "form: file=@"
  run "$APIGEE" --yes proxy import p1 "$T/src/apiproxy/policies"
  assert_status "bad dir" 1
}

test_compare_two_revisions() {
  use_x
  command -v zip >/dev/null && command -v unzip >/dev/null || return 0
  mkdir -p "$T/r1/apiproxy" "$T/r2/apiproxy"
  printf 'a\n' >"$T/r1/apiproxy/x.xml"
  printf 'b\n' >"$T/r2/apiproxy/x.xml"
  (cd "$T/r1" && zip -qr "$T/r1.zip" apiproxy)
  (cd "$T/r2" && zip -qr "$T/r2.zip" apiproxy)
  printf '%s %s %s %s\n' GET '/apis/p1/revisions/1\?format=bundle$' 200 "$T/r1.zip" >>"$FAKE_CURL_ROUTES"
  printf '%s %s %s %s\n' GET '/apis/p1/revisions/2\?format=bundle$' 200 "$T/r2.zip" >>"$FAKE_CURL_ROUTES"
  run "$APIGEE" proxy compare p1 1 2
  assert_status "differs" 1
  assert_contains "diff" "$OUT" "-a"
  assert_contains "diff" "$OUT" "+b"
  run "$APIGEE" proxy compare p1 1 --dir "$T/r1"
  assert_status "same as local" 0
}

test_deploy_carries_forward_override_and_suppress_sa() {
  use_x
  export APIGEE_SERVICE_ACCOUNT=default-sa@org1.iam.gserviceaccount.com
  route GET '/environments/test/sharedflows/sf1/deployments$' 200 \
    '{"deployments":[{"environment":"test","apiProxy":"sf1","revision":"3","serviceAccount":"projects/-/serviceAccounts/active-sa@org1.iam.gserviceaccount.com"}]}'
  run "$APIGEE" --yes sharedflow deploy sf1 4
  assert_status "carry forward" 0
  assert_contains "active sa msg" "$ERR" "using service account from active deployment in test: active-sa@org1.iam.gserviceaccount.com"
  assert_contains "active sa in query" "$(curl_log)" "sharedflows/sf1/revisions/4/deployments?override=true&serviceAccount=active-sa%40org1.iam.gserviceaccount.com"

  : >"$FAKE_CURL_LOG"
  run "$APIGEE" --yes sharedflow deploy sf1 4 --service-account explicit-sa@org1.iam.gserviceaccount.com
  assert_status "explicit override" 0
  assert_contains "explicit sa in query" "$(curl_log)" "serviceAccount=explicit-sa%40org1.iam.gserviceaccount.com"

  : >"$FAKE_CURL_LOG"
  run "$APIGEE" --yes sharedflow deploy sf1 4 --no-service-account
  assert_status "no-service-account" 0
  assert_contains "deployed without sa" "$(curl_log)" "sharedflows/sf1/revisions/4/deployments?override=true"
  assert_not_contains "sa suppressed" "$(curl_log)" "serviceAccount="
}

test_deploy_attaches_profile_sa_only_when_bundle_needs_gcp_auth() {
  use_x
  command -v zip >/dev/null && command -v unzip >/dev/null || return 0
  export APIGEE_SERVICE_ACCOUNT=runtime-sa@org1.iam.gserviceaccount.com

  mkdir -p "$T/log/sharedflowbundle/policies" "$T/cors/sharedflowbundle/policies"
  cat >"$T/log/sharedflowbundle/policies/ml.xml" <<'EOF'
<MessageLogging name="ML-1">
  <CloudLogging><LogName>projects/org1/logs/test</LogName></CloudLogging>
</MessageLogging>
EOF
  cat >"$T/cors/sharedflowbundle/policies/am.xml" <<'EOF'
<!-- <CloudLogging/> and <GoogleAccessToken/> in comments must be ignored -->
<BasicAuthentication name="BA-1"/>
EOF
  (cd "$T/log" && zip -qr "$T/log.zip" sharedflowbundle)
  (cd "$T/cors" && zip -qr "$T/cors.zip" sharedflowbundle)

  route GET '/environments/test/sharedflows/sf_log/deployments$' 404 '{}'
  printf '%s %s %s %s\n' GET '/sharedflows/sf_log/revisions/2\?format=bundle$' 200 "$T/log.zip" >>"$FAKE_CURL_ROUTES"
  route GET '/environments/test/sharedflows/sf_cors/deployments$' 200 '{"deployments":[{"environment":"test","apiProxy":"sf_cors","revision":"1"}]}'
  printf '%s %s %s %s\n' GET '/sharedflows/sf_cors/revisions/2\?format=bundle$' 200 "$T/cors.zip" >>"$FAKE_CURL_ROUTES"

  local xml_engine
  for xml_engine in auto shell; do
    : >"$FAKE_CURL_LOG"
    APIGEE_XML_ENGINE="$xml_engine" run "$APIGEE" --yes sf deploy sf_log 2
    assert_status "sf_log ($xml_engine)" 0
    assert_contains "reason logged ($xml_engine)" "$ERR" "bundle uses <CloudLogging>"
    assert_contains "sa attached ($xml_engine)" "$(curl_log)" "sharedflows/sf_log/revisions/2/deployments?override=true&serviceAccount=runtime-sa%40org1.iam.gserviceaccount.com"

    : >"$FAKE_CURL_LOG"
    APIGEE_XML_ENGINE="$xml_engine" run "$APIGEE" --yes sf deploy sf_cors 2
    assert_status "sf_cors ($xml_engine)" 0
    assert_contains "deployed ($xml_engine)" "$(curl_log)" "sharedflows/sf_cors/revisions/2/deployments?override=true"
    assert_not_contains "no sa attached ($xml_engine)" "$(curl_log)" "serviceAccount="
  done
}

test_push_zips_imports_and_deploys_with_auto_source_and_sa() {
  use_x
  command -v zip >/dev/null || return 0
  export APIGEE_SERVICE_ACCOUNT=runtime-sa@org1.iam.gserviceaccount.com

  mkdir -p "$T/repo/sharedflows/sf_log/sharedflowbundle/policies" \
           "$T/repo/sharedflows/sf_cors/sharedflowbundle/policies" \
           "$T/repo/apiproxies/p_idtok/apiproxy/targets"
  printf '<MessageLogging name="ML"><CloudLogging/></MessageLogging>\n' >"$T/repo/sharedflows/sf_log/sharedflowbundle/policies/ml.xml"
  printf '<AssignMessage name="AM"/>\n' >"$T/repo/sharedflows/sf_cors/sharedflowbundle/policies/am.xml"
  printf '<TargetEndpoint name="default"><HTTPTargetConnection><Authentication><GoogleIDToken/></Authentication></HTTPTargetConnection></TargetEndpoint>\n' \
    >"$T/repo/apiproxies/p_idtok/apiproxy/targets/default.xml"

  route GET '/environments/test/sharedflows/sf_log/deployments$' 404 '{}'
  route POST '/organizations/org1/sharedflows\?action=import&name=sf_log&validate=true$' 200 '{"name":"sf_log","revision":"5"}'
  route GET '/environments/test/sharedflows/sf_cors/deployments$' 404 '{}'
  route POST '/organizations/org1/sharedflows\?action=import&name=sf_cors$' 200 '{"name":"sf_cors","revision":"2"}'
  route GET '/environments/test/apis/p_idtok/deployments$' 404 '{}'
  route POST '/organizations/org1/apis\?action=import&name=p_idtok$' 200 '{"name":"p_idtok","revision":"9"}'

  local oldpwd="$PWD"
  cd "$T/repo" || { fail "cd repo"; return 1; }

  run "$APIGEE" --yes sf push sf_log --validate
  assert_status "sf push sf_log" 0
  assert_contains "imported rev" "$ERR" "imported sharedflow sf_log as revision 5"
  assert_contains "cloudlogging detected" "$ERR" "bundle uses <CloudLogging>"
  assert_contains "sf_log deployed with sa" "$(curl_log)" "sharedflows/sf_log/revisions/5/deployments?override=true&serviceAccount=runtime-sa%40org1.iam.gserviceaccount.com"

  : >"$FAKE_CURL_LOG"
  run "$APIGEE" --yes sf push sf_cors
  assert_status "sf push sf_cors" 0
  assert_contains "sf_cors deployed" "$(curl_log)" "sharedflows/sf_cors/revisions/2/deployments?override=true"
  assert_not_contains "sf_cors omits sa" "$(curl_log)" "serviceAccount="

  : >"$FAKE_CURL_LOG"
  run "$APIGEE" --yes proxy push p_idtok
  assert_status "proxy push p_idtok" 0
  assert_contains "idtoken detected" "$ERR" "bundle uses <GoogleIDToken>"
  assert_contains "p_idtok deployed with sa" "$(curl_log)" "apis/p_idtok/revisions/9/deployments?override=true&serviceAccount=runtime-sa%40org1.iam.gserviceaccount.com"

  : >"$FAKE_CURL_LOG"
  run "$APIGEE" --dry-run sf push sf_log
  assert_status "dry-run sf push" 0
  assert_contains "dry-run import" "$OUT" "DRY-RUN: POST https://apigee.googleapis.com/v1/organizations/org1/sharedflows?action=import&name=sf_log"
  assert_contains "dry-run deploy with sa" "$OUT" "DRY-RUN: POST https://apigee.googleapis.com/v1/organizations/org1/environments/test/sharedflows/sf_log/revisions/<new-rev>/deployments?override=true&serviceAccount=runtime-sa%40org1.iam.gserviceaccount.com"
  assert_not_contains "no writes in dry-run" "$(curl_log)" "=== POST"

  cd "$oldpwd" || true
}

run_tests
