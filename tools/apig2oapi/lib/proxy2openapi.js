'use strict';

const fs = require('fs');
const path = require('path');
const { parseXmlString } = require('./xml');

const ALLOWED_VERBS = new Set(['get', 'post', 'put', 'delete', 'patch', 'head', 'options']);

function loadXMLDoc(filePath, cb) {
  let fileData;
  try {
    fileData = fs.readFileSync(filePath, 'utf8');
  } catch (ex) {
    cb(ex);
    return;
  }
  parseXmlString(fileData, cb);
}

function resolveBundleRoot(location) {
  if (fs.existsSync(path.join(location, 'apiproxy'))) {
    return path.join(location, 'apiproxy');
  }
  if (path.basename(path.resolve(location)) === 'apiproxy' && fs.existsSync(location)) {
    return location;
  }
  return path.join(location, 'apiproxy');
}

function findApiDescriptorXml(apiproxyDir, apiName) {
  if (apiName) {
    const direct = path.join(apiproxyDir, `${apiName}.xml`);
    if (fs.existsSync(direct)) {
      return direct;
    }
  }
  if (!fs.existsSync(apiproxyDir)) {
    return null;
  }
  const xmls = fs.readdirSync(apiproxyDir)
    .filter((f) => f.toLowerCase().endsWith('.xml'))
    .sort();
  return xmls.length > 0 ? path.join(apiproxyDir, xmls[0]) : null;
}

function textOf(val) {
  if (val == null) return '';
  if (Array.isArray(val)) return textOf(val[0]);
  if (typeof val === 'object') return typeof val._ === 'string' ? val._ : '';
  return String(val);
}

function parseEndpointUrl(rawEndpoint) {
  const raw = (rawEndpoint || '').trim();
  if (!raw) {
    return { scheme: 'https', host: '' };
  }
  const withScheme = /^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(raw) ? raw : `https://${raw}`;
  try {
    const u = new URL(withScheme);
    return {
      scheme: (u.protocol || 'https:').replace(/:$/, ''),
      host: u.host || ''
    };
  } catch (_) {
    const m = /^(https?):\/\/([^/?#]+)/i.exec(withScheme);
    if (m) {
      return { scheme: m[1].toLowerCase(), host: m[2] };
    }
    return { scheme: 'https', host: '' };
  }
}

function extractVerbAndPath(conditionText) {
  if (!conditionText) return null;
  const verbMatch = /request\.verb\s*(?:==|=|Matches|JavaRegex|Equals)\s*(?:"([^"]+)"|'([^']+)')/i.exec(conditionText);
  const pathMatch = /proxy\.pathsuffix\s*(?:MatchesPath|~|==|=|Equals)\s*(?:"([^"]*)"|'([^']*)')/i.exec(conditionText);
  if (!verbMatch || !pathMatch) {
    return null;
  }
  const verb = (verbMatch[1] || verbMatch[2] || '').trim().toLowerCase();
  if (!ALLOWED_VERBS.has(verb)) {
    return null;
  }
  let resourcePath = (pathMatch[1] !== undefined ? pathMatch[1] : pathMatch[2]).trim();
  if (!resourcePath) {
    resourcePath = '/';
  } else if (!resourcePath.startsWith('/')) {
    resourcePath = `/${resourcePath}`;
  }
  return { verb, resourcePath };
}

function pushUniqueParam(opObj, param, openapiVersion) {
  if (!param || !param.name) return;
  if (openapiVersion === '3.0' && param.in === 'formData') {
    if (!opObj.requestBody) {
      opObj.requestBody = {
        required: true,
        content: {
          'application/x-www-form-urlencoded': {
            schema: {
              type: 'object',
              properties: {},
              required: []
            }
          }
        }
      };
    }
    const schema = opObj.requestBody.content['application/x-www-form-urlencoded'].schema;
    if (!schema.properties[param.name]) {
      schema.properties[param.name] = { type: 'string' };
      schema.required.push(param.name);
    }
    return;
  }

  if (!Array.isArray(opObj.parameters)) {
    opObj.parameters = [];
  }
  const exists = opObj.parameters.some((p) => p.name === param.name && p.in === param.in);
  if (exists) return;

  if (openapiVersion === '3.0') {
    opObj.parameters.push({
      name: param.name,
      in: param.in,
      required: Boolean(param.required),
      schema: { type: 'string' }
    });
  } else {
    opObj.parameters.push({
      name: param.name,
      in: param.in,
      required: Boolean(param.required),
      type: 'string'
    });
  }
}

