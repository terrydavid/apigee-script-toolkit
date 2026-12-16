#!/usr/bin/env bash
# tools/cvtPEM2JWK.js and tools/apig2oapi (bin/apigee2openapi, bin/apig2oapi, apigee proxy openapi).
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

JWK="$ROOT/tools/cvtPEM2JWK.js"
APIGEE2OPENAPI="$ROOT/bin/apigee2openapi"
APIG2OAPI="$ROOT/bin/apig2oapi"

json_get() {
  APIGEE_TOOLKIT_HOME="$ROOT" bash -c '
    apigee_die() { printf "%s\n" "$*" >&2; exit 1; }
    . "$APIGEE_TOOLKIT_HOME/lib/json.sh"
    apigee_json get "$1"' _ "$1"
}

have_node() { command -v node >/dev/null 2>&1; }
have_jose() { have_node && [[ -d "$ROOT/tools/node_modules/node-jose" ]]; }

skip() { printf '  skip %s (%s)\n' "$CURRENT" "$1"; }

make_sample_proxy_dir() {
  local dir="$1"
  mkdir -p "$dir/apiproxy/proxies" "$dir/apiproxy/policies"
  cat >"$dir/apiproxy/weather.xml" <<'EOF'
<APIProxy revision="3" name="weather">
  <DisplayName>Weather Service</DisplayName>
  <Description>Forecast lookup proxy</Description>
</APIProxy>
EOF
  cat >"$dir/apiproxy/proxies/default.xml" <<'EOF'
<ProxyEndpoint name="default">
  <HTTPProxyConnection>
    <BasePath>/v1/weather</BasePath>
  </HTTPProxyConnection>
  <Flows>
    <Flow name="GetForecast">
      <Description>Get city forecast</Description>
      <Request>
        <Step><Name>EV-Request</Name></Step>
        <Step><Name>EV-Response</Name></Step>
      </Request>
      <Response/>
      <Condition>(proxy.pathsuffix MatchesPath "/cities/{city}") and (request.verb = "GET")</Condition>
    </Flow>
  </Flows>
</ProxyEndpoint>
EOF
  cat >"$dir/apiproxy/policies/EV-Request.xml" <<'EOF'
<ExtractVariables name="EV-Request">
  <Source>request</Source>
  <Header name="X-Client-Region"/>
  <QueryParam name="units"/>
</ExtractVariables>
EOF
  cat >"$dir/apiproxy/policies/EV-Response.xml" <<'EOF'
<ExtractVariables name="EV-Response">
  <Source>response</Source>
  <Header name="X-Backend-Only"/>
</ExtractVariables>
EOF
}

