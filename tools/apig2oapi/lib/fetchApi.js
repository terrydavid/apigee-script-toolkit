'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');
const readline = require('readline');
const apiBundle = require('./downloadApi');
const proxy = require('./proxy2openapi');
const { extractZip } = require('./zip');

function inferApiNameFromDir(bundleDir) {
  const apiproxyDir = proxy.resolveBundleRoot(bundleDir);
  if (fs.existsSync(apiproxyDir)) {
    const xmls = fs.readdirSync(apiproxyDir)
      .filter((f) => f.toLowerCase().endsWith('.xml'))
      .sort();
    if (xmls.length > 0) {
      return path.basename(xmls[0], path.extname(xmls[0]));
    }
  }
  const base = path.basename(path.resolve(bundleDir));
  return base === 'apiproxy' ? path.basename(path.dirname(path.resolve(bundleDir))) : base;
}

function inferApiNameFromPath(localPath) {
  const base = path.basename(localPath, path.extname(localPath));
  return base.replace(/-rev[0-9]+$/i, '') || 'apiproxy';
}

function listProxyEndpointXmls(bundleRootLocation) {
  const apiproxyDir = proxy.resolveBundleRoot(bundleRootLocation);
  const proxiesDir = path.join(apiproxyDir, 'proxies');
  if (!fs.existsSync(proxiesDir)) {
    return [];
  }
  return fs.readdirSync(proxiesDir)
    .filter((f) => f.toLowerCase().endsWith('.xml'))
    .sort()
    .map((f) => path.join(proxiesDir, f));
}

function generateFromLocation(bundleLocation, options, cb) {
  const opts = Object.assign({}, options);
  delete opts.password;
  delete opts.token;

  if (!opts.api) {
    opts.api = inferApiNameFromDir(bundleLocation);
  }
  if (!opts.proxyEndPoint) {
    opts.proxyEndPoint = 'https://example.com';
  }

  const xmlFiles = listProxyEndpointXmls(bundleLocation);
  if (xmlFiles.length === 0) {
    cb(new Error(`No ProxyEndpoint XML files found under ${proxy.resolveBundleRoot(bundleLocation)}/proxies`), {});
    return;
  }

  opts._multiEndpoints = xmlFiles.length > 1;
  const outputs = [];
  let idx = 0;

  function next() {
    if (idx >= xmlFiles.length) {
      cb(null, { files: outputs });
      return;
    }
    const xmlFile = xmlFiles[idx];
    idx += 1;
    proxy.genopenapi(bundleLocation, opts, xmlFile, (err, reply) => {
      if (err) {
        cb(err, {});
        return;
      }
      if (reply && reply.outputPath) {
        outputs.push(reply.outputPath);
      }
      next();
    });
  }

  next();
}

function generateOpenapi(options, cb) {
  const localPath = options && options.file;
  if (!localPath) {
    cb(new Error('Missing local bundle path'), {});
    return;
  }

  let stat;
  try {
    stat = fs.statSync(localPath);
  } catch (err) {
    cb(new Error(`Bundle not found: ${localPath}`), {});
    return;
  }

  if (stat.isDirectory()) {
    const apiproxyDir = proxy.resolveBundleRoot(localPath);
    if (!fs.existsSync(apiproxyDir)) {
      cb(new Error(`Directory does not contain apiproxy/: ${localPath}`), {});
      return;
    }
    const opts = Object.assign({}, options);
    if (!opts.api) {
      opts.api = inferApiNameFromDir(localPath);
    }
    if (!opts.destination && !opts.outputFile) {
      opts.destination = localPath;
    }
    generateFromLocation(localPath, opts, cb);
    return;
  }

  let tempExtractDir = null;
  let extractTarget = options.destination;
  if (!extractTarget) {
    if (options.outputFile) {
      tempExtractDir = fs.mkdtempSync(path.join(os.tmpdir(), 'apig2oapi-'));
      extractTarget = tempExtractDir;
    } else {
      const guessedApi = options.api || inferApiNameFromPath(localPath);
      extractTarget = path.join(process.cwd(), 'api_bundles', guessedApi);
    }
  }

  try {
    extractZip(localPath, extractTarget);
  } catch (zipErr) {
    if (tempExtractDir) {
      fs.rmSync(tempExtractDir, { recursive: true, force: true });
    }
    cb(zipErr, {});
    return;
  }

  const opts = Object.assign({}, options);
  if (!tempExtractDir) {
    opts.destination = extractTarget;
  }
  if (!opts.api) {
    opts.api = inferApiNameFromDir(extractTarget) || inferApiNameFromPath(localPath);
  }

  generateFromLocation(extractTarget, opts, (err, reply) => {
    if (tempExtractDir) {
      fs.rmSync(tempExtractDir, { recursive: true, force: true });
    }
    cb(err, reply);
  });
}

