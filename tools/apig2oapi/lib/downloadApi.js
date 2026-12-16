'use strict';

const fs = require('fs');
const http = require('http');
const https = require('https');
const path = require('path');

function buildRevisionBundleUrl(opts) {
  const rawBase = (opts.baseuri || 'https://api.enterprise.apigee.com').trim().replace(/\/+$/, '');
  const baseWithV1 = rawBase.endsWith('/v1') ? rawBase : `${rawBase}/v1`;
  const org = encodeURIComponent(opts.organization);
  const api = encodeURIComponent(opts.api);
  const rev = encodeURIComponent(String(opts.revision));
  return `${baseWithV1}/organizations/${org}/apis/${api}/revisions/${rev}?format=bundle`;
}

function buildAuthHeader(opts) {
  const token = opts.token || process.env.APIGEE_TOKEN || '';
  if (token) {
    return `Bearer ${token}`;
  }
  const username = opts.username || process.env.APIGEE_EDGE_USER || '';
  const password = opts.password !== undefined ? opts.password : (process.env.APIGEE_EDGE_PASSWORD || '');
  if (username && password) {
    const encoded = Buffer.from(`${username}:${password}`, 'utf8').toString('base64');
    return `Basic ${encoded}`;
  }
  return '';
}

function downloadProxy(opts, cb) {
  if (!opts || !opts.organization || !opts.api || !opts.revision) {
    cb(new Error('organization, api, and revision must all be specified'));
    return;
  }

  let targetUrl;
  try {
    targetUrl = new URL(buildRevisionBundleUrl(opts));
  } catch (err) {
    cb(err);
    return;
  }

  const outFile = opts.file ? opts.file : `${opts.api}.zip`;
  const headers = {
    Accept: '*/*'
  };
  const authHeader = buildAuthHeader(opts);
  if (authHeader) {
    headers.Authorization = authHeader;
  }

  const reqOpts = {
    method: 'GET',
    headers
  };

  if (targetUrl.protocol === 'https:') {
    if (opts.cafile) {
      reqOpts.ca = opts.cafile
        .split(',')
        .map((f) => f.trim())
        .filter(Boolean)
        .map((f) => fs.readFileSync(f));
    }
    if (opts.insecure) {
      reqOpts.rejectUnauthorized = false;
    }
  }

  if (opts.debug) {
    process.stderr.write(`GET ${targetUrl.toString()}\n`);
  }

  const client = targetUrl.protocol === 'http:' ? http : https;
  const req = client.request(targetUrl, reqOpts, (res) => {
    const chunks = [];
    res.on('data', (chunk) => chunks.push(chunk));
    res.on('end', () => {
      const body = Buffer.concat(chunks);
      if (res.statusCode !== 200) {
        const preview = body.toString('utf8').slice(0, 500);
        cb(new Error(`Received HTTP ${res.statusCode} when fetching proxy: ${preview}`));
        return;
      }
      try {
        fs.mkdirSync(path.dirname(path.resolve(outFile)), { recursive: true });
        fs.writeFileSync(outFile, body, { mode: 0o600 });
      } catch (writeErr) {
        cb(writeErr);
        return;
      }
      if (!opts.quiet) {
        console.log(`Downloaded Bundle from Apigee: ${outFile}`);
      }
      cb(null, outFile);
    });
  });

  req.on('error', (err) => cb(err));
  req.end();
}

module.exports = {
  downloadProxy,
  buildRevisionBundleUrl
};
