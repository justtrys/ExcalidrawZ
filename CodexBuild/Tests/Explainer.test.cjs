const test=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const os=require("node:os");
const {spawnSync}=require("node:child_process");
const root=path.join(__dirname,"../Skills/excalidraw-explainer");
const {buildExplainer,renderExplainerJSON,restoreDirectorJSON}=require(path.join(root,"scripts/board.js"));
const {proof}=require(path.join(root,"scripts/draw.cjs"));
const sample=name=>JSON.parse(fs.readFileSync(path.join(root,"assets",name+".json"),"utf8"));
for (const layout of ["flow","swimlane","experiment","architecture","timeline"]) {
  test("explainer "+layout+" preserves editable elements and all bindings across palettes",()=>{
    const p=sample(layout), original=JSON.stringify(p);
    let geometry;
    for (const palette of ["studio","lagoon","clay","monochrome"]) {
      const options={palette,prefix:"fixture",updated:17};
      const {scene,warnings}=buildExplainer(p,options);
      assert.equal(JSON.stringify(p),original);
      assert.deepEqual(warnings,[]);
      assert.deepEqual(buildExplainer(p,options).scene,scene);
      assert.deepEqual(scene.files,{});
      const els=scene.elements, byId=new Map(els.map(e=>[e.id,e]));
      assert.equal(els.length,byId.size);
      assert.equal(els.filter(e=>e.type==="arrow").length,p.edges.length);
      const current=els.map(({id,x,y,width,height,type,points,text})=>({id,x,y,width,height,type,points,text}));
      if(geometry) assert.deepEqual(current,geometry);
      geometry=current;
      const plain=els.filter(e=>e.type==="text").map(e=>e.text).join(" ").replace(/\s/g,"");
      for(const s of [p.title,p.subtitle,...p.groups,...p.nodes.flatMap(n=>[n.label,n.detail]),...p.edges.map(e=>e.label)]) {
        assert.ok(plain.includes(s.replace(/\s/g,"")),s);
      }
      for(const e of els) {
        assert.ok(!e.link&&!e.fileId&&!e.isDeleted&&!e.locked);
        if(e.type==="arrow") assert.ok(e.startBinding?.elementId&&e.endBinding?.elementId);
        for(const id of [e.containerId,e.startBinding?.elementId,e.endBinding?.elementId].filter(Boolean))
          assert.ok(byId.get(id).boundElements.some(q=>q.id===e.id&&q.type===e.type));
        for(const link of e.boundElements||[]){
          const back=byId.get(link.id);
          assert.ok([back.containerId,back.startBinding?.elementId,back.endBinding?.elementId].includes(e.id));
        }
      }
      assert.ok(JSON.parse(renderExplainerJSON(original,palette,"fresh")).elements.every(e=>e.id.startsWith("fresh-")));
    }
  });
}
test("director refocuses without moving cards or changing generated IDs in place",()=>{
  for (const layout of ["flow","swimlane","experiment","architecture","timeline"]) {
    const p=sample(layout), input=JSON.stringify(p);
    const render=(focus,prefix)=>JSON.parse(renderExplainerJSON(input,"studio",prefix,focus));
    const a=render(p.nodes[0].id,"first"), b=render(p.nodes[1].id,"next");
    const geometry=q=>q.elements.map(({type,x,y,width,height,points})=>({type,x,y,width,height,points}));
    assert.deepEqual(geometry(a),geometry(b));
    assert.deepEqual(Object.keys(a.roles),Object.keys(b.roles));
    assert.ok(Object.values(a.roles).every(id=>id.startsWith("first-")));
    assert.ok(Object.values(b.roles).every(id=>id.startsWith("next-")));
    assert.equal(new Set(Object.values(a.roles)).size,Object.keys(a.roles).length);
    assert.equal(a.elements.filter(e=>["ellipse","rectangle","diamond"].includes(e.type)&&e.strokeWidth>=3).length,1);
    assert.ok(!a.elements.some(e=>e.roles || e.link || e.fileId));
    assert.ok(a.elements.every(e=>e.customData.excalidrawZDirector));
    assert.ok(buildExplainer(p).scene.elements.every(e=>!e.customData));
    assert.throws(()=>render("missing","fresh"),/重点/);
  }
});
test("director reroutes a crowded return path without losing a dependency",()=>{
  const nodes=Array.from({length:8},(_,i)=>({id:"n"+i,label:"步骤"+i,detail:"",shape:"rectangle",
    row:Math.floor(i/4),column:i%4,color:"gray"}));
  const pairs=[[1,2],[6,2],[7,3],[5,7],[0,6],[6,0]];
  const edges=pairs.map(([a,b])=>({from:"n"+a,to:"n"+b,label:"向"}));
  const plan={title:"两条路径",message:"观察回线",subtitle:"检查双向交接",nodes,edges,layout:"flow",groups:[]};
  const {scene,warnings}=buildExplainer(plan,{focus:"n1"});
  assert.deepEqual(warnings,[]);
  const restored=JSON.parse(restoreDirectorJSON(JSON.stringify(scene.elements.map(e=>[e.id,e]))));
  assert.deepEqual(restored.plan.edges.map(e=>[e.from,e.to]).sort(),edges.map(e=>[e.from,e.to]).sort());
});
test("the packaged director example reopens as one editable decision and two paths",()=>{
  const scene=JSON.parse(fs.readFileSync(path.join(__dirname,"../DirectorExample.excalidraw"),"utf8"));
  assert.equal(scene.type,"excalidraw");
  assert.deepEqual(scene.files,{});
  assert.ok(scene.elements.every(e=>!e.isDeleted&&!e.link&&!e.locked));
  const pairs=scene.elements.map(e=>[e.id,e]);
  const {plan,roles}=JSON.parse(restoreDirectorJSON(JSON.stringify(pairs)));
  assert.equal(Object.keys(roles).length,pairs.length);
  const labels=new Map(plan.sections.flatMap(s=>s.nodes.map(n=>[n.id,n.label])));
  assert.equal(labels.get(plan.focus),"缓存有效？");
  assert.deepEqual(plan.edges.map(e=>[labels.get(e.from),e.label,labels.get(e.to)]),[
    ["发起查询","","缓存有效？"],["缓存有效？","是","返回结果"],
    ["缓存有效？","否","查询数据库"],["查询数据库","","写入缓存"],["写入缓存","","返回结果"]
  ]);
});
test("director resumes from selected live labels, never the chat or stale text",()=>{
  for (const layout of ["flow","swimlane","experiment","architecture","timeline"]) {
    const p=sample(layout);
    p.message="OLD-PRIVATE-MESSAGE";
    const {scene,roles}=buildExplainer(p,{focus:p.nodes[0].id,palette:"lagoon",prefix:"one"});
    const stamp=scene.elements.map(e=>[e.id,e]);
    const metadata=scene.elements.map(e=>e.customData.excalidrawZDirector).join(" ");
    for(const text of [p.message,p.title,p.subtitle,p.nodes[0].label])
      assert.ok(!metadata.includes(text));
    const text=scene.elements.find(e=>e.id===roles[JSON.stringify(["text","label",p.nodes[0].id])]);
    text.text="新名称";
    const recovered=JSON.parse(restoreDirectorJSON(JSON.stringify(stamp.slice().reverse())));
    assert.equal(recovered.palette,"lagoon");
    assert.equal(recovered.plan.edges.length,p.edges.length);
    assert.equal(recovered.plan.title.replace(/\s/g,""),p.title.replace(/\s/g,""));
    assert.equal(recovered.plan.sections.flatMap(s=>s.nodes).find(n=>n.id===recovered.plan.focus).label,"新名称");
    assert.ok(!JSON.stringify(recovered.plan).includes("OLD-PRIVATE-MESSAGE"));
    assert.equal(Object.keys(recovered.roles).length,Object.keys(roles).length);
    assert.throws(()=>restoreDirectorJSON(JSON.stringify(stamp.slice(1))));
    const mixed=JSON.parse(JSON.stringify(stamp));
    const tag=JSON.parse(mixed[1][1].customData.excalidrawZDirector);
    tag.board="another";
    mixed[1][1].customData.excalidrawZDirector=JSON.stringify(tag);
    assert.throws(()=>restoreDirectorJSON(JSON.stringify(mixed)));
    if(p.edges.length) {
      const edge=scene.elements.find(e=>e.type==="arrow");
      edge.endBinding.elementId="outside";
      assert.throws(()=>restoreDirectorJSON(JSON.stringify(stamp)));
    }
  }
});
test("director keeps stable node roles across new branches and opaque node names",()=>{
  const flow=sample("flow");
  const prev=flow.nodes[0].id;
  flow.nodes[0].id="__proto__";
  for(const e of flow.edges) {
    if(e.from===prev)e.from="__proto__";
    if(e.to===prev)e.to="__proto__";
  }
  const a=buildExplainer(flow,{focus:"__proto__",prefix:"first"});
  flow.nodes[0].label="一个更长的请求名称";
  flow.nodes.push({...flow.nodes[0],id:"extra",column:3,row:1,label:"新增节点"});
  const b=buildExplainer(flow,{focus:"extra",prefix:"second"});
  for(const [key,aID] of Object.entries(a.roles)) {
    if(JSON.parse(key)[1]!=="node") continue;
    const left=a.scene.elements.find(e=>e.id===aID),right=b.scene.elements.find(e=>e.id===b.roles[key]);
    assert.equal(left.x,right.x);
    assert.equal(left.y,right.y);
  }
});
test("times share an origin and scale, including zero",()=>{
  const p=sample("timeline");
  const bars=()=>buildExplainer(p).scene.elements.filter(e=>e.type==="rectangle");
  const [a,b]=bars();
  assert.equal(a.x,b.x);
  assert.ok(Math.abs(a.width*4-b.width*7)<1e-8);
  p.nodes[0].detail="0 s";
  assert.equal(bars().length,1);
  p.nodes[1].detail="0 s";
  assert.equal(bars().length,0);
  p.nodes[1].detail="500 ms";
  assert.throws(()=>bars(),/同一单位/);
  p.nodes[1].detail="-3 s";
  assert.throws(()=>bars(),/非负/);
  p.nodes[1].detail="3 s";p.subtitle="";
  assert.throws(()=>bars(),/口径/);
});
test("matrix and layers do not invent edges, guesses or missing cells",()=>{
  const p=sample("experiment");
  p.nodes.pop();
  assert.throws(()=>buildExplainer(p),/填满/);
  const a=sample("architecture");
  a.edges=[];
  assert.equal(buildExplainer(a).scene.elements.filter(e=>e.type==="arrow").length,0);
  a.groups.pop();
  assert.throws(()=>buildExplainer(a),/分组|groups/);
});
test("bad graph rejected and missing branch labels reported",()=>{
  for(const [edit,re] of [
    [p=>p.nodes[1].id=p.nodes[0].id,/重复/],
    [p=>p.nodes[1].column=p.nodes[0].column,/同一格/],
    [p=>p.edges[0].from="missing",/悬空/],
    [p=>p.edges.push(p.edges[0]),/重复/],
    [p=>p.nodes[0].row=-1,/8 行/],
    [p=>p.nodes[0].shape="image",/形状/],
    [p=>p.nodes[0].label="A".repeat(101),/过长/],
    [p=>p.layout="unknown",/构图/],
    [p=>p.nodes=Array(49).fill(p.nodes[0]),/48/],
    [p=>p.edges=Array(73).fill(p.edges[0]),/72/]
  ]) {
    const p=sample("flow");edit(p);assert.throws(()=>buildExplainer(p),re);
  }
  const p=sample("flow");p.nodes[0].shape="diamond";
  assert.ok(buildExplainer(p).warnings.some(s=>s.includes("条件")));
});
test("labels are inert text and extra properties cannot become active elements",()=>{
  const p=sample("flow");
  p.title="<Test & Docs>";
  p.nodes[0].label="<a> & 甲方";
  p.nodes[0].link="https://example.invalid/";
  const s=buildExplainer(p).scene;
  assert.ok(s.elements.every(e=>!e.link));
  const svg=proof(s,p.title);
  assert.ok(svg.includes("&lt;Test &amp; Docs&gt;")&&svg.includes("&lt;a&gt;"));
  assert.ok(!svg.includes("<a>"));
});
test("portable CLI outputs both files and refuses overwrite",t=>{
  const dir=fs.mkdtempSync(path.join(os.tmpdir(),"explainer-test-"));
  t.after(()=>fs.rmSync(dir,{recursive:true,force:true}));
  const out=path.join(dir,"测试.excalidraw");
  const run=()=>spawnSync(process.execPath,[path.join(root,"scripts/draw.cjs"),path.join(root,"assets/flow.json"),out]);
  assert.equal(run().status,0);
  const raw=fs.readFileSync(out,"utf8");
  assert.equal(JSON.parse(raw).type,"excalidraw");
  assert.ok(fs.readFileSync(path.join(dir,"测试.svg"),"utf8").includes("<svg"));
  assert.notEqual(run().status,0);
  assert.equal(fs.readFileSync(out,"utf8"),raw);
});

test("mixed Chinese and Latin headings fit without a one-character tail",()=>{
  const p=sample("architecture");
  p.groups[0]="通用 Agent 能力";
  p.groups[1]="图书查询与登记服务层级";
  const labels=buildExplainer(p).scene.elements.filter(e=>e.type==="text"&&e.groupIds.some(g=>g.includes("-band")));
  assert.equal(labels[0].text,p.groups[0]);
  assert.equal(labels[1].text.replace(/\n/g,""),p.groups[1]);
  assert.ok(labels[1].text.split("\n").every(s=>Array.from(s).length>1));
});
