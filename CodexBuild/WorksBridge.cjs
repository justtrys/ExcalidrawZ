'use strict'

// Run only under the user-selected Chinese 滴普Works Electron executable.
// Compose its native LLM, credential and attachment services, without an
// agent, session, filesystem tool, shell, MCP server or listening socket.
const fs = require('node:fs')
const { join, dirname, resolve } = require('node:path')
const { homedir } = require('node:os')
const { pathToFileURL } = require('node:url')

class Failure extends Error {
  constructor(status) { super(); this.status = status }
}
const fail = status => { throw new Failure(status) }
const safeID = value => typeof value === 'string' && /^[a-zA-Z0-9_.][a-zA-Z0-9._:/-]{0,127}$/.test(value)
const protocols = new Set(['openai-completions', 'openai-responses', 'anthropic-messages'])
const title = (value, fallback) => typeof value === 'string' && value.length &&
  value.length <= 100 && !/[\u0000-\u001f]/.test(value) ? value : fallback

function selectProviders(entries) {
  const providers = Object.create(null)
  const settings = entries.find(e => e?.id === 'llm-pi-ai')?.config?.providers ?? {}
  for (const [key, source] of Object.entries(settings)) {
    if (!/^[A-Za-z0-9][a-zA-Z0-9_.-]{0,63}$/.test(key) || Object.hasOwn(Object.prototype, key)) continue
    try {
      const { api, baseURL, apiKeyEnv } = source
      if (!protocols.has(api) || typeof apiKeyEnv !== 'string' || !/^[a-zA-Z_][a-zA-Z_0-9]*$/.test(apiKeyEnv)) continue
      const url = new URL(baseURL)
      if (url.protocol !== 'https:' || url.username || url.password || url.search || url.hash) continue
      const models = []
      for (const raw of source.models) {
        if (!safeID(raw.id) || !safeID(key + '/' + raw.id) || models.some(m => m.id === raw.id)) continue
        const model = { id:raw.id, name:title(raw.name, raw.id) }
        if (Array.isArray(raw.input)) model.input = raw.input.filter(v => v === 'text' || v === 'image')
        for (const field of ['contextWindow', 'maxTokens']) {
          if (Number.isSafeInteger(raw[field]) && raw[field] > 0) model[field] = raw[field]
        }
        if (raw.reasoningEfforts === false) model.reasoningEfforts = false
        else if (raw.reasoningEfforts && typeof raw.reasoningEfforts === 'object') {
          const entries = Object.entries(raw.reasoningEfforts).filter(([level, value]) =>
            /^(off|minimal|low|medium|high|xhigh|max|ultra|persistent)$/.test(level) &&
            ((level === 'off' && value === null) || (typeof value === 'string' && /^[\w-]{1,48}$/.test(value))))
          if (entries.some(([level]) => level !== 'off')) model.reasoningEfforts = Object.fromEntries(entries)
        }
        models.push(model)
      }
      if (models.length) providers[key] = { api, baseURL, apiKeyEnv, models, displayName:title(source.displayName,key) }
    } catch { /* Skip incomplete edits, never evaluate profile expressions. */ }
  }
  return providers
}

async function discover(ctx, providers, preferred) {
  const result = []
  for (const [provider, route] of Object.entries(providers)) {
    const models = await ctx.llm.listModels(provider).catch(() => [])
    for (const model of models) {
      if (!route.models.some(m => m.id === model.id)) continue
      const meta = await ctx.llm.resolveModelInfo(provider,model.id).catch(() => null)
      if (!meta) continue
      const inputs = meta.inputModalities ?? model.inputModalities ?? ['text']
      if (!inputs.includes('text')) continue
      const slug = provider + '/' + model.id
      result.push({
        id:slug, model:slug, displayName:title(model.name,model.id),
        providerName:route.displayName, inputModalities:inputs,
        isDefault:preferred?.provider === provider && preferred.model === model.id,
        supportedReasoningEfforts:(meta.reasoning?.efforts ?? []).map(item => ({reasoningEffort:item.id})),
        defaultReasoningEffort:meta.reasoning?.defaultEffort
      })
    }
  }
  if (!result.length) fail(21)
  if (!result.some(item => item.isDefault)) {
    const first = result.find(item => item.model.startsWith('tokenhub/')) ?? result[0]
    first.isDefault = true
  }
  return result
}

function decodeAnswer(raw) {
  // Tolerate a markdown fence, but do not interpret JavaScript or repair
  // broken edges. Swift independently validates the bounded drawing schema.
  const trimmed = raw.trim()
  const match = trimmed.match(/^\x60\x60\x60(?:json)?\s*([\s\S]+?)\s*\x60\x60\x60$/i)
  const text = match ? match[1] : trimmed
  if (!text.includes('{') && text.length && text.length <= 8000 && !text.startsWith('[')) {
    return {message:text,nodes:[],edges:[]}
  }
  let obj
  try { obj = JSON.parse(text.slice(text.indexOf('{'),text.lastIndexOf('}')+1)) }
  catch { fail(26) }
  if (!obj || typeof obj !== 'object' || !Array.isArray(obj.nodes) || !Array.isArray(obj.edges)) fail(26)
  return obj
}

