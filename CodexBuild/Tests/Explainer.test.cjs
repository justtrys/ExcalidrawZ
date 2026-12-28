const test=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const os=require("node:os");
const {spawnSync}=require("node:child_process");
const root=path.join(__dirname,"../Skills/excalidraw-explainer");
const {buildExplainer,renderExplainerJSON}=require(path.join(root,"scripts/board.js"));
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
