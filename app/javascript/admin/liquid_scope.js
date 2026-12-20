import { FORLOOP_FIELDS } from "admin/lexxy/config"

function stripComments(text) {
  return text
    .replace(/\{%-?\s*comment\s*-?%\}[\s\S]*?(?:\{%-?\s*endcomment\s*-?%\}|$)/g, " ")
    .replace(/\{%-?\s*#[\s\S]*?(?:%\}|$)/g, " ")
}

export function extractLocalScope(fullText, { collections = {}, validPaths = [] } = {}) {
  const paths = new Set()
  const freeLocals = new Set()
  const assignedCollections = new Map()
  const source = stripComments(fullText)

  // Track `{% assign x = ... %}` (object aliases, collection aliases, and literal values)
  // so `{{ x }}`, `{{ x.name }}`, and `{% for item in x %}` resolve without false warnings.
  const assignRe = /\{%-?\s*assign\s+([a-zA-Z_]\w*)\s*=\s*(?:([a-zA-Z_]\w*(?:\.[a-zA-Z_]\w*)*))?/g
  let match = assignRe.exec(source)
  while (match) {
    const [, varName, sourceExpr] = match
    paths.add(varName)
    paths.add(`${varName}.size`)
    paths.add(`${varName}.first`)
    paths.add(`${varName}.last`)
    if (sourceExpr) {
      if (Object.hasOwn(collections, sourceExpr)) {
        assignedCollections.set(varName, collections[sourceExpr])
      }
      const prefix = `${sourceExpr}.`
      for (const path of validPaths) {
        if (path.startsWith(prefix)) {
          paths.add(`${varName}.${path.slice(prefix.length)}`)
        }
      }
    }
    match = assignRe.exec(source)
  }

  const declareRe = /\{%-?\s*(?:capture|increment|decrement)\s+([a-zA-Z_]\w*)\s*-?%\}/g
  match = declareRe.exec(source)
  while (match) {
    const [, varName] = match
    paths.add(varName)
    paths.add(`${varName}.size`)
    match = declareRe.exec(source)
  }

  const forRe = /\{%-?\s*for\s+([a-zA-Z_]\w*)\s+in\s+([a-zA-Z_]\w*(?:\.[a-zA-Z_]\w*)*|\()/g
  match = forRe.exec(source)
  while (match) {
    const [, itemVar, collectionExpr] = match
    paths.add(itemVar)
    const itemFields = Object.hasOwn(collections, collectionExpr)
      ? collections[collectionExpr]
      : assignedCollections.get(collectionExpr)
    if (Array.isArray(itemFields)) {
      for (const field of itemFields) {
        paths.add(`${itemVar}.${field}`)
      }
    } else if (collectionExpr !== "(") {
      freeLocals.add(itemVar)
    }
    match = forRe.exec(source)
  }

  for (const field of FORLOOP_FIELDS) {
    paths.add(`forloop.${field}`)
  }

  return { paths, freeLocals }
}

export function isKnownPath(path, validSet, scope) {
  if (validSet.has(path) || scope.paths.has(path)) return true
  return scope.freeLocals.has(path.split(".")[0])
}