test_thumbprint_matches_rfc7638() {
  have_jose || { skip "node-jose not installed"; return 0; }
  command -v openssl >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 || { skip "openssl or python3 missing"; return 0; }
  openssl genrsa -out "$T/k.pem" 2048 >/dev/null 2>&1
  openssl rsa -in "$T/k.pem" -pubout -out "$T/pub.pem" >/dev/null 2>&1
  run node "$JWK" "$T/pub.pem"
  assert_status "thumbprint" 0
  # RFC 7638: SHA-256 over {"e":..,"kty":"RSA","n":..}, base64url without padding.
  local n expect
  n="$(openssl rsa -pubin -in "$T/pub.pem" -noout -modulus | sed 's/Modulus=//')"
  expect="$(python3 -I -c '
import base64, hashlib, sys
n = int(sys.argv[1], 16)
b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
nb = n.to_bytes((n.bit_length() + 7) // 8, "big")
doc = "{\"e\":\"AQAB\",\"kty\":\"RSA\",\"n\":\"%s\"}" % b64(nb)
print(b64(hashlib.sha256(doc.encode()).digest()))' "$n")"
  assert_eq "thumbprint value" "$expect" "$OUT"
}

test_usage_and_bad_input() {
  have_jose || { skip "node-jose not installed"; return 0; }
  run node "$JWK"
  assert_status "no args" 2
  printf 'not a key' >"$T/bad.pem"
  run node "$JWK" "$T/bad.pem"
  assert_status "bad pem" 1
}

test_apigee2openapi_and_apig2oapi_standalone_cli() {
  have_node || { skip "node not installed"; return 0; }
  run "$APIGEE2OPENAPI" --version
  assert_status "apigee2openapi --version" 0
  assert_eq "version" "0.1.10" "$OUT"

  run "$APIG2OAPI" --help
  assert_status "apig2oapi --help" 0
  assert_contains "prog name in help" "$OUT" "Usage: apig2oapi"

  make_sample_proxy_dir "$T/src"
  local xml_mode
  for xml_mode in default builtin; do
    local out_oas3="$T/oas3-${xml_mode}.json"
    if [[ "$xml_mode" == builtin ]]; then
      APIG2OAPI_XML_ENGINE=builtin run "$APIG2OAPI" -l "$T/src" -e https://api.example.com --oas3 -o "$out_oas3"
    else
      run "$APIG2OAPI" -l "$T/src" -e https://api.example.com --oas3 -o "$out_oas3"
    fi
    assert_status "apig2oapi dir oas3 ($xml_mode)" 0
    assert_eq "oas3 version ($xml_mode)" "3.0.3" "$(json_get openapi <"$out_oas3")"
  done

  if command -v zip >/dev/null 2>&1; then
    (cd "$T/src" && zip -qr "$T/weather.zip" apiproxy)
    run "$APIGEE2OPENAPI" -l "$T/weather.zip" -n weather -e https://api.example.com -d "$T/dest"
    assert_status "apigee2openapi zip" 0
    assert_eq "swagger 2.0" "2.0" "$(json_get swagger <"$T/dest/weather.json")"
    assert_eq "host" "api.example.com" "$(json_get host <"$T/dest/weather.json")"
    assert_eq "basePath" "/v1/weather" "$(json_get basePath <"$T/dest/weather.json")"
    assert_contains "path param" "$(cat "$T/dest/weather.json")" '"X-Client-Region"'
    assert_not_contains "ignores response ExtractVariables" "$(cat "$T/dest/weather.json")" 'X-Backend-Only'
  fi
}

test_apigee_proxy_openapi_verb_x_edge_and_local() {
  have_node || { skip "node not installed"; return 0; }
  make_sample_proxy_dir "$T/src"

  use_x
  run "$APIGEE" proxy openapi weather --dir "$T/src" -e https://api.example.com -o "$T/local-spec.json"
  assert_status "local dir via apigee proxy openapi" 0
  assert_eq "no HTTP calls for --dir" "" "$(cat "$FAKE_CURL_LOG")"
  assert_eq "swagger 2.0" "2.0" "$(json_get swagger <"$T/local-spec.json")"

  run "$APIGEE" sharedflow openapi sf1
  assert_status "sharedflow rejects openapi" 1
  assert_contains "unknown verb msg" "$ERR" "unknown sharedflow verb 'openapi'"

  command -v zip >/dev/null 2>&1 || return 0
  (cd "$T/src" && zip -qr "$T/weather.zip" apiproxy)

  route GET '/apis/weather/revisions$' 200 '["1","3"]'
  printf '%s %s %s %s\n' GET '/apis/weather/revisions/3\?format=bundle$' 200 "$T/weather.zip" >>"$FAKE_CURL_ROUTES"
  run "$APIGEE" proxy openapi weather -e https://gw.example.com -o -
  assert_status "apigee proxy openapi on X stdout" 0
  assert_eq "stdout swagger" "2.0" "$(printf '%s' "$OUT" | json_get swagger)"
  assert_eq "stdout host" "gw.example.com" "$(printf '%s' "$OUT" | json_get host)"

  use_edge
  : >"$FAKE_CURL_ROUTES"
  : >"$FAKE_CURL_LOG"
  route GET '/environments/test/apis/weather/deployments$' 200 '{"name":"weather","revision":[{"name":"3","state":"deployed"}]}'
  printf '%s %s %s %s\n' GET '/apis/weather/revisions/3\?format=bundle$' 200 "$T/weather.zip" >>"$FAKE_CURL_ROUTES"
  run "$APIGEE" proxy openapi weather --deployed -o "$T/edge-spec.json"
  assert_status "apigee proxy openapi --deployed on Edge" 0
  assert_eq "edge default host" "org1-test.apigee.net" "$(json_get host <"$T/edge-spec.json")"
}

test_apig2oapi_node_unit_suite() {
  have_node || { skip "node not installed"; return 0; }
  run node --test "$ROOT/tools/apig2oapi/test/apig2oapi.test.js"
  assert_status "node:test suite" 0
}

run_tests