function statusFor(reason) {
  const message = [reason?.code,reason?.message].join(' ')
  if (/CREDENTIAL|unauthorized|forbidden|\b40[13]\b|not logged/i.test(message)) return 21
  if (/quota|rate limit|\b429\b|insufficient balance/i.test(message)) return 24
  if (/image|modalit|vision|unsupported.content/i.test(message)) return 23
  if (/context|token.limit|length/i.test(message)) return 25
  if (/model_not_found|model.*not supported|unknown model/i.test(message)) return 22
  return 27
}

async function generate(ctx, options, menu, load) {
  const chosen = menu.find(item => item.model === options.model)
  if (!chosen || (options.effort && !chosen.supportedReasoningEfforts.some(e => e.reasoningEffort === options.effort))) fail(22)
  const slash = chosen.model.indexOf('/')
  const provider = chosen.model.slice(0,slash), model = chosen.model.slice(slash+1)
  const count = options.imageCount
  if (!Number.isSafeInteger(count) || count < 0 || count > 5 || (count && !chosen.inputModalities.includes('image'))) fail(23)
  const content = []
  if (count) {
    try {
      await ctx.plugin((await load('dsh-attachment-local')).default, { dshHome:process.cwd() })
      const files = Array.from({length:count}, (_,i) => {
        const name = 'reference-' + (i+1) + '.png'
        return { name, mediaType:'image/png', data:fs.readFileSync(name) }
      })
      const refs = await ctx.attachments.saveImages(files)
      for (const attachment of refs) content.push({ type:'image', attachment })
    } catch { fail(23) }
  }
  const verbatim = options.operation === 'verbatim'
  if (verbatim) {
    if (typeof options.prompt !== 'string' || (!count && !options.prompt.trim())) fail(26)
    if (options.prompt.length) content.push({type:'text',text:options.prompt})
  } else {
    content.push({type:'text',text:[
      'Output one valid JSON object matching the following JSON Schema. No code fences, preamble or reasoning.',
      options.schema, options.prompt,
      options.operation === 'director'
        ? 'Return ONLY a director plan. For a necessary clarification use empty sections, headers, edges and an empty focus.'
        : options.operation === 'drawing'
        ? 'Return ONLY the JSON graph with nonempty nodes. No Mermaid or code in message.'
        : 'Return ONLY the JSON object. For a text answer include message and empty nodes, edges and groups.'
    ].join('\n')})
  }
  const request = {provider,model,messages:[{role:'user',content}],tools:[],signal:AbortSignal.timeout(226000)}
  if (options.effort) request.reasoningEffort = options.effort
  let answer = '', finished = false
  for await (const chunk of ctx.llm.stream(request)) {
    if (chunk.type === 'text-delta') {
      answer += chunk.text
      if (Buffer.byteLength(answer) > 128000) fail(25)
    }
    if (chunk.type === 'finish') {
      if (chunk.reason.kind === 'max-tokens') fail(25)
      if (chunk.reason.kind !== 'stop') fail(statusFor(chunk.reason.failure))
      finished = true
    }
  }
  if (!finished || !answer.trim()) fail(26)
  // Swift handles drawing replies for both providers, including flowcharts
  // with braces that would otherwise be mistaken for JSON here.
  return verbatim || ['drawing','explainer','director'].includes(options.operation) ? answer : decodeAnswer(answer)
}

async function main() {
  const options = JSON.parse(fs.readFileSync(0,'utf8'))
  if (!['catalog','generate','drawing','explainer','director','verbatim'].includes(options.operation)) fail(20)
  const modules = resolve(dirname(process.execPath),'../Resources/dsh/node_modules')
  const load = name => import(pathToFileURL(join(modules,'@deepseek-ai',name,'lib/index.js')).href)
  const home = join(homedir(),'Library/Application Support/com.deepexi.deepexiworks/local-workspace/dsh')
  const profile = join(home,'profiles/desktop/cordis.patch.yml')
  if (!fs.existsSync(profile)) fail(21)
  const yaml = require(join(modules,'yaml'))
  const entries = yaml.parse(fs.readFileSync(profile,'utf8'), {logLevel:'silent',maxAliasCount:50})
  if (!Array.isArray(entries)) fail(20)
  const routes = selectProviders(entries)
  if (!Object.keys(routes).length) fail(28)
  const preferred = entries.find(e => e?.id === 'agent-default-model')?.config
  const {Context} = await load('cordis')
  const ctx = new Context()
  try {
    // Only the native DSH service resolves credentials. Never read the store,
    // pass its contents to Swift or try to authenticate via shell variables.
    await ctx.plugin((await load('dsh-credentials-local')).default, {path:join(home,'.credentials.yaml'),watch:false})
    await ctx.plugin((await load('dsh-llm')).default)
    await ctx.plugin(await load('dsh-llm-pi-ai'),{providers:routes})
    const catalog = await discover(ctx,routes,preferred)
    const result = options.operation === 'catalog' ? {models:catalog} : await generate(ctx,options,catalog,load)
    fs.writeFileSync('result.json', typeof result === 'string' ? result : JSON.stringify(result), {flag:'wx',mode:0o600})
  } finally {
    await ctx.fiber.dispose()
  }
}

module.exports = {selectProviders, discover, decodeAnswer, statusFor, generate}
if (require.main === module) {
  process.umask(0o077)
  main().then(() => process.exit(0), err => {
    // Provider messages can contain account details. Return status codes only.
    process.exit(err instanceof Failure ? err.status : 20)
  })
}
