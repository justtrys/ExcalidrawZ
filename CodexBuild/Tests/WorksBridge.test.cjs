'use strict'

const test = require('node:test')
const assert = require('node:assert/strict')
const {selectProviders, discover, decodeAnswer, statusFor, generate} = require('../WorksBridge.cjs')

const route = {
  displayName:'Demo', baseURL:'https://example.invalid/v1', api:'openai-completions', apiKeyEnv:'DEMO_KEY',
  headers:{Authorization:'private'}, apiKey:'private', beforeRequest:'untrusted script',
  models:[{id:'v/one',input:['text','image','audio'],secret:'private',reasoningEfforts:{low:'low'}},
          {id:'v/one'},{id:'two',input:['text']},{id:'bad\nname'},{id:'-option'}]
}
const profile = providers => [{id:'llm-pi-ai',config:{providers}}]
const approved = selectProviders(profile({demo:route}))
const mock = {
  listModels:async () => [{id:'v/one',name:'Vision'},{id:'two',name:'Text'},{id:'unknown'}],
  resolveModelInfo:async (_,model) => model === 'v/one' ?
    {inputModalities:['text','image'],reasoning:{efforts:[{id:'low'}],defaultEffort:'low'}} :
    {inputModalities:['text']}
}
const menu = () => discover({llm:mock},approved,{provider:'demo',model:'v/one'})
const request = {model:'demo/v/one',imageCount:0,prompt:'test',schema:'{}',effort:'low'}
const status = code => error => error.status === code

test('only declarative HTTPS routes and model fields cross the profile boundary', () => {
  assert.deepEqual(approved.demo.models.map(m => m.id),['v/one','two'])
  assert.deepEqual(approved.demo.models[0].input,['text','image'])
  assert.doesNotMatch(JSON.stringify(approved), /private|untrusted/)
  for (const baseURL of ['http://localhost','file:///path','https://username@example.invalid','https://example.invalid/?token=private']) {
    assert.equal(Object.keys(selectProviders(profile({demo:{...route,baseURL}}))).length,0)
  }
  assert.equal(Object.keys(selectProviders(profile({constructor:route,bad:{...route,api:'shell'},incomplete:null}))).length,0)
})

test('catalog keeps provider/model IDs distinct and never returns connection material', async () => {
  const items = await menu()
  assert.deepEqual(items.map(item => item.model),['demo/v/one','demo/two'])
  assert.equal(items[0].isDefault,true)
  assert.deepEqual(items[0].supportedReasoningEfforts,[{reasoningEffort:'low'}])
  assert.deepEqual(items[1].inputModalities,['text'])
  assert.doesNotMatch(JSON.stringify(items),/private|example\.invalid|DEMO_KEY/)
  await assert.rejects(discover({llm:{listModels:async()=>[]}},approved),status(21))
})

test('stale routes, unsupported reasoning and pictures never reach the wrong model', async () => {
  const items = await menu()
  for (const [params,code] of [[{model:'other/v/one'},22],[{effort:'ultra'},22],
                              [{model:'demo/two',effort:'',imageCount:1},23],[{imageCount:6},23]]) {
    await assert.rejects(generate({},{...request,...params},items),status(code))
  }
})

test('DSH receives a tool-free turn, only final text is decoded', async () => {
  const llm = {async *stream(options) {
    assert.equal(options.provider,'demo')
    assert.equal(options.model,'v/one')
    assert.equal(options.reasoningEffort,'low')
    assert.deepEqual(options.tools,[])
    assert.equal(options.messages.length,1)
    assert.match(options.messages[0].content[0].text,/JSON Schema/)
    assert.match(options.messages[0].content[0].text,/test/)
    yield {type:'reasoning-delta',text:'private thoughts'}
    yield {type:'text-delta',text:'{"message":"ok",'}
    yield {type:'text-delta',text:'"nodes":[],"edges":[]}'}
    yield {type:'finish',reason:{kind:'stop'}}
  }}
  const answer = await generate({llm},request,await menu())
  assert.deepEqual(answer,{message:'ok',nodes:[],edges:[]})
  assert.deepEqual(decodeAnswer('```json\n'+JSON.stringify(answer)+'\n```'),answer)
  assert.throws(()=>decodeAnswer('{"nodes":['),status(26))
  assert.throws(()=>decodeAnswer('{"nodes":[],"edges":1}'),status(26))
  assert.equal(decodeAnswer('你好').message,'你好')
})

