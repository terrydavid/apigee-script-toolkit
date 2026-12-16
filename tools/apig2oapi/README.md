# apig2oapi (`apigee2openapi`)

Converts an Apigee API proxy bundle (`.zip` or unpacked `apiproxy/` directory) into an **OpenAPI 2.0 (Swagger)** or **OpenAPI 3.0.3** JSON specification.

Adapted and modernized from [`apigee2openapi`](https://github.com/anil614sagar/apigee2openapi) (MIT License) with Apigee X / hybrid compatibility, zero vulnerable dependencies, Zip-Slip protection, directory input support, and OpenAPI 3.0 output support.

## Usage

### Via `apigee` CLI (Apigee X, hybrid, Edge, and OPDK)

Uses your active `apigee` profile/credentials to download the proxy revision bundle (or inspect a local checkout) and generate the OpenAPI spec:

```bash
# Latest revision from Apigee -> ./orders-openapi.json
apigee proxy openapi orders -e https://api.example.com

# Currently deployed revision in --env, OpenAPI 3.0, printed to stdout
apigee proxy openapi orders --deployed -e https://api.example.com --oas3 -o -

# Local proxy directory or zip (no API calls needed when --dir or --bundle is passed)
apigee proxy openapi orders --dir ./orders -e https://api.example.com -o ./orders-openapi.json
```

### Standalone (`bin/apigee2openapi` / `bin/apig2oapi`)

Works directly without an `apigee` profile:

```bash
# From a local .zip bundle into a destination directory
apigee2openapi -l ./orders-rev3.zip -n orders -e https://api.example.com -d ./out

# From a local unpacked proxy directory into a single file
apig2oapi -l ./orders -e https://api.example.com -o ./orders-openapi.json

# Generate OpenAPI 3.0.3 to stdout
apig2oapi -l ./orders -e https://api.example.com --oas3 -o -
```
