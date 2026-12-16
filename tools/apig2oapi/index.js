'use strict';

const cli = require('./lib/util/cli');
const downloadApi = require('./lib/downloadApi');
const fetchApi = require('./lib/fetchApi');
const proxy2openapi = require('./lib/proxy2openapi');

module.exports = {
  version: cli.version,
  parseArgs: cli.parseArgs,
  downloadProxy: downloadApi.downloadProxy,
  fetchProxy: fetchApi.fetchProxy,
  generateOpenapi: fetchApi.generateOpenapi,
  genopenapi: proxy2openapi.genopenapi,
  buildOpenapiObject: proxy2openapi.buildOpenapiObject
};
