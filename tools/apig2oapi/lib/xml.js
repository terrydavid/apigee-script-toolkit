'use strict';

let xml2js = null;
if (process.env.APIG2OAPI_XML_ENGINE !== 'builtin') {
  try {
    xml2js = require('xml2js');
  } catch (_) {
    xml2js = null;
  }
}

function decodeEntities(str) {
  return str.replace(/&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos);/g, (m, code) => {
    switch (code) {
      case 'amp': return '&';
      case 'lt': return '<';
      case 'gt': return '>';
      case 'quot': return '"';
      case 'apos': return "'";
      default:
        if (code.startsWith('#x') || code.startsWith('#X')) {
          return String.fromCodePoint(parseInt(code.slice(2), 16));
        }
        if (code.startsWith('#')) {
          return String.fromCodePoint(parseInt(code.slice(1), 10));
        }
        return m;
    }
  });
}

function parseAttributes(attrText) {
  const attrs = {};
  let hasAttrs = false;
  const rx = /([^\s=/>]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/g;
  let m;
  while ((m = rx.exec(attrText)) !== null) {
    attrs[m[1]] = decodeEntities(m[2] !== undefined ? m[2] : m[3]);
    hasAttrs = true;
  }
  return hasAttrs ? attrs : null;
}

function finalizeNode(node) {
  const hasChildren = Object.keys(node.children).length > 0;
  const text = node.text;
  if (!hasChildren && !node.attrs) {
    return text;
  }
  const out = {};
  if (node.attrs) {
    out.$ = node.attrs;
  }
  if (hasChildren) {
    for (const [k, arr] of Object.entries(node.children)) {
      out[k] = arr.map(finalizeNode);
    }
  }
  if (text.trim().length > 0) {
    out._ = text;
  }
  return out;
}

function parseXmlBuiltin(xmlText) {
  const cleaned = xmlText
    .replace(/^\uFEFF/, '')
    .replace(/<\?[\s\S]*?\?>/g, '')
    .replace(/<!--[\s\S]*?-->/g, '')
    .replace(/<!DOCTYPE[^>]*>/gi, '');

  const stack = [];
  let rootName = null;
  let rootNode = null;

  const tokenRx = /<!\[CDATA\[([\s\S]*?)\]\]>|<\/([^\s>]+)\s*>|<([^\s/>]+)((?:\s+[^\s=/>]+\s*=\s*(?:"[^"]*"|'[^']*'))*\s*)(\/?)>|([^<]+)/g;
  let m;
  while ((m = tokenRx.exec(cleaned)) !== null) {
    if (m[1] !== undefined) {
      if (stack.length > 0) {
        stack[stack.length - 1].text += m[1];
      }
    } else if (m[2] !== undefined) {
      const closeTag = m[2];
      if (stack.length === 0 || stack[stack.length - 1].name !== closeTag) {
        throw new Error(`Mismatched closing XML tag </${closeTag}>`);
      }
      const finished = stack.pop();
      if (stack.length === 0) {
        rootName = finished.name;
        rootNode = finished;
      }
    } else if (m[3] !== undefined) {
      const tagName = m[3];
      const attrs = parseAttributes(m[4] || '');
      const selfClosing = m[5] === '/';
      const node = { name: tagName, attrs, children: {}, text: '' };
      if (stack.length > 0) {
        const parent = stack[stack.length - 1];
        if (!parent.children[tagName]) {
          parent.children[tagName] = [];
        }
        parent.children[tagName].push(node);
      }
      if (selfClosing) {
        if (stack.length === 0) {
          rootName = node.name;
          rootNode = node;
        }
      } else {
        stack.push(node);
      }
    } else if (m[6] !== undefined) {
      if (stack.length > 0) {
        stack[stack.length - 1].text += decodeEntities(m[6]);
      }
    }
  }

  if (stack.length > 0) {
    throw new Error(`Unclosed XML tag <${stack[stack.length - 1].name}>`);
  }
  if (!rootName || !rootNode) {
    throw new Error('Empty XML document');
  }
  return { [rootName]: finalizeNode(rootNode) };
}

function parseXmlString(xmlText, cb) {
  if (xml2js && typeof xml2js.Parser === 'function') {
    const parser = new xml2js.Parser({ async: false });
    parser.parseString(xmlText, cb);
    return;
  }
  let parsed;
  try {
    parsed = parseXmlBuiltin(xmlText);
  } catch (err) {
    cb(err);
    return;
  }
  cb(null, parsed);
}

module.exports = {
  parseXmlString,
  parseXmlBuiltin
};
