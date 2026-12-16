'use strict';

const pkg = require('../../package.json');

function version() {
  return pkg.version;
}

function helpText(progName) {
  const cmd = progName || 'apigee2openapi';
  return [
    `Usage: ${cmd} [options]`,
    '',
    'Generates an OpenAPI 2.0 (Swagger) or 3.0 JSON specification from an Apigee API proxy bundle.',
    '',
    'Options:',
    '  -V, --version                 Output the version number',
    '  -d, --destination <dir>       Destination directory for extracted bundle and generated spec(s)',
    '  -o, --output <file>           Write generated OpenAPI JSON to <file> (use "-" for stdout)',
    '  -l, --local <path>            Local API proxy bundle (.zip or directory containing apiproxy/)',
    '  -n, --name <name>             API proxy name (auto-detected for local bundles when omitted)',
    '  -e, --endpoint <url>          API proxy base URL, e.g. https://api.example.com',
    '  -b, --baseuri <url>           Management API base URI (default: https://apigee.googleapis.com or https://api.enterprise.apigee.com)',
    '      --org <org>               Apigee organization (or APIGEE_ORG)',
    '  -r, --revision <rev>          API proxy revision number when downloading from Apigee',
    '  -u, --username <user>         Basic-auth username for Edge/OPDK (password from APIGEE_EDGE_PASSWORD)',
    '      --token-stdin             Read management API bearer token from stdin (or set APIGEE_TOKEN)',
    '      --openapi <2.0|3.0>       Target OpenAPI version (default: 2.0)',
    '      --oas3                    Shorthand for --openapi 3.0',
    '      --insecure                Skip TLS certificate verification on management API downloads',
    '      --cafile <files>          Comma-separated CA PEM bundle path(s)',
    '      --quiet                   Suppress informational status messages on stdout',
    '  -h, --help                    Display help for command',
    '',
    'Examples:',
    `  $ ${cmd} --help`,
    `  $ ${cmd} -l ./orders-rev3.zip -n orders -e https://api.example.com -d ./out`,
    `  $ ${cmd} -l ./orders -e https://api.example.com -o ./orders-openapi.json`,
    `  $ ${cmd} -l ./orders -e https://api.example.com --oas3 -o -`,
    `  $ apigee proxy openapi orders -e https://api.example.com`,
    ''
  ].join('\n');
}

function parseArgs(argv) {
  const args = Array.isArray(argv) ? argv.slice(2) : [];
  const opts = {
    openapiVersion: '2.0',
    quiet: false
  };

  function takeValue(flag, idx) {
    if (idx + 1 >= args.length) {
      const err = new Error(`option '${flag}' argument missing`);
      err.code = 'ARG_MISSING';
      throw err;
    }
    return args[idx + 1];
  }

  for (let i = 0; i < args.length; i += 1) {
    const a = args[i];
    if (a === '-h' || a === '--help') {
      opts.help = true;
    } else if (a === '-V' || a === '--version') {
      opts.showVersion = true;
    } else if (a === '-d' || a === '--destination') {
      opts.destination = takeValue(a, i);
      i += 1;
    } else if (a.startsWith('--destination=')) {
      opts.destination = a.slice('--destination='.length);
    } else if (a === '-o' || a === '--output') {
      opts.outputFile = takeValue(a, i);
      i += 1;
    } else if (a.startsWith('--output=')) {
      opts.outputFile = a.slice('--output='.length);
    } else if (a === '-l' || a === '--local') {
      opts.file = takeValue(a, i);
      i += 1;
    } else if (a.startsWith('--local=')) {
      opts.file = a.slice('--local='.length);
    } else if (a === '-n' || a === '--name') {
      opts.api = takeValue(a, i);
      i += 1;
    } else if (a.startsWith('--name=')) {
      opts.api = a.slice('--name='.length);
    } else if (a === '-e' || a === '--endpoint') {
      opts.proxyEndPoint = takeValue(a, i);
      i += 1;
    } else if (a.startsWith('--endpoint=')) {
      opts.proxyEndPoint = a.slice('--endpoint='.length);
    } else if (a === '-b' || a === '--baseuri') {
      opts.baseuri = takeValue(a, i);
      i += 1;
    } else if (a.startsWith('--baseuri=')) {
      opts.baseuri = a.slice('--baseuri='.length);
    } else if (a === '--org' || a === '--organization') {
      opts.organization = takeValue(a, i);
      i += 1;
    } else if (a.startsWith('--org=')) {
      opts.organization = a.slice('--org='.length);
    } else if (a.startsWith('--organization=')) {
      opts.organization = a.slice('--organization='.length);
    } else if (a === '-r' || a === '--revision') {
      opts.revision = takeValue(a, i);
      i += 1;
    } else if (a.startsWith('--revision=')) {
      opts.revision = a.slice('--revision='.length);
    } else if (a === '-u' || a === '--username') {
      opts.username = takeValue(a, i);
      i += 1;
    } else if (a.startsWith('--username=')) {
      opts.username = a.slice('--username='.length);
    } else if (a === '--token-stdin') {
      opts.tokenStdin = true;
    } else if (a === '--openapi') {
      opts.openapiVersion = takeValue(a, i);
      i += 1;
    } else if (a.startsWith('--openapi=')) {
      opts.openapiVersion = a.slice('--openapi='.length);
    } else if (a === '--oas3') {
      opts.openapiVersion = '3.0';
    } else if (a === '--insecure') {
      opts.insecure = true;
    } else if (a === '--cafile') {
      opts.cafile = takeValue(a, i);
      i += 1;
    } else if (a.startsWith('--cafile=')) {
      opts.cafile = a.slice('--cafile='.length);
    } else if (a === '--quiet' || a === '-q') {
      opts.quiet = true;
    } else if (a === '--debug') {
      opts.debug = true;
    } else {
      const err = new Error(`unknown option '${a}'`);
      err.code = 'UNKNOWN_OPTION';
      throw err;
    }
  }

  if (opts.openapiVersion === '2' || opts.openapiVersion === '2.0') {
    opts.openapiVersion = '2.0';
  } else if (opts.openapiVersion === '3' || opts.openapiVersion === '3.0' || opts.openapiVersion === '3.0.3') {
    opts.openapiVersion = '3.0';
  } else {
    const err = new Error(`unsupported --openapi version '${opts.openapiVersion}' (use 2.0 or 3.0)`);
    err.code = 'BAD_OPENAPI_VERSION';
    throw err;
  }

  if (opts.outputFile === '-') {
    opts.quiet = true;
  }

  return opts;
}

module.exports = {
  version,
  helpText,
  parseArgs
};