function addParamsFromExtractVariables(paramArr, paramIn, opObj, openapiVersion) {
  if (!Array.isArray(paramArr)) return;
  for (let i = 0; i < paramArr.length; i += 1) {
    const item = paramArr[i];
    const name = item && item.$ && item.$.name;
    if (name) {
      pushUniqueParam(opObj, { name, in: paramIn, required: true }, openapiVersion);
    }
  }
}

function buildOpenapiObject(apiproxyDir, answers, xmlFile, cb) {
  const openapiVersion = answers && answers.openapiVersion === '3.0' ? '3.0' : '2.0';
  const descriptorPath = findApiDescriptorXml(apiproxyDir, answers && answers.api);

  const continueWithDescriptor = (reply) => {
    const openapiJson = {};
    if (openapiVersion === '3.0') {
      openapiJson.openapi = '3.0.3';
    } else {
      openapiJson.swagger = '2.0';
    }

    const apiProxy = (reply && reply.APIProxy) || {};
    const rev = (apiProxy.$ && apiProxy.$.revision) ? String(apiProxy.$.revision) : '1';
    const fallbackTitle = (apiProxy.$ && apiProxy.$.name) || (answers && answers.api) || 'apiproxy';
    const title = textOf(apiProxy.DisplayName) || (answers && answers.api) || fallbackTitle;
    const description = textOf(apiProxy.Description);

    openapiJson.info = {
      description,
      version: `${rev}.0.0`,
      title
    };

    const ep = parseEndpointUrl(answers && answers.proxyEndPoint);

    loadXMLDoc(xmlFile, (errProxy, replyProxy) => {
      if (errProxy) {
        cb(errProxy);
        return;
      }

      const proxyEp = (replyProxy && replyProxy.ProxyEndpoint) || {};
      let basePath = '/';
      if (
        Array.isArray(proxyEp.HTTPProxyConnection) &&
        proxyEp.HTTPProxyConnection[0] &&
        proxyEp.HTTPProxyConnection[0].BasePath
      ) {
        basePath = textOf(proxyEp.HTTPProxyConnection[0].BasePath) || '/';
      }

      if (openapiVersion === '3.0') {
        const cleanBase = basePath === '/' ? '' : basePath.replace(/\/+$/, '');
        const serverUrl = ep.host
          ? `${ep.scheme}://${ep.host}${cleanBase}`
          : (cleanBase || '/');
        openapiJson.servers = [{ url: serverUrl }];
      } else {
        openapiJson.host = ep.host;
        openapiJson.schemes = [ep.scheme];
        openapiJson.basePath = basePath;
      }

      openapiJson.paths = {};

      const flowsBlock = Array.isArray(proxyEp.Flows) ? proxyEp.Flows[0] : proxyEp.Flows;
      const flowList = (flowsBlock && Array.isArray(flowsBlock.Flow)) ? flowsBlock.Flow : [];

      for (let fIdx = 0; fIdx < flowList.length; fIdx += 1) {
        const flow = flowList[fIdx];
        if (!flow || !Array.isArray(flow.Condition) || flow.Condition.length === 0) {
          continue;
        }
        const conditionStr = textOf(flow.Condition[flow.Condition.length - 1]);
        const matched = extractVerbAndPath(conditionStr);
        if (!matched) {
          continue;
        }

        const { verb: resourceVerb, resourcePath } = matched;
        if (!openapiJson.paths[resourcePath]) {
          openapiJson.paths[resourcePath] = {};
        }

        const opObj = {};
        if (flow.$ && flow.$.name) {
          opObj.operationId = flow.$.name;
        }
        const flowSummary = textOf(flow.Description);
        if (flowSummary) {
          opObj.summary = flowSummary;
        }
        opObj.responses = {
          '200': {
            description: 'successful operation'
          }
        };
        opObj.parameters = [];

        const paramMatches = resourcePath.match(/\{([^{}]+)\}/g);
        if (paramMatches) {
          for (let pIdx = 0; pIdx < paramMatches.length; pIdx += 1) {
            const pName = paramMatches[pIdx].slice(1, -1).trim();
            if (pName) {
              pushUniqueParam(opObj, { name: pName, in: 'path', required: true }, openapiVersion);
            }
          }
        }

        const reqBlock = Array.isArray(flow.Request) ? flow.Request[0] : flow.Request;
        const steps = (reqBlock && Array.isArray(reqBlock.Step)) ? reqBlock.Step : [];
        for (let sIdx = 0; sIdx < steps.length; sIdx += 1) {
          const step = steps[sIdx];
          const stepName = step ? textOf(step.Name).trim() : '';
          if (!stepName) continue;
          const policyFile = path.join(apiproxyDir, 'policies', `${stepName}.xml`);
          if (!fs.existsSync(policyFile)) continue;

          let policyDoc = null;
          loadXMLDoc(policyFile, (pErr, parsedPolicy) => {
            if (!pErr) {
              policyDoc = parsedPolicy;
            }
          });

          if (policyDoc && policyDoc.ExtractVariables) {
            const ev = policyDoc.ExtractVariables;
            const source = textOf(ev.Source).trim() || 'request';
            if (source === 'request') {
              addParamsFromExtractVariables(ev.Header, 'header', opObj, openapiVersion);
              addParamsFromExtractVariables(ev.QueryParam, 'query', opObj, openapiVersion);
              addParamsFromExtractVariables(ev.FormParam, 'formData', opObj, openapiVersion);
            }
          }
        }

        openapiJson.paths[resourcePath][resourceVerb] = opObj;
      }

      cb(null, openapiJson);
    });
  };

  if (descriptorPath) {
    loadXMLDoc(descriptorPath, (err, reply) => {
      if (err) {
        cb(err);
        return;
      }
      continueWithDescriptor(reply);
    });
  } else {
    continueWithDescriptor(null);
  }
}

