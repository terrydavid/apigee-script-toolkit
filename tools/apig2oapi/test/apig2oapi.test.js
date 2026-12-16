'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');
const { describe, it } = require('node:test');
const zlib = require('node:zlib');

const cli = require('../lib/util/cli');
const { extractZip } = require('../lib/zip');
const { parseXmlBuiltin, parseXmlString } = require('../lib/xml');
const { downloadProxy } = require('../lib/downloadApi');
const { fetchProxy, generateOpenapi } = require('../lib/fetchApi');

function makeZipBuffer(entries) {
  const localParts = [];
  const centralParts = [];
  let offset = 0;

  for (const entry of entries) {
    const nameBuf = Buffer.from(entry.name, 'utf8');
    const rawData = Buffer.from(entry.content || '', 'utf8');
    const compressed = entry.store ? rawData : zlib.deflateRawSync(rawData);
    const method = entry.store ? 0 : 8;
    const flags = entry.streaming ? 0x0808 : 0x0800;

    const loc = Buffer.alloc(30);
    loc.writeUInt32LE(0x04034b50, 0);
    loc.writeUInt16LE(20, 4);
    loc.writeUInt16LE(flags, 6);
    loc.writeUInt16LE(method, 8);
    loc.writeUInt32LE(0, 14);
    loc.writeUInt32LE(entry.streaming ? 0 : compressed.length, 18);
    loc.writeUInt32LE(entry.streaming ? 0 : rawData.length, 22);
    loc.writeUInt16LE(nameBuf.length, 26);
    loc.writeUInt16LE(0, 28);

    const localChunk = Buffer.concat([loc, nameBuf, compressed]);
    localParts.push(localChunk);

    const cen = Buffer.alloc(46);
    cen.writeUInt32LE(0x02014b50, 0);
    cen.writeUInt16LE(20, 4);
    cen.writeUInt16LE(20, 6);
    cen.writeUInt16LE(flags, 8);
    cen.writeUInt16LE(method, 10);
    cen.writeUInt32LE(0, 16);
    cen.writeUInt32LE(compressed.length, 20);
    cen.writeUInt32LE(rawData.length, 24);
    cen.writeUInt16LE(nameBuf.length, 28);
    cen.writeUInt16LE(0, 30);
    cen.writeUInt16LE(0, 32);
    cen.writeUInt32LE(offset, 42);

    centralParts.push(Buffer.concat([cen, nameBuf]));
    offset += localChunk.length;
  }

  const centralBuf = Buffer.concat(centralParts);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(entries.length, 8);
  eocd.writeUInt16LE(entries.length, 10);
  eocd.writeUInt32LE(centralBuf.length, 12);
  eocd.writeUInt32LE(offset, 16);

  return Buffer.concat([...localParts, centralBuf, eocd]);
}

function sampleBundleEntries() {
  return [
    {
      name: 'apiproxy/orders.xml',
      streaming: true,
      content: [
        '<APIProxy revision="4" name="orders">',
        '  <DisplayName>Orders API</DisplayName>',
        '  <Description>Order management &amp; lookup</Description>',
        '  <CreatedBy>developer@internal.invalid</CreatedBy>',
        '</APIProxy>'
      ].join('\n')
    },
    {
      name: 'apiproxy/proxies/default.xml',
      streaming: true,
      content: [
        '<ProxyEndpoint name="default">',
        '  <HTTPProxyConnection>',
        '    <BasePath>/v1/orders</BasePath>',
        '  </HTTPProxyConnection>',
        '  <Flows>',
        '    <Flow name="GetOrder">',
        '      <Description>Fetch an order by ID</Description>',
        '      <Request>',
        '        <Step><Name>EV-ReqParams</Name></Step>',
        '        <Step><Name>EV-RespIgnore</Name></Step>',
        '      </Request>',
        '      <Response/>',
        '      <Condition>(proxy.pathsuffix MatchesPath "/{orderId}") and (request.verb = "GET")</Condition>',
        '    </Flow>',
        '    <Flow name="CreateOrder">',
        '      <Description>Submit an order</Description>',
        '      <Request>',
        '        <Step><Name>EV-FormParams</Name></Step>',
        '      </Request>',
        '      <Response/>',
        '      <Condition>(proxy.pathsuffix MatchesPath "/") and (request.verb == \'POST\')</Condition>',
        '    </Flow>',
        '  </Flows>',
        '</ProxyEndpoint>'
      ].join('\n')
    },
    {
      name: 'apiproxy/proxies/admin.xml',
      content: [
        '<ProxyEndpoint name="admin">',
        '  <HTTPProxyConnection><BasePath>/v1/orders-admin</BasePath></HTTPProxyConnection>',
        '  <Flows>',
        '    <Flow name="PurgeOrders">',
        '      <Request/>',
        '      <Condition>(proxy.pathsuffix MatchesPath "/purge") and (request.verb = "DELETE")</Condition>',
        '    </Flow>',
        '  </Flows>',
        '</ProxyEndpoint>'
      ].join('\n')
    },
    {
      name: 'apiproxy/policies/EV-ReqParams.xml',
      content: [
        '<ExtractVariables name="EV-ReqParams">',
        '  <Source clearPayload="false">request</Source>',
        '  <Header name="X-Trace-Id"><Pattern ignoreCase="true">{traceId}</Pattern></Header>',
        '  <QueryParam name="expand"><Pattern>{expand}</Pattern></QueryParam>',
        '</ExtractVariables>'
      ].join('\n')
    },
    {
      name: 'apiproxy/policies/EV-RespIgnore.xml',
      content: [
        '<ExtractVariables name="EV-RespIgnore">',
        '  <Source>response</Source>',
        '  <Header name="X-Should-Not-Appear"/>',
        '</ExtractVariables>'
      ].join('\n')
    },
    {
      name: 'apiproxy/policies/EV-FormParams.xml',
      content: [
        '<ExtractVariables name="EV-FormParams">',
        '  <FormParam name="sku"/>',
        '  <FormParam name="quantity"/>',
        '</ExtractVariables>'
      ].join('\n')
    }
  ];
}