function promptInteractive(defaults, cb) {
  if (!process.stdin.isTTY) {
    cb(new Error('Missing required options (pass -l <bundle> or --org/--name/--revision in non-interactive mode)'));
    return;
  }

  const rl = readline.createInterface({
    input: process.stdin,
    output: process.stderr
  });

  const questions = [
    { name: 'baseuri', message: 'Base URI', defaultVal: defaults.baseuri || 'https://apigee.googleapis.com' },
    { name: 'organization', message: 'Organization', defaultVal: defaults.organization || process.env.APIGEE_ORG || '' },
    { name: 'api', message: 'API Proxy Name', defaultVal: defaults.api || '' },
    { name: 'revision', message: 'Revision Number', defaultVal: defaults.revision || '1' },
    { name: 'proxyEndPoint', message: 'API Proxy End Point', defaultVal: defaults.proxyEndPoint || 'https://api.example.com' }
  ];

  const hasToken = Boolean(defaults.token || process.env.APIGEE_TOKEN);
  if (!hasToken) {
    questions.splice(2, 0,
      { name: 'username', message: 'User Id (leave blank if APIGEE_TOKEN is set)', defaultVal: defaults.username || process.env.APIGEE_EDGE_USER || '' },
      { name: 'password', message: 'Password', defaultVal: process.env.APIGEE_EDGE_PASSWORD || '', secret: true }
    );
  }

  const answers = Object.assign({}, defaults);
  let i = 0;

  function askNext() {
    if (i >= questions.length) {
      rl.close();
      cb(null, answers);
      return;
    }
    const q = questions[i];
    i += 1;
    const suffix = q.defaultVal && !q.secret ? ` (${q.defaultVal})` : '';
    rl.question(`${q.message}?${suffix}: `, (val) => {
      const trimmed = val.trim();
      answers[q.name] = trimmed || q.defaultVal;
      if (!answers[q.name] && q.name !== 'username' && q.name !== 'password') {
        rl.close();
        cb(new Error(`Missing input: ${q.name}`));
        return;
      }
      askNext();
    });
  }

  askNext();
}

function downloadAndGenerate(answers, options, cb) {
  let tempDir = null;
  let baseDest = options.destination;
  if (!baseDest) {
    if (options.outputFile) {
      tempDir = fs.mkdtempSync(path.join(os.tmpdir(), 'apig2oapi-dl-'));
      baseDest = tempDir;
    } else {
      baseDest = path.join(process.cwd(), 'api_bundles', answers.api);
    }
  } else {
    baseDest = path.join(baseDest, answers.api);
  }

  fs.mkdirSync(baseDest, { recursive: true, mode: 0o700 });
  const zipPath = path.join(baseDest, `${answers.api}.zip`);
  const dlOpts = Object.assign({}, answers, {
    file: zipPath,
    quiet: options.quiet,
    debug: options.debug,
    insecure: options.insecure,
    cafile: options.cafile
  });

  apiBundle.downloadProxy(dlOpts, (dlErr) => {
    delete dlOpts.password;
    delete dlOpts.token;
    if (dlErr) {
      if (tempDir) {
        fs.rmSync(tempDir, { recursive: true, force: true });
      }
      cb(dlErr, {});
      return;
    }

    const genOpts = Object.assign({}, options, {
      destination: tempDir ? undefined : baseDest,
      file: zipPath,
      api: answers.api,
      proxyEndPoint: answers.proxyEndPoint || 'https://example.com'
    });
    delete genOpts.password;
    delete genOpts.token;

    generateOpenapi(genOpts, (genErr, reply) => {
      if (tempDir) {
        fs.rmSync(tempDir, { recursive: true, force: true });
      }
      cb(genErr, reply);
    });
  });
}

function fetchProxy(options, cb) {
  const opts = Object.assign({}, options);
  if (opts.file) {
    generateOpenapi(opts, cb);
    return;
  }

  const org = opts.organization || process.env.APIGEE_ORG || '';
  if (org && opts.api && opts.revision) {
    const defaultBase = (process.env.APIGEE_PLATFORM === 'x' || process.env.APIGEE_PLATFORM === 'hybrid')
      ? 'https://apigee.googleapis.com'
      : (process.env.APIGEE_BASE_URL || 'https://api.enterprise.apigee.com');
    const nonInteractiveAnswers = {
      baseuri: opts.baseuri || defaultBase,
      organization: org,
      username: opts.username || process.env.APIGEE_EDGE_USER || '',
      password: opts.password || process.env.APIGEE_EDGE_PASSWORD || '',
      token: opts.token || process.env.APIGEE_TOKEN || '',
      api: opts.api,
      revision: opts.revision,
      proxyEndPoint: opts.proxyEndPoint || 'https://example.com'
    };
    downloadAndGenerate(nonInteractiveAnswers, opts, cb);
    return;
  }

  promptInteractive(opts, (err, answers) => {
    if (err) {
      cb(err, {});
      return;
    }
    downloadAndGenerate(answers, opts, cb);
  });
}

module.exports = {
  fetchProxy,
  generateOpenapi
};