function genopenapi(location, answers, xmlFile, cb) {
  const apiproxyDir = resolveBundleRoot(location);
  buildOpenapiObject(apiproxyDir, answers, xmlFile, (err, openapiJson) => {
    if (err) {
      cb(err, {});
      return;
    }

    const proxyEndpointBase = path.basename(xmlFile, path.extname(xmlFile));
    let jsonFileName = (answers && answers.api) || proxyEndpointBase || 'openapi';
    if (proxyEndpointBase && proxyEndpointBase !== 'default') {
      jsonFileName = proxyEndpointBase;
    }

    const serialized = `${JSON.stringify(openapiJson, null, 2)}\n`;

    if (answers && answers.outputFile === '-') {
      process.stdout.write(serialized);
      cb(null, { openapi: openapiJson, outputPath: '-' });
      return;
    }

    let outPath;
    if (answers && answers.outputFile) {
      outPath = answers.outputFile;
      if (answers._multiEndpoints && proxyEndpointBase !== 'default') {
        const ext = path.extname(outPath) || '.json';
        const stem = outPath.slice(0, outPath.length - ext.length);
        outPath = `${stem}-${proxyEndpointBase}${ext}`;
      }
      fs.mkdirSync(path.dirname(path.resolve(outPath)), { recursive: true });
    } else {
      const destDir = (answers && answers.destination) || location;
      fs.mkdirSync(destDir, { recursive: true });
      outPath = path.join(destDir, `${jsonFileName}.json`);
    }

    fs.writeFile(outPath, serialized, 'utf8', (writeErr) => {
      if (writeErr) {
        cb(writeErr, {});
        return;
      }
      if (!answers || !answers.quiet) {
        console.log(`openapi JSON File successfully generated in : ${outPath}`);
      }
      cb(null, { openapi: openapiJson, outputPath: outPath });
    });
  });
}

module.exports = {
  genopenapi,
  buildOpenapiObject,
  resolveBundleRoot,
  findApiDescriptorXml
};