describe('apig2oapi unit suite', () => {
  it('returns package version and parses CLI options', () => {
    const pkg = require('../package.json');
    assert.equal(cli.version(), pkg.version);

    const parsed = cli.parseArgs([
      'node', 'apigee2openapi',
      '-l', 'bundle.zip',
      '-n', 'orders',
      '-e', 'https://api.example.com',
      '--oas3',
      '-o', '-'
    ]);
    assert.equal(parsed.file, 'bundle.zip');
    assert.equal(parsed.api, 'orders');
    assert.equal(parsed.proxyEndPoint, 'https://api.example.com');
    assert.equal(parsed.openapiVersion, '3.0');
    assert.equal(parsed.outputFile, '-');
    assert.equal(parsed.quiet, true);

    assert.throws(() => cli.parseArgs(['node', 'apigee2openapi', '--unknown']), /unknown option/);
    assert.throws(() => cli.parseArgs(['node', 'apigee2openapi', '--openapi', '1.2']), /unsupported --openapi/);
  });

  it('generates OpenAPI 2.0 and 3.0.3 specs from streaming ZIP bundles and omits CreatedBy PII', (_, done) => {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'apig2oapi-test-'));
    const zipPath = path.join(tmp, 'orders-rev4.zip');
    const outDir = path.join(tmp, 'out');
    fs.writeFileSync(zipPath, makeZipBuffer(sampleBundleEntries()));

    generateOpenapi({
      file: zipPath,
      destination: outDir,
      proxyEndPoint: 'https://api.example.com:8443',
      quiet: true
    }, (err, reply) => {
      assert.ifError(err);
      assert.equal(reply.files.length, 2);

      const spec2 = JSON.parse(fs.readFileSync(path.join(outDir, 'orders.json'), 'utf8'));
      assert.equal(spec2.swagger, '2.0');
      assert.equal(spec2.info.title, 'Orders API');
      assert.equal(spec2.info.description, 'Order management & lookup');
      assert.equal(spec2.info.version, '4.0.0');
      assert.equal(spec2.info.contact, undefined);
      assert.equal(spec2.host, 'api.example.com:8443');
      assert.deepEqual(spec2.schemes, ['https']);
      assert.equal(spec2.basePath, '/v1/orders');

      const getOp = spec2.paths['/{orderId}'].get;
      assert.equal(getOp.operationId, 'GetOrder');
      assert.equal(getOp.summary, 'Fetch an order by ID');
      assert.deepEqual(getOp.parameters, [
        { name: 'orderId', in: 'path', required: true, type: 'string' },
        { name: 'X-Trace-Id', in: 'header', required: true, type: 'string' },
        { name: 'expand', in: 'query', required: true, type: 'string' }
      ]);

      const postOp = spec2.paths['/'].post;
      assert.deepEqual(postOp.parameters, [
        { name: 'sku', in: 'formData', required: true, type: 'string' },
        { name: 'quantity', in: 'formData', required: true, type: 'string' }
      ]);

      const adminSpec = JSON.parse(fs.readFileSync(path.join(outDir, 'admin.json'), 'utf8'));
      assert.equal(adminSpec.basePath, '/v1/orders-admin');
      assert.ok(adminSpec.paths['/purge'].delete);

      const oas3Out = path.join(tmp, 'oas3', 'spec.json');
      generateOpenapi({
        file: outDir,
        outputFile: oas3Out,
        proxyEndPoint: 'https://api.example.com',
        openapiVersion: '3.0',
        quiet: true
      }, (err3) => {
        assert.ifError(err3);
        const spec3 = JSON.parse(fs.readFileSync(oas3Out, 'utf8'));
        assert.equal(spec3.openapi, '3.0.3');
        assert.deepEqual(spec3.servers, [{ url: 'https://api.example.com/v1/orders' }]);
        assert.deepEqual(spec3.paths['/{orderId}'].get.parameters[0], {
          name: 'orderId',
          in: 'path',
          required: true,
          schema: { type: 'string' }
        });
        assert.deepEqual(
          spec3.paths['/'].post.requestBody.content['application/x-www-form-urlencoded'].schema.required,
          ['sku', 'quantity']
        );
        fs.rmSync(tmp, { recursive: true, force: true });
        done();
      });
    });
  });

  it('builtin XML parser matches xml2js AST shape', (_, done) => {
    const xml = '<ExtractVariables name="EV"><Source clearPayload="false">request</Source><Header name="X-Id"/></ExtractVariables>';
    const builtin = parseXmlBuiltin(xml);
    parseXmlString(xml, (err, viaConfigured) => {
      assert.ifError(err);
      assert.equal(builtin.ExtractVariables.$.name, viaConfigured.ExtractVariables.$.name);
      assert.equal(builtin.ExtractVariables.Source[0]._, viaConfigured.ExtractVariables.Source[0]._);
      assert.equal(builtin.ExtractVariables.Header[0].$.name, viaConfigured.ExtractVariables.Header[0].$.name);
      done();
    });
  });

  it('rejects Zip-Slip path traversal entries', () => {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'apig2oapi-zipslip-'));
    const zipPath = path.join(tmp, 'evil.zip');
    fs.writeFileSync(zipPath, makeZipBuffer([
      { name: '../escaped.txt', content: 'nope' }
    ]));
    assert.throws(() => extractZip(zipPath, path.join(tmp, 'dest')), /traversal/);
    assert.equal(fs.existsSync(path.join(tmp, 'escaped.txt')), false);
    fs.rmSync(tmp, { recursive: true, force: true });
  });

  it('downloads proxy bundle with Authorization header (never query token) and mode 0600', (_, done) => {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'apig2oapi-dltest-'));
    const zipPayload = makeZipBuffer(sampleBundleEntries().slice(0, 2));
    let seenUrl = '';
    let seenAuth = '';

    const server = http.createServer((req, res) => {
      seenUrl = req.url;
      seenAuth = req.headers.authorization || '';
      res.writeHead(200, { 'Content-Type': 'application/zip' });
      res.end(zipPayload);
    });

    server.listen(0, '127.0.0.1', () => {
      const { port } = server.address();
      const outZip = path.join(tmp, 'dl.zip');
      downloadProxy({
        baseuri: `http://127.0.0.1:${port}`,
        organization: 'test-org',
        api: 'orders',
        revision: 4,
        token: 'test-bearer-tok',
        file: outZip,
        quiet: true
      }, (err) => {
        assert.ifError(err);
        assert.equal(seenUrl, '/v1/organizations/test-org/apis/orders/revisions/4?format=bundle');
        assert.equal(seenUrl.includes('access_token'), false);
        assert.equal(seenAuth, 'Bearer test-bearer-tok');
        const mode = fs.statSync(outZip).mode & 0o777;
        assert.equal(mode, 0o600);

        fetchProxy({
          baseuri: `http://127.0.0.1:${port}`,
          organization: 'test-org',
          api: 'orders',
          revision: 4,
          token: 'test-bearer-tok',
          outputFile: path.join(tmp, 'remote-spec.json'),
          proxyEndPoint: 'https://api.example.com',
          quiet: true
        }, (fErr) => {
          server.close();
          assert.ifError(fErr);
          const spec = JSON.parse(fs.readFileSync(path.join(tmp, 'remote-spec.json'), 'utf8'));
          assert.equal(spec.swagger, '2.0');
          assert.equal(spec.info.version, '4.0.0');
          fs.rmSync(tmp, { recursive: true, force: true });
          done();
        });
      });
    });
  });
});