test('director sends one semantic plan schema and receives unmodified JSON for native validation', async () => {
  const reply=JSON.stringify({relation:'sequence',focus:'a',sections:[{name:'入口',nodes:[{id:'a'}]}]})
  const llm = {async *stream(options) {
    assert.deepEqual(options.tools,[])
    const text=options.messages[0].content[0].text
    assert.match(text,/director plan/)
    assert.match(text,/semantic-schema/)
    assert.doesNotMatch(text,/empty nodes, edges and groups/)
    yield {type:'text-delta',text:reply}
    yield {type:'finish',reason:{kind:'stop'}}
  }}
  assert.equal(await generate({llm},{...request,operation:'director',schema:'semantic-schema'},await menu()),reply)
})

test('blank drawing asks for nodes and forwards Mermaid decisions intact to Swift', async () => {
  const reply = '预览\n```mermaid\nflowchart BT\n A{继续？} --> B[完成]\n```'
  const llm = {async *stream(options) {
    const text = options.messages[0].content[0].text
    assert.match(text,/JSON Schema/)
    assert.match(text,/nonempty nodes/)
    assert.doesNotMatch(text,/empty nodes, edges and groups/)
    yield {type:'text-delta',text:reply}
    yield {type:'finish',reason:{kind:'stop'}}
  }}
  assert.equal(await generate({llm},{...request,operation:'drawing'},await menu()),reply)
})

test('explainer preserves a Mermaid decision for the native fallback', async () => {
  const reply = 'flowchart LR\n A{通过？} -->|通过| B'
  const llm = {async *stream(options) {
    assert.match(options.messages[0].content[0].text,/JSON Schema/)
    yield {type:'text-delta',text:reply}
    yield {type:'finish',reason:{kind:'stop'}}
  }}
  assert.equal(await generate({llm},{...request,operation:'explainer'},await menu()),reply)
})

test('verbatim sends exactly the author text, with no schema, wrapper or hidden messages', async () => {
  const prompt = '  \n\t{"message":"🌿"}\n  说明 e\u0301\r\n   '
  const literal = '  [42]\n{"nodes":[],"edges":[]}\n'
  const llm = {async *stream(options) {
    assert.deepEqual(options.messages, [{role:'user',content:[{type:'text',text:prompt}]}])
    assert.deepEqual(options.tools,[])
    assert.equal(options.systemPrompt,undefined)
    yield {type:'reasoning-delta',text:'private thoughts'}
    yield {type:'text-delta',text:literal}
    yield {type:'finish',reason:{kind:'stop'}}
  }}
  const opts = {...request,operation:'verbatim',prompt,schema:'must never be sent'}
  assert.equal(await generate({llm},opts,await menu()),literal)
  await assert.rejects(generate({llm},{...opts,prompt:''},await menu()),status(26))
})

test('verbatim accepts image-only without silently requesting a redraw', async t => {
  const fs = require('node:fs')
  const bytes = Buffer.from([1,2,3])
  t.mock.method(fs,'readFileSync',name => {
    assert.equal(name,'reference-1.png')
    return bytes
  })
  const item = {id:'synthetic'}
  const llm = {async *stream(options) {
    assert.deepEqual(options.messages[0].content,[{type:'image',attachment:item}])
    yield {type:'text-delta',text:'ok'}
    yield {type:'finish',reason:{kind:'stop'}}
  }}
  const ctx = {llm,plugin:async()=>{},attachments:{saveImages:async files => {
    assert.deepEqual(files[0].data,bytes)
    return [item]
  }}}
  const opts = {...request,operation:'verbatim',prompt:'',imageCount:1}
  assert.equal(await generate(ctx,opts,await menu(),async()=>({})), 'ok')
})

test('provider failures and truncated streams produce status codes, never raw diagnostics', async () => {
  for (const [message,code] of [['HTTP 401',21],['rate limit',24],['image unsupported',23],
                               ['context length',25],['model_not_found',22],['other',27]]) {
    assert.equal(statusFor({message}),code)
  }
  const llm = {async *stream() { yield {type:'text-delta',text:'partial answer'} }}
  await assert.rejects(generate({llm},request,await menu()),status(26))
})
